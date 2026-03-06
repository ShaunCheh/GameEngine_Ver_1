20260306_170755_fbx_phase3_followups_skin_graph_bidirectional_fix_optional_unwrap_and_matrix_layout_detection

## 背景 / 目的

在 `20260306_152649_fbx_phase3_stay_preview_skinning_fbxTemp_skinned_mesh.md` 的 Phase3（stay_preview）落地之后，继续在 MotionEditor 用 `A2/2A.fbx` 实测发现：

1. **所有 mesh 都未抽到 skinning**：日志显示 `FBXSkinningExtractor: no Skin Deformer connected to Geometry(...)`，最终 `skinnedMeshes=0/13`，导致 mesh 不会形变。
2. 修复连接图后，`skinnedMeshes` 可达 `13/13`，但出现新的表现：
   - **绿色骨架线条消失**（导入后或选中后看不到骨架 debug lines）
   - **选中某些 mesh 出现“从原点沿 Y 轴向上发散的射线束”**（典型顶点被 skinning palette 拉飞）
3. 过程中出现一次 **Swift 编译错误**：
   - `FBXSkinningExtractor.swift:137:78 Value of optional type '[Int64]?' must be unwrapped ...`

本记录覆盖以上问题的定位与对应改动（含编译错误修复），并用代码块如实给出修改前/后关键片段。

---

## 修改 1：FBXSkinningExtractor 连接图改为双向解析（Geometry↔Skin、Skin↔Cluster、Cluster↔Model）

### 问题

不同 FBX 导出器对 `Connections/C("OO", fromId, toId)` 的边方向不一致：
- 有的产出 `Geometry -> Skin`
- 有的产出 `Skin -> Geometry`

原实现只查 `Geometry -> Skin`，因此会误判“Geometry 没有关联 Skin”，即使 FBX 实际存在 Deformer。

### 修改位置

- 文件：`GameEngine_Ver_1/SharedHost/Importers/FBX/FBXSkinningExtractor.swift`
- 函数：`extractSkinning(doc:geometryId:skeleton:rigidMesh:)`

### 修改前（如实代码片段）

```swift
// File: GameEngine_Ver_1/SharedHost/Importers/FBX/FBXSkinningExtractor.swift
// Function: extractSkinning(...)
// Purpose (Before): 仅按 Geometry -> Skin 的方向查找 Skin
var toListByFrom: [Int64: [Int64]] = [:]
for c in conns.children {
    // ...
    toListByFrom[conn.fromId, default: []].append(conn.toId)
}

// 1) Geometry -> Skin
let skinIds: [Int64] = (toListByFrom[geometryId] ?? []).filter { id in
    deformerById[id]?.type == "Skin"
}
guard let skinId = skinIds.first else { throw ExtractError.noSkinForGeometry(geoId: geometryId) }
```

### 修改后（如实代码片段）

```swift
// File: GameEngine_Ver_1/SharedHost/Importers/FBX/FBXSkinningExtractor.swift
// Function: extractSkinning(...)
// Purpose (After): 支持 Geometry <-> Skin / Skin <-> Cluster / Cluster <-> Model 的双向连接解析
var toListByFrom: [Int64: [Int64]] = [:]
var fromListByTo: [Int64: [Int64]] = [:]
for c in conns.children {
    // ...
    toListByFrom[conn.fromId, default: []].append(conn.toId)
    fromListByTo[conn.toId, default: []].append(conn.fromId)
}

// 1) Geometry <-> Skin
let skinIds: [Int64] = ((toListByFrom[geometryId] ?? []) + (fromListByTo[geometryId] ?? [])).filter { id in
    deformerById[id]?.type == "Skin"
}
guard let skinId = skinIds.first else { throw ExtractError.noSkinForGeometry(geoId: geometryId) }

// 2) Skin <-> Cluster
let clusterIds: [Int64] = ((toListByFrom[skinId] ?? []) + (fromListByTo[skinId] ?? [])).filter { id in
    deformerById[id]?.type == "Cluster"
}
```

并将 Cluster 与 joint Model 的连接也改为双向，并优先选择能映射到 skeleton joints 的 modelId：

```swift
// File: GameEngine_Ver_1/SharedHost/Importers/FBX/FBXSkinningExtractor.swift
// Function: extractSkinning(...)
// Purpose: Cluster <-> Model link：选择一个确实存在于 skeleton 的 joint modelId
let linked: [Int64] = ((toListByFrom[cid] ?? []) + (fromListByTo[cid] ?? []))
guard let linkModelId = linked.first(where: { jointIndexByModelId[$0] != nil }) else {
    throw ExtractError.malformedCluster(clusterId: cid, reason: "missing Cluster<->Model link ...")
}
```

