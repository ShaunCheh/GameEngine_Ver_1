20260305_215107_motioneditor_fbx_import_remove_auto_cam_fit

## 目标

去掉 **FBX 解析/导入完成后** 对相机的自动对焦（自动改 `orbitRig.target` / `orbitRig.distance`），避免导入资源时相机视角被强制跳转。

## 修改范围

- 文件：`GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift`
- 函数：`runFbxImportA2_2A(tools:assets:)`

## 修改前（导入完成会自动对焦）

### 1) 统计导入内容的 world bounds（用于相机对焦目标）

```swift
// File: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Function: runFbxImportA2_2A(tools:assets:)
// 功能: 追踪导入内容整体 world bounds，供后续相机自动对焦使用
// Track overall world bounds for camera targeting (using Model transforms).
var worldMin = SIMD3<Float>(repeating: Float.greatestFiniteMagnitude)
var worldMax = SIMD3<Float>(repeating: -Float.greatestFiniteMagnitude)

// Expand overall world bounds using transformed local AABB corners.
let bmin = sum.boundsMin
let bmax = sum.boundsMax
let corners: [SIMD3<Float>] = [
    SIMD3<Float>(bmin.x, bmin.y, bmin.z),
    SIMD3<Float>(bmax.x, bmin.y, bmin.z),
    SIMD3<Float>(bmin.x, bmax.y, bmin.z),
    SIMD3<Float>(bmax.x, bmax.y, bmin.z),
    SIMD3<Float>(bmin.x, bmin.y, bmax.z),
    SIMD3<Float>(bmax.x, bmin.y, bmax.z),
    SIMD3<Float>(bmin.x, bmax.y, bmax.z),
    SIMD3<Float>(bmax.x, bmax.y, bmax.z),
]
for c in corners {
    let p4 = modelGlobal * SIMD4<Float>(c.x, c.y, c.z, 1)
    let p = SIMD3<Float>(p4.x, p4.y, p4.z)
    if isFinite3(p) {
        worldMin = simd_min(worldMin, p)
        worldMax = simd_max(worldMax, p)
    }
}
```

### 2) 用 world bounds 直接修改相机轨道参数（自动对焦/取景）

```swift
// File: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Function: runFbxImportA2_2A(tools:assets:)
// 功能: 导入完成后自动改 orbitRig，使相机对焦到导入内容中心并拉远到合适距离
// Focus camera on imported content (placement may be far from origin).
if isFinite3(worldMin), isFinite3(worldMax),
   worldMin.x <= worldMax.x, worldMin.y <= worldMax.y, worldMin.z <= worldMax.z {
    let centerWorld = (worldMin + worldMax) * 0.5
    let d = worldMax - worldMin
    let extent = max(d.x, max(d.y, d.z))
    orbitRig.target = centerWorld
    orbitRig.distance = max(orbitRig.distance, max(3.0, extent * 1.25))
    fbxPreviewMeshCenter = centerWorld
}
```

## 修改后（导入完成不再自动对焦）

导入流程仍然会解析 FBX、抽取 mesh、更新面板 mesh 列表与选中项，但 **不再**：

- 计算 `worldMin/worldMax`（不再为相机对焦做整体 bounds 聚合）
- 变换 AABB corners 扩展 world bounds
- 修改 `orbitRig.target` / `orbitRig.distance`

对应位置现在直接进入“发布 mesh 列表到面板 UI”：

```swift
// File: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Function: runFbxImportA2_2A(tools:assets:)
// 功能: 导入完成后仅更新预览 mesh 列表/选择，不再改动相机(orbitRig)状态
// Use original FBX placement (Model transforms), not the debug grid normalization.
tools.appendFbxImportLogLine("[FBXMesh] placement=fbxModelTransforms (no grid normalization)")

// Publish mesh list to panel UI.
let listItems: [MotionEditorToolState.FbxPreviewMeshListItem] = fbxPreviewMeshes.enumerated().map { (i, e) in
    let dn = e.modelName ?? "geoId=\\(e.geometryId)"
    return MotionEditorToolState.FbxPreviewMeshListItem(
        index: i,
        resourceName: e.name,
        displayName: dn,
        triangleCount: e.triangleCount
    )
}
tools.setFbxPreviewMeshList(listItems)
```

## 行为变化（对外可见）

- **之前**：每次 FBX 导入完成后，相机会自动对焦到导入内容中心并调整距离（视角会跳）。
- **现在**：FBX 导入完成后相机保持不变；预览 mesh 列表与选中逻辑不受影响。

