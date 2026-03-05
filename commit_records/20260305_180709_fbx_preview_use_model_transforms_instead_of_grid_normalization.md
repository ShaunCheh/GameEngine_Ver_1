# 20260305_180709_fbx_preview_use_model_transforms_instead_of_grid_normalization

## 背景 / 现象

当前 FBX 多 mesh 预览为了“看得见”，采用了调试用的：

- 网格排布（grid layout）
- 每个 mesh 归一化到固定视觉尺寸（per-mesh normalization）

这会导致：

- mesh 不在 FBX 文件原始位置/层级关系上
- 尺寸不反映 FBX 原始设置（被归一化+滑条二次缩放）

目标：**改为按 FBX 文件原始设置放置（尺寸、位置）**。

## 根因

Phase 1 的预览只从 `Objects/Geometry` 抽取网格数据（Vertices/Indices/Normals/UVs），**没有把 `Objects/Model` 的 TRS（Lcl Translation/Rotation/Scaling）以及 `Connections` 里 Geometry↔Model、Model↔Model 的关系应用到渲染的 `modelMatrix`**，因此只能用“网格排布”做可视化调试。

## 修改概述

- 新增 `FBXModelPlacementExtractor`：
  - 解析 `Objects/Model` 的本地 TRS
  - 解析 `Connections/C("OO", childId, parentId)`：
    - Model→Model：构建层级并计算 global matrix
    - Geometry→Model：建立 Geometry 与 Model 的绑定（用于 mesh 放置）
- MotionEditor 预览：
  - 移除 grid 布局与 per-mesh normalization
  - 每个 mesh 直接使用其绑定的 `Model global matrix`（再乘用户滑条的 uniform scale）
  - 依据所有 mesh 的世界空间 bounds 自动对准 Orbit 相机 target/距离，避免“原始坐标很远导致看不见”

## 代码修改（如实对比：修改前 / 修改后）

### 1) MotionEditor 渲染：从 grid/normalize 改为 Model Transform 放置

#### 修改前（grid + per-mesh normalize）

```swift
// Path: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Function: makeFrame(...)
// Purpose: Phase1 调试预览：把多个 mesh 网格排布，并把每个 mesh 归一化到固定视觉尺寸

// ... 省略 ...
let cols = 4
let rows = Int(ceil(Double(fbxPreviewMeshes.count) / Double(cols)))
let targetExtentWorld: Float = 0.9
let spacing = max(0.6, targetExtentWorld * 1.35) * max(0.25, fbxPreviewMeshScale)
let base = SIMD3<Float>(0.9, 0, 0)

for (i, e) in fbxPreviewMeshes.enumerated() {
    let col = i % cols
    let row = i / cols
    let col0 = Float(col) - Float(cols - 1) * 0.5
    let row0 = Float(row) - Float(max(0, rows - 1)) * 0.5
    let offset = base + SIMD3<Float>(col0 * spacing, 0, row0 * spacing)

    let d = e.boundsMax - e.boundsMin
    let extent = max(d.x, max(d.y, d.z))
    let normalize: Float = (extent.isFinite && extent > 1e-3) ? (targetExtentWorld / extent) : 1.0
    let s = simd_float4x4.scaleUniform(fbxPreviewMeshScale * normalize)

    let t0 = simd_float4x4.translation(-e.center)
    let t1 = simd_float4x4.translation(offset)
    let m = t1 * s * t0

    // RenderItem(... modelMatrix: m ...)
}
```

#### 修改后（按 FBX Model global matrix 放置）

```swift
// Path: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Function: makeFrame(...)
// Purpose: Phase1 预览改为“按 FBX 原始 Model Transform 放置”，不再做网格排布/归一化

for (i, e) in fbxPreviewMeshes.enumerated() {
    // Place meshes using FBX's original Model transforms (global), not the debug grid layout.
    // Keep the UI scale slider as an additional uniform scale (default 1.0).
    let s = simd_float4x4.scaleUniform(fbxPreviewMeshScale)
    let m = e.modelGlobal * s

    // RenderItem(... modelMatrix: m ...)
}
```

### 2) Phase1 导入：为每个 Geometry 找到绑定的 Model，并计算 global matrix