---

## 编译错误修复：可选数组拼接的 `??` 优先级问题

### 错误现象

编译报错：

```
FBXSkinningExtractor.swift:137:78 Value of optional type '[Int64]?' must be unwrapped to a value of type '[Int64]'
```

### 根因

写法 `toListByFrom[id] ?? [] + fromListByTo[id] ?? []` 的 `??` 与 `+` 优先级组合会让表达式类型变得不明确，触发可选类型未解包。

### 修复（如实代码片段）

```swift
// File: GameEngine_Ver_1/SharedHost/Importers/FBX/FBXSkinningExtractor.swift
// Function: extractSkinning(...)
// Purpose: 显式括号，确保两边都变成非 optional 数组再拼接
((toListByFrom[someId] ?? []) + (fromListByTo[someId] ?? []))
```

---

## 修改 2：Transform/TransformLink 矩阵布局自动判别（row-major vs column-major），避免顶点拉飞

### 问题

在连接图修复后，`skinnedMeshes` 可以抽满，但选中某些 mesh 会出现“从原点向上发散的射线束”。这通常意味着：

- Cluster 的 `Transform`/`TransformLink` 的 16 个标量被按错误布局解释（行主/列主颠倒，近似转置）
- 导致 `jointBindModel / inverseBind` 计算错误，最终 skinning palette 将顶点拉飞

### 修改位置

- 文件：`GameEngine_Ver_1/SharedHost/Importers/FBX/FBXSkinningExtractor.swift`
- 函数：`extractSkinning(doc:geometryId:skeleton:rigidMesh:)`
- 辅助函数：新增 `mat4FromColumnMajor16(_:)`

### 修改前（如实代码片段）

```swift
// File: GameEngine_Ver_1/SharedHost/Importers/FBX/FBXSkinningExtractor.swift
// Function: extractSkinning(...)
// Purpose (Before): 强制按 row-major 解释 Transform/TransformLink
let meshBind = mat4FromRowMajor16(meshBindArr)
let linkBind = mat4FromRowMajor16(linkBindArr)
let meshInv = simd_inverse(meshBind)
let jointBindModel = meshInv * linkBind
```

### 修改后（如实代码片段）

```swift
// File: GameEngine_Ver_1/SharedHost/Importers/FBX/FBXSkinningExtractor.swift
// Function: extractSkinning(...)
// Purpose (After):
// - 使用 Phase2 skeleton 的 jointGlobalRest 作为 reference
// - 对比 TransformLink 的 row-major 与 column-major 两种解释误差，自动选择布局
if layout == nil {
    let ref = skeleton.jointGlobalRest[jointIndex]
    let linkRow = mat4FromRowMajor16(linkBindArr)
    let linkCol = mat4FromColumnMajor16(linkBindArr)
    let errRow = linkBindError(linkRow, ref)
    let errCol = linkBindError(linkCol, ref)
    layout = (errCol < errRow) ? .columnMajor : .rowMajor
}

let meshBind: simd_float4x4 = {
    switch layout ?? .rowMajor {
    case .rowMajor: return mat4FromRowMajor16(meshBindArr)
    case .columnMajor: return mat4FromColumnMajor16(meshBindArr)
    }
}()
let linkBind: simd_float4x4 = {
    switch layout ?? .rowMajor {
    case .rowMajor: return mat4FromRowMajor16(linkBindArr)
    case .columnMajor: return mat4FromColumnMajor16(linkBindArr)
    }
}()
let meshInv = meshInvBase ?? simd_inverse(meshBind)
let jointBindModel = meshInv * linkBind
```

并新增 column-major 解释函数：

```swift
// File: GameEngine_Ver_1/SharedHost/Importers/FBX/FBXSkinningExtractor.swift
// Function: mat4FromColumnMajor16(_:)
// Purpose: 将 16 个标量按 column-major 解释为 simd_float4x4
private static func mat4FromColumnMajor16(_ a: [Double]) -> simd_float4x4 {
    // ... columns: (v0,v1,v2,v3), (v4,v5,v6,v7), (v8,v9,v10,v11), (v12,v13,v14,v15) ...
}
```

---

## 修改 3：MotionEditor 让骨架“可见且可动”（bind pose 立即显示 + palette 驱动更新）

