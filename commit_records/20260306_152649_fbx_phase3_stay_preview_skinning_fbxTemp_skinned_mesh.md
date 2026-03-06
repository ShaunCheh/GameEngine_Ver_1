20260306_152649_fbx_phase3_stay_preview_skinning_fbxTemp_skinned_mesh

## 目的

进入 **FBX 解析 Phase 3**：在 **不生成 GLB（stay_preview）** 的前提下，实现完整的 Skin/Cluster 权重抽取、4-influence 裁剪与归一化、inverseBindMatrices（IBM）生成，并让 MotionEditor 的 `.fbxTemp` 预览链路支持 **skinned 渲染** 与 **可见形变验收**。

本次改动遵循“从根因解决”的原则：FBX Cluster 权重索引空间为 **control points**，而 Phase1 三角化输出会展开顶点，必须先补齐控制点到输出顶点的映射，否则 Phase3 无法正确灌权重。

---

## 修改点 1：Phase1 MeshData 增加 controlPointIndexByVertex 映射（根因）

### 修改位置

- 文件：`GameEngine_Ver_1/SharedHost/Importers/FBX/FBXMeshExtractor.swift`
- 结构体：`FBXMeshExtractor.MeshData`
- 函数：`extractMeshFromGeometryNode(_:)`（内部 `emitVertex(cpIndex:pvIndex:)`）

### 修改前（如实代码片段）

```swift
// File: GameEngine_Ver_1/SharedHost/Importers/FBX/FBXMeshExtractor.swift
// Type: FBXMeshExtractor.MeshData
// Purpose (Before): Phase1 仅输出刚体三角网格（positions/normals/uvs/indices）
struct MeshData: Equatable {
    var positions: [SIMD3<Float>]
    var normals: [SIMD3<Float>]
    var uvs: [SIMD2<Float>]?
    var indices: [UInt32]
}
```

### 修改后（如实代码片段）

```swift
// File: GameEngine_Ver_1/SharedHost/Importers/FBX/FBXMeshExtractor.swift
// Type: FBXMeshExtractor.MeshData
// Purpose (After):
// - 为 Phase3 skinning 提供控制点索引映射：Cluster 权重按 control points 索引
struct MeshData: Equatable {
    var positions: [SIMD3<Float>]
    var normals: [SIMD3<Float>]
    var uvs: [SIMD2<Float>]?
    var controlPointIndexByVertex: [Int32]
    var indices: [UInt32]
}
```

并在三角化发射顶点时同步写入 control point index：

```swift
// File: GameEngine_Ver_1/SharedHost/Importers/FBX/FBXMeshExtractor.swift
// Function: emitVertex(cpIndex:pvIndex:)
// Purpose: Phase1 输出顶点流时记录来源 control point index（Phase3 需要）
outPos.append(p)
outCp.append(Int32(cpIndex))
```

---

## 修改点 2：新增 Phase3 FBXSkinningExtractor（Skin/Cluster/IBM/4-influence）

### 修改位置

- 新增文件：`GameEngine_Ver_1/SharedHost/Importers/FBX/FBXSkinningExtractor.swift`
- 类型：`FBXSkinningExtractor`
- 函数：`extractSkinning(doc:geometryId:skeleton:rigidMesh:)`

### 修改前

无（Phase3 解析器不存在）。

### 修改后（如实代码片段）

```swift
// File: GameEngine_Ver_1/SharedHost/Importers/FBX/FBXSkinningExtractor.swift
// Type: FBXSkinningExtractor
// Function: extractSkinning(doc:geometryId:skeleton:rigidMesh:)
// Purpose:
// - 解析 Objects/Deformer: Skin + Cluster
// - 解析 Connections/C("OO", fromId, toId):
//   - Geometry -> Skin -> Cluster -> Model(joint link)
// - 读取 Cluster: Indexes/Weights/Transform/TransformLink
// - 生成每顶点 joints0/weights0（4-influence 裁剪 + 归一化）
// - 生成 jointBindGlobalsModel + inverseBindMatrices + jointMatricesRestPose（bindGlobal * invBind）
static func extractSkinning(
    doc: FBXDocument,
    geometryId: Int64,
    skeleton: FBXSkeletonExtractor.Skeleton,
    rigidMesh: FBXMeshExtractor.MeshData
) throws -> (skinnedMesh: SkinnedMeshData, skin: SkinningData) {
    // ... parse deformers + OO graph ...
    // ... read cluster payload ...
    // ... build influencesByCP ...
    // ... map cp -> expanded vertex stream using rigidMesh.controlPointIndexByVertex ...
    // ... compute bind globals + inverse bind matrices in mesh MODEL space ...
}
```

