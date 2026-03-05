# 20260305_125629_fbx_phase1_static_mesh_extract_and_preview

## 目的 / 背景

在 **FBX Phase 0.5（encoding=1 数组解压）通过**之后，进入 **Phase 1：静态网格语义抽取与预览闭环**：

- 从 `FBXDocument` 的 `Objects/Geometry` 抽取并三角化
  - `Vertices`（double[]/float[]，x/y/z…）
  - `PolygonVertexIndex`（int[]，负数表示 polygon 结束，索引为 `-v-1`）
  - 可选：`LayerElementNormal` / `LayerElementUV`（覆盖常见 mapping/reference）
- 在 MotionEditor 里把抽取结果注册为“内存 mesh”，并渲染预览（不走 glb）。

---

## 变更总览

- **新增**：`GameEngine_Ver_1/SharedHost/Importers/FBX/FBXMeshExtractor.swift`
  - 新增 `FBXMeshExtractor.extractBestMesh(doc:)`：从 DOM 抽取 “best mesh” 并三角化输出 `MeshData` + `MeshSummary`
- **修改**：`GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift`
  - `RenderMeshResource` 新增 `.fbxTemp(name:)`：用于 “内存 mesh” 渲染资源定位
- **修改**：`GameEngine_Ver_1/SharedHost/Assets/AssetManager.swift`
  - 增加 `fbxTempMeshes` 临时存储
  - 增加 `setFbxTempMesh(name:mesh:)`：注册/替换内存 mesh，并失效 MeshGPU 缓存
  - `loadMeshGPU` 增加 `.fbxTemp` 分支：把 `MeshData` 上传为 `MeshGPU`（rigid）
- **修改**：`GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift`
  - 导入成功后：执行 `FBXMeshExtractor` 抽网格 → `assets.setFbxTempMesh` 注册 → 设置 `fbxPreviewMeshName` → 生成额外 RenderItem 渲染预览
  - 日志：输出 `[FBXMesh]` 统计和 bounds

---

## 详细修改（含前/后对照）

### 1) 新增：FBX 静态网格抽取与三角化

#### After（新增文件）

```swift
// Path: GameEngine_Ver_1/SharedHost/Importers/FBX/FBXMeshExtractor.swift
// Function: FBXMeshExtractor.extractBestMesh(doc:)
// Purpose:
// - Phase 1：从 FBX DOM 抽取静态网格数据（positions/normals/uvs/indices）
// - 使用 PolygonVertexIndex 的负数结束标记进行 polygon 分组，并用 triangle fan 三角化
static func extractBestMesh(doc: FBXDocument) throws -> (mesh: MeshData, summary: MeshSummary) {
    guard let objects = doc.findFirst(path: ["Objects"]) else { throw ExtractError.objectsMissing }
    let geos = objects.children(named: "Geometry")
    guard !geos.isEmpty else { throw ExtractError.noGeometry }

    var best: (mesh: MeshData, summary: MeshSummary)? = nil
    for g in geos {
        guard isMeshGeometry(g) else { continue }
        if let (mesh, sum) = try? extractMeshFromGeometryNode(g) {
            if best == nil || sum.triangleCount > (best?.summary.triangleCount ?? 0) {
                best = (mesh, sum)
            }
        }
    }
    if let best { return best }

    let first = geos[0]
    if !isMeshGeometry(first) { throw ExtractError.geometryNotMesh(name: geometryDisplayName(first)) }
    return try extractMeshFromGeometryNode(first)
}
```

---

### 2) RenderMeshResource：新增 `.fbxTemp(name:)`（内存 mesh 资源）

#### Before

```swift
// Path: GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift
// Type: RenderMeshResource
// Purpose: Renderer 可加载/绘制的 mesh 资源枚举（当时仅支持 obj/stl/glb）
enum RenderMeshResource: Hashable {
    case obj(name: String)
    case stl(name: String)
    case glb(name: String)
}
```

#### After

```swift
// Path: GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift
// Type: RenderMeshResource
// Purpose:
// - Phase 1：支持 FBX 导入预览的“内存 mesh”，不需要先生成 glb 落盘
enum RenderMeshResource: Hashable {
    case obj(name: String)
    case stl(name: String)
    /// glTF binary container.
    case glb(name: String)
    /// In-memory mesh uploaded via `AssetManager` (used for FBX Phase 1 preview).
    case fbxTemp(name: String)
}
```

---

### 3) AssetManager：临时 mesh store + MeshGPU 上传

#### Before

```swift
// Path: GameEngine_Ver_1/SharedHost/Assets/AssetManager.swift
// Function: loadMeshGPU(resource:variant:)
// Purpose: 仅支持 obj/stl/glb -> MeshGPU
private func loadMeshGPU(resource: RenderMeshResource, variant: MeshGPUVariant) -> MeshGPU? {
    switch resource {
    case .obj(let name):
        return Renderer.makeObjMesh(device: device, resourceName: name, resourceExtension: "obj")
    case .stl(let name):
        return Renderer.makeStlMesh(device: device, resourceName: name, resourceExtension: "stl")
    case .glb(let name):
        // ... 解析 glb 并上传 MeshGPU ...
        return /* MeshGPU */
    }
}
```

#### After（新增 setFbxTempMesh + 新增 .fbxTemp 分支）

