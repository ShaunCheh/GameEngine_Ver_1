20260302_210847_gizmo_annulus_to_torus_tube

## 目的

把旋转 gizmo 的三轴环从 **annulus（平面环带）**改为 **torus tube（3D 圆管环）**，提升视觉一致性（避免 screen-facing 时 Z 环看起来明显更粗、X/Y 环明显更细的透视观感），并同步更新 CPU hit-test 的命中 band，使交互命中范围与新的 tube 粗细一致。

本阶段采用“近似屏幕恒定粗细”策略：以 gizmo 中心处的像素/模型比例估算 `tubeRadiusModel`，从而使圆管在不同距离下的屏幕厚度更稳定。

## 修改前

Renderer 里 gizmo 环使用 annulus（三角形环带）生成，厚度用 `ringHalfWidth`（MODEL space）控制：

```swift
// File: GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift
// Function: makeSkeletonRotationGizmoRingTriangleVertices(...)  (before)
// Purpose: 生成平面环带 annulus（outer/inner 两个半径组成的三角形带）
let ringHalfWidth: Float = {
    let minW: Float = 0.010
    let w = radius * 0.12
    return min(0.06, max(minW, w.isFinite ? w : minW))
}()

func addRing(color: SIMD3<Float>, u: SIMD3<Float>, v: SIMD3<Float>) {
    let rOuter = radius + ringHalfWidth
    let rInner = max(0, radius - ringHalfWidth)
    // ... 每段 2 triangles ...
}
addRing(color: colX, u: y, v: z)
addRing(color: colY, u: x, v: z)
addRing(color: colZ, u: x, v: y)
```

MotionEditor 的 CPU 环命中（hit-test）band 也按“半径比例”定义（与 annulus 的视觉粗细未必一致）：

```swift
// File: GameEngine_Ver_1/MotionEditorApp/Runtime/SkeletonEditing/MotionEditorSkeletonGizmoController.swift
// Function: gizmoHitTestAxis(...)  (before)
let band: Float = max(0.01, frame.radius * 0.18)
```

## 修改后

### A) Renderer：环几何改为 torus tube（圆管环）

`makeSkeletonRotationGizmoRingTriangleVertices` 改为生成 torus tube：

- `ringSegments=64`（环方向分段）
- `tubeSides=12`（管截面分段）
- 通过投影估算得到 `tubeRadiusModel`（近似屏幕恒定粗细，默认 `desiredTubeRadiusPx=4px`）

```swift
// File: GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift
// Function: makeSkeletonRotationGizmoRingTriangleVertices(...)  (after)
// Purpose:
// - 生成 3D torus tube（圆管环），避免侧对视角下 annulus 过度变细
// - tubeRadiusModel 由 desiredTubeRadiusPx / pixelsPerModel 估算得到，并做 clamp
let tubeRadiusModel: Float = {
    // project(center) 与 project(center + rightModel*1) -> pxPerModel
    let raw = desiredTubeRadiusPx / pxPerModel
    return clamp(raw, min: 0.006, max: 0.05)
}()

func addTorus(color: SIMD3<Float>, u: SIMD3<Float>, v: SIMD3<Float>) {
    // pos(t,s) = center + rDir(t)*radius + (rDir(t)*cos(s) + normal*sin(s)) * tubeRadiusModel
    // ... 每个 quad 2 triangles ...
}
addTorus(color: colX, u: y, v: z)
addTorus(color: colY, u: x, v: z)
addTorus(color: colZ, u: x, v: y)
```

同时为了估算 `tubeRadiusModel`，两处 gizmo 调用点补充传入 `viewModel/proj/viewportRectPxTopLeft`：

```swift
// File: GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift
// Purpose: 传入 view/proj/viewport 信息用于像素尺度估算
let gizmoVerts = Self.makeSkeletonRotationGizmoRingTriangleVertices(
    skeleton: skel,
    jointMatricesModel: skinMats,
    jointIndex: gizmoJoint,
    hotAxis: item.debugGizmoHotAxis,
    activeAxis: item.debugGizmoActiveAxis,
    basisOverrideModel: basisOverrideModel,
    viewModel: viewModel,
    proj: proj,
    viewportRectPxTopLeft: r
)
```

### B) MotionEditor：CPU hit-test band 与 tube 粗细对齐

在 `MotionEditorSkeletonGizmoController` 中新增 `estimateGizmoTubeRadiusModel(...)`，并用它替换旧的 `frame.radius * 0.18` band：

```swift
// File: GameEngine_Ver_1/MotionEditorApp/Runtime/SkeletonEditing/MotionEditorSkeletonGizmoController.swift
// Function: gizmoHitTestAxis(...)  (after)
// Purpose: 命中 band 由 tubeRadiusModel 推导，匹配 torus 的可见粗细
let tubeRadiusModel = estimateGizmoTubeRadiusModel(
    centerModel: frame.center,
    viewportRectPxTopLeft: vp,
    lens: lens,
    viewMatrix: viewMatrix,
    modelMatrix: modelMatrix,
    desiredTubeRadiusPx: 4.0
)
let band: Float = max(0.01, tubeRadiusModel * 1.6)
```

## 行为变化（验收点）

- 三轴环在常见视角下不再出现明显“一个轴很粗、另外两轴很细”的观感差异（圆管在侧对时仍保持可见厚度）。\n
- hover/drag 的命中范围与圆管的可见粗细更一致。\n