---

## 修改点 3：AssetManager 支持 `.fbxTemp` 的 skinned mesh 注册与 GPU 构建

### 修改位置

- 文件：`GameEngine_Ver_1/SharedHost/Assets/AssetManager.swift`
- 函数：`setFbxTempSkinnedMesh(name:mesh:)`
- 函数：`loadMeshGPU(resource:variant:)` 中的 `.fbxTemp` 分支

### 修改前（如实代码片段）

```swift
// File: GameEngine_Ver_1/SharedHost/Assets/AssetManager.swift
// Function: loadMeshGPU(resource:variant:)
// Purpose (Before): fbxTemp 仅支持 rigid；skinned variant 直接返回 nil
case .fbxTemp(let name):
    guard variant == .rigid else { return nil }
    // ... build VertexPCN ...
```

### 修改后（如实代码片段）

新增 in-memory skinned mesh 缓存 + 注册接口：

```swift
// File: GameEngine_Ver_1/SharedHost/Assets/AssetManager.swift
// Function: setFbxTempSkinnedMesh(name:mesh:)
// Purpose: 注册/替换 FBX temp 的 skinned mesh，并失效 `.skinned` GPU cache
func setFbxTempSkinnedMesh(name: String, mesh: FBXSkinningExtractor.SkinnedMeshData) {
    fbxTempSkinnedMeshes[name] = mesh
    let key = MeshGPUKey(resource: .fbxTemp(name: name), variant: .skinned)
    meshGpuCache[key] = nil
    meshGpuFailed.remove(key)
}
```

并让 `.fbxTemp` 同时支持 rigid 与 skinned 两种 GPU variant：

```swift
// File: GameEngine_Ver_1/SharedHost/Assets/AssetManager.swift
// Function: loadMeshGPU(resource:variant:)
// Purpose (After): fbxTemp 支持 `.skinned`，构建 VertexSkinned（joints0/weights0）
case .fbxTemp(let name):
    switch variant {
    case .rigid:
        // ... build VertexPCN ...
    case .skinned:
        // ... build VertexSkinned ...
    }
```

---

## 修改点 4：Renderer 允许 `.fbxTemp` 走 skinned pipeline（且避免 vertex layout 错配）

### 修改位置

- 文件：`GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift`
- 函数：`drawRectPass(...)` 中对 `isSkinned` / mesh 选择逻辑
- 新增函数：`getOrLoadSkinnedMeshIfAvailable(_:)`

### 修改前（如实代码片段）

```swift
// File: GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift
// Function: drawRectPass(...)
// Purpose (Before): 仅允许 .glb 进入 skinned pipeline
let isSkinned: Bool = {
    guard skinMats != nil else { return false }
    if case .glb = item.mesh { return true }
    return false
}()
let mesh = isSkinned ? getOrLoadSkinnedMesh(item.mesh) : getOrLoadMesh(item.mesh)
```

### 修改后（如实代码片段）

```swift
// File: GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift
// Function: drawRectPass(...)
// Purpose (After):
// - 只要存在 skin palette 且 skinned mesh variant 可用，就启用 skinned pipeline
// - 若 skinned mesh 不可用，则回退 rigid pipeline，避免 VertexSkinned/VertexPCN layout 错配
let skinnedMesh: MeshGPU? = (skinMats != nil) ? getOrLoadSkinnedMeshIfAvailable(item.mesh) : nil
let isSkinned = (skinnedMesh != nil)
let mesh = skinnedMesh ?? getOrLoadMesh(item.mesh)
```

```swift
// File: GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift
// Function: getOrLoadSkinnedMeshIfAvailable(_:)
// Purpose: 仅在确实存在 `.skinned` 变体时返回；不做 rigid fallback（避免 layout 错配）
private func getOrLoadSkinnedMeshIfAvailable(_ resource: RenderMeshResource) -> MeshGPU? {
    assets.getOrLoadMeshGPU(resource: resource, variant: .skinned)
}
```