### 问题

导入后骨架会“消失”，以及即使 skinning 生效也看不到骨骼变化，原因是：

- `fbxPreviewSkeletonLines` 之前主要来自 Phase2 的一次性 rest pose lines
- Phase3 后骨骼应当由 **palette 驱动的 jointGlobal** 更新，否则用户无法确认“骨骼是否在动”

### 修改位置

- 文件：`GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift`
- 函数：`tick(ctx:)`（每帧用 palette 反推 jointGlobal 并更新 `fbxPreviewSkeletonLines`）
- 函数：`runFbxImportA2_2A(tools:assets:)`（导入后立即把选中 mesh 的 bind-pose skeleton 显示出来）

### 修改前（如实代码片段）

在 `tick(ctx:)` 里，当选中 FBX preview mesh 时，会对 `fbxGizmoController` 施加用于验证的关节旋转，但**不会**从 palette 重建 `fbxPreviewSkeletonLines`：

```swift
// File: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Function: tick(ctx:)
// Purpose (Before): 只做 auto-rotation，不从 palette 重建 fbxPreviewSkeletonLines（骨架看起来“不动/消失”）
let jointCount = dbg.jointParents.count
if jointCount > 1 {
    let j = 1
    let t = Float(CFAbsoluteTimeGetCurrent())
    let angle = sin(t * 0.7) * (25.0 * (Float.pi / 180.0))
    let start = simd_quatf(angle: 0, axis: SIMD3<Float>(0, 0, 1))
    fbxGizmoController.applyRotationAbsolute(jointIndex: j,
                                            axisLocal: SIMD3<Float>(0, 1, 0),
                                            angleRad: angle,
                                            startExtraRot: start)
}
```

### 修改后（如实代码片段）

在 `tick(ctx:)` 里，**每帧**用 palette 与 inverseBind 反推 jointGlobal，并生成骨架线段：

```swift
// File: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Function: tick(ctx:)
// Purpose (After): 用 palette 反推 jointGlobal，重建 fbxPreviewSkeletonLines，让用户能看到骨骼在动
if let skin = fbxPreviewSkinByTempName[name],
   let palette = fbxGizmoController.paletteJointMatricesModel,
   palette.count == skin.inverseBindMatrices.count,
   palette.count == skin.jointParents.count,
   !palette.isEmpty {
    // palette[j] = jointGlobal[j] * inverseBind[j]  =>  jointGlobal = palette * inverse(inverseBind)
    var globals: [simd_float4x4] = []
    globals.reserveCapacity(palette.count)
    for j in 0..<palette.count {
        globals.append(palette[j] * simd_inverse(skin.inverseBindMatrices[j]))
    }
    let pos: [SIMD3<Float>] = globals.map { m in
        SIMD3<Float>(m.columns.3.x, m.columns.3.y, m.columns.3.z)
    }
    var vtx: [RenderLineVertex] = []
    vtx.reserveCapacity(palette.count * 2)
    let col = SIMD3<Float>(0.15, 0.95, 0.35)
    for j in 0..<skin.jointParents.count {
        let p = skin.jointParents[j]
        if p < 0 || p >= pos.count { continue }
        vtx.append(RenderLineVertex(positionWorld: pos[p], color: col))
        vtx.append(RenderLineVertex(positionWorld: pos[j], color: col))
    }
    fbxPreviewSkeletonLines = vtx
}
```

导入完成后立即显示所选 mesh 的 bind pose skeleton（避免“导入后瞬间骨架消失”）：

```swift
// File: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Function: runFbxImportA2_2A(tools:assets:)
// Purpose: 导入后立即把 selected mesh 的 bind-pose skeleton lines 写入 fbxPreviewSkeletonLines
if let bindLines = fbxPreviewSkeletonLinesByTempName[name] {
    // ... convert to RenderLineVertex into fbxPreviewSkeletonLines ...
}
```

---

## 小结（到当前为止）

- 连接图双向解析后：`A2/2A.fbx` 能从 `0/13` 变为 `13/13` 抽到 skinning。
- 编译错误：已通过显式括号 `((a ?? []) + (b ?? []))` 修复。
- “射线束/拉飞”问题：通过 Transform/TransformLink 矩阵布局自动判别（row/col）进行根因修正。
- 骨架可见性：导入后立即显示 bind pose；每帧用 palette 驱动更新骨架线条，便于肉眼验收骨骼是否在动。