```swift
// Path: GameEngine_Ver_1/SharedHost/Assets/AssetManager.swift
// Function: setFbxTempMesh(name:mesh:)
// Purpose:
// - 注册/替换内存 mesh（FBX Phase 1 预览）
// - 使 MeshGPU 缓存失效：确保替换 mesh 后下一帧重新上传
func setFbxTempMesh(name: String, mesh: FBXMeshExtractor.MeshData) {
    fbxTempMeshes[name] = mesh
    let key = MeshGPUKey(resource: .fbxTemp(name: name), variant: .rigid)
    meshGpuCache[key] = nil
    meshGpuFailed.remove(key)
}
```

```swift
// Path: GameEngine_Ver_1/SharedHost/Assets/AssetManager.swift
// Function: loadMeshGPU(resource:variant:)
// Purpose:
// - 新增 .fbxTemp：把 MeshData.positions/normals/indices 上传为 rigid MeshGPU
private func loadMeshGPU(resource: RenderMeshResource, variant: MeshGPUVariant) -> MeshGPU? {
    switch resource {
    // ... obj/stl/glb ...
    case .fbxTemp(let name):
        guard variant == .rigid else { return nil }
        guard let mesh = fbxTempMeshes[name] else { return nil }
        guard mesh.positions.count == mesh.normals.count, !mesh.positions.isEmpty else { return nil }

        let albedo = SIMD3<Float>(0.78, 0.78, 0.82) // neutral gray
        var vertices: [VertexPCN] = []
        vertices.reserveCapacity(mesh.positions.count)
        for i in 0..<mesh.positions.count {
            vertices.append(VertexPCN(position: mesh.positions[i], color: albedo, normal: mesh.normals[i]))
        }
        return makeMeshBuffers(vertices: vertices, indices: mesh.indices,
                               vertexLabel: "Mesh.FBXTemp.Vertices", indexLabel: "Mesh.FBXTemp.Indices")
    }
}
```

---

### 4) MotionEditor：导入后抽 mesh + 注册 + 预览渲染 + 日志

#### Before

```swift
// Path: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Function: runFbxImportA2_2A(tools:)
// Purpose: 仅解析 DOM 并输出 FBXDump 摘要，不会抽网格/渲染预览
private func runFbxImportA2_2A(tools: MotionEditorToolState) {
    // ... Data(contentsOf:) ...
    let doc = try FBXBinaryParser.parse(data, debugName: debugName)
    let lines = FBXDump.makeSummaryLines(doc)
    for l in lines { tools.appendFbxImportLogLine(l) }
}
```

#### After

```swift
// Path: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Function: runFbxImportA2_2A(tools:assets:)
// Purpose:
// - Phase 1：DOM 解析后执行 FBXMeshExtractor 抽取网格
// - 注册为 AssetManager 内存 mesh，并启用预览渲染（RenderMeshResource.fbxTemp）
// - 输出 [FBXMesh] 统计与 bounds，便于验收与定位
private func runFbxImportA2_2A(tools: MotionEditorToolState, assets: AssetManager) {
    // ... Data(contentsOf:) ...
    let doc = try FBXBinaryParser.parse(data, debugName: debugName)
    do {
        let extracted = try FBXMeshExtractor.extractBestMesh(doc: doc)
        let sum = extracted.summary
        tools.appendFbxImportLogLine("[FBXMesh] selected id=\\(sum.geometryId) name=\\(sum.geometryName) tris=\\(sum.triangleCount) verts=\\(sum.vertexCount) normals=\\(sum.hasNormals) uvs=\\(sum.hasUVs)")
        tools.appendFbxImportLogLine("[FBXMesh] bounds min=\\(sum.boundsMin) max=\\(sum.boundsMax)")

        let tempName = "A2/2A"
        assets.setFbxTempMesh(name: tempName, mesh: extracted.mesh)
        fbxPreviewMeshName = tempName
        tools.appendFbxImportLogLine("[FBXMesh] preview=enabled resource=.fbxTemp(name: \"\\(tempName)\")")
    } catch {
        tools.appendFbxImportLogLine("[FBXMesh] extract FAILED error=\\(error)")
    }

    let lines = FBXDump.makeSummaryLines(doc)
    for l in lines { tools.appendFbxImportLogLine(l) }
}
```

```swift
// Path: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Function: makeFrame(viewportLayout:skeletonStyleMode:)
// Purpose:
// - 生成 RenderFrame 时：在原 skeleton viewer item 之外，追加 fbxTemp 预览 item
// - 预览网格在 x 方向做了偏移，避免与骨骼重叠
let previewItems: [RenderItem] = {
    guard let name = fbxPreviewMeshName else { return [] }
    var m = matrix_identity_float4x4
    m.columns.3.x = 1.8
    return [
        RenderItem(
            mesh: .fbxTemp(name: name),
            shading: .litLambert,
            modelMatrix: m,
            skinningMode: .none,
            jointMatricesModel: nil,
            debugDrawAxes: true,
            debugDrawSkeleton: false,
            // ...
        )
    ]
}()
```

---

## 验收方式（Phase 1）

1. 进入 MotionEditor，点击左上角 **FBX** → 面板里点击 **Run**
2. 日志面板出现：
   - `[FBXMesh] selected ... tris=... verts=...`
   - `[FBXMesh] preview=enabled resource=.fbxTemp(name: "A2/2A")`
3. 画面中（骨骼预览右侧）出现一个 **静态网格预览**（Lambert 灰色，带坐标轴）。

---

## 影响范围 / 约束

- `.fbxTemp` 目前仅支持 **rigid** 上传（Phase 1 静态网格闭环），不涉及骨骼/蒙皮/动画。
- 后续 Phase 2+ 将在此基础上补齐 skeleton/skin/anim，并最终生成 glTF/GLB 以复用现有渲染加载链路。