---

## 修改点 5：MotionEditor 导入路径接入 Phase3（stay_preview 验收闭环）

### 修改位置

- 文件：`GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift`
- 函数：`runFbxImportA2_2A(tools:assets:)`
- 函数：`tick(ctx:)`（注入/重建 FBX palette）
- 函数：`makeFrame(...)`（选中 mesh 时传入 `jointMatricesModel` 触发 skinned pipeline）

### 修改前（如实代码片段）

```swift
// File: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Function: runFbxImportA2_2A(tools:assets:)
// Purpose (Before): 只注册 rigid fbxTemp mesh，不做 skinning 抽取
assets.setFbxTempMesh(name: tempName, mesh: one.mesh)
```

### 修改后（如实代码片段）

```swift
// File: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Function: runFbxImportA2_2A(tools:assets:)
// Purpose (After): Phase3 抽取 skinning，并注册 `.fbxTemp` 的 `.skinned` 变体用于渲染
if let skel = skelPhase2 {
    let (skinnedMesh, skin) = try FBXSkinningExtractor.extractSkinning(
        doc: doc,
        geometryId: sum.geometryId,
        skeleton: skel,
        rigidMesh: one.mesh
    )
    assets.setFbxTempSkinnedMesh(name: tempName, mesh: skinnedMesh)
    fbxPreviewSkinByTempName[tempName] = skin
    // ... build per-mesh SkeletonLines + SkeletonDebugData caches ...
}
```

并在 `makeFrame` 中对“选中 mesh”传入 palette，触发 skinned pipeline：

```swift
// File: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Function: makeFrame(...)
// Purpose: Phase3（stay_preview）选中 mesh 时，把 joint palette 传入 RenderItem 启用 skinned 渲染
let palette: [simd_float4x4]? = {
    guard let sel = fbxPreviewSelectedMeshIndex, sel == i else { return nil }
    guard let skin = fbxPreviewSkinByTempName[e.name] else { return nil }
    return fbxGizmoController.paletteJointMatricesModel ?? skin.jointMatricesRestPose
}()
RenderItem(
    mesh: .fbxTemp(name: e.name),
    shading: .unlitVertexColor,
    modelMatrix: m,
    skinningMode: .none,
    jointMatricesModel: palette,
    ...
)
```

---

## 修改点 6：Gizmo Controller 支持注入 skeleton（复用 palette 重建逻辑）

### 修改位置

- 文件：`GameEngine_Ver_1/MotionEditorApp/Runtime/SkeletonEditing/MotionEditorSkeletonGizmoController.swift`
- 函数：`setInjectedSkeletonDebugData(_:lines:)`

### 修改前

只能从 `.glb` 通过 `AssetManager.getOrLoadSkeletonDebugData(resourceName:)` 加载 skeleton。

### 修改后（如实代码片段）

```swift
// File: GameEngine_Ver_1/MotionEditorApp/Runtime/SkeletonEditing/MotionEditorSkeletonGizmoController.swift
// Function: setInjectedSkeletonDebugData(_:lines:)
// Purpose: Phase3 stay_preview：允许从 FBX（不经 GLB）注入 skeleton bind/invBind 信息并复用 gizmo 编辑/重建 palette
func setInjectedSkeletonDebugData(
    _ skeleton: GltfSkeletonDebugLoader.SkeletonDebugData?,
    lines: GltfSkeletonLoader.SkeletonLines?
) {
    cachedSkeleton = skeleton
    cachedSkeletonLines = lines
    cachedExtraLocalRot = nil
    cachedBindLocalTRS = nil
    paletteJointMatricesModel = nil
}
```

---

## 验收方式（stay_preview）

1. MotionEditor → FBX 面板 → Run (A2/2A.fbx)\n
2. 点选 mesh 列表某一项（会高亮 outline）\n
3. 若该 mesh 有 Cluster skinning 数据：渲染会使用 `.fbxTemp` 的 `.skinned` 变体 + joint palette，出现可见形变（无需先生成 GLB）。