#### 修改前（仅 Geometry，未应用 Model/Connections）

```swift
// Path: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Function: runFbxImportA2_2A(...)
// Purpose: Phase1 仅提取 Geometry 作为 rigid mesh，并记录 bounds/center 用于 grid preview

let extractedAll = try FBXMeshExtractor.extractAllMeshes(doc: doc)
for (i, one) in extractedAll.enumerated() {
    let sum = one.summary
    let center = (sum.boundsMin + sum.boundsMax) * 0.5
    // ... setFbxTempMesh ...
    fbxPreviewMeshes.append(FbxPreviewMeshEntry(name: tempName, center: center, boundsMin: ..., boundsMax: ..., triangleCount: ...))
}
tools.appendFbxImportLogLine("[FBXMesh] autoFit disabled (gridPreview uses normalization)")
```

#### 修改后（提取 placement + 计算世界 bounds 聚焦相机）

```swift
// Path: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Function: runFbxImportA2_2A(...)
// Purpose: Phase1 在 Geometry 抽取之外，增加 Model placement：Geometry→Model 绑定 + Model global matrix

let extractedAll = try FBXMeshExtractor.extractAllMeshes(doc: doc)
let placement = try? FBXModelPlacementExtractor.extractPlacement(doc: doc)

var worldMin = SIMD3<Float>(repeating: Float.greatestFiniteMagnitude)
var worldMax = SIMD3<Float>(repeating: -Float.greatestFiniteMagnitude)

for (i, one) in extractedAll.enumerated() {
    let sum = one.summary
    let geoId = sum.geometryId
    let modelId = placement?.modelIdByGeometryId[geoId]
    let modelName = modelId.flatMap { placement?.modelNameById[$0] }
    let modelGlobal = modelId.flatMap { placement?.modelGlobalById[$0] } ?? matrix_identity_float4x4

    // ... 用 modelGlobal 变换 local AABB 八个角，累计 worldMin/worldMax ...

    fbxPreviewMeshes.append(
        FbxPreviewMeshEntry(
            name: tempName,
            boundsMin: sum.boundsMin,
            boundsMax: sum.boundsMax,
            triangleCount: sum.triangleCount,
            geometryId: geoId,
            modelId: modelId,
            modelName: modelName,
            modelGlobal: modelGlobal
        )
    )
}

tools.appendFbxImportLogLine("[FBXMesh] placement=fbxModelTransforms (no grid normalization)")

// Focus camera on imported content (placement may be far from origin).
orbitRig.target = (worldMin + worldMax) * 0.5
orbitRig.distance = max(orbitRig.distance, max(3.0, extent * 1.25))
```

### 3) 新增：`FBXModelPlacementExtractor`

```swift
// Path: GameEngine_Ver_1/SharedHost/Importers/FBX/FBXModelPlacementExtractor.swift
// Type: FBXModelPlacementExtractor
// Function: extractPlacement(doc:)
// Purpose:
// - 解析 Objects/Model 的 Lcl TRS
// - 解析 Connections 的 OO 关系：Model→Model 层级、Geometry→Model 绑定
// - 计算 Model global matrices（当前与 Phase2 一致：未覆盖 Pre/PostRotation、Pivot、GeometricTransform）

enum FBXModelPlacementExtractor {
    struct Placement { /* modelGlobalById / modelNameById / modelIdByGeometryId */ }
    static func extractPlacement(doc: FBXDocument) throws -> Placement { /* ... */ }
}
```

## 说明 / 限制

- 当前 placement 的旋转/层级计算与 Phase2 保持一致（简化版）：
  - **未处理**：RotationOrder、PreRotation/PostRotation、Pivot、GeometricTransform 等 FBX 完整变换语义
  - 因此“与 DCC 完全一致”的精度，需要在后续阶段补齐上述语义

## 验收方式

- 导入 `A2/2A.fbx` 后：
  - 多 mesh 不再网格排布
  - mesh 的相对位置/尺寸回到 FBX 原始设置（在当前 TRS 简化语义范围内）
  - 相机自动对准内容（不需要手动把视角拖到很远去找模型）

