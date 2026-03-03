20260303_125813_motioneditor_local_gizmo_backhalf_dashed_and_pick_priority

## 目标

在 **Local** gizmo 朝向模式下，降低“gizmo 朝向随 camera 变化”的错觉：\n
- 不再完全隐藏背半环，而是将背半环以 **变暗 + 虚线** 的方式显示（仅 Local 模式）。\n
- CPU hit-test 与显示一致：**背半环可命中，但前半环优先**；并且背半环的“虚线空段”不可点中。\n
\n同时保持既有规则：\n
- 拖拽中（active axis）：只显示 active 轴的完整环，其他轴隐藏。\n
- face-on：显示完整环（避免半环分割在 face-on 时的不稳定/闪烁回归）。\n
- Screen 模式：保持原行为（仍只显示前半环）。\n

## 涉及文件

- `GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift`\n
- `GameEngine_Ver_1/MotionEditorApp/Runtime/SkeletonEditing/MotionEditorSkeletonGizmoController.swift`\n

## 修改前

### 1) 渲染：非拖拽时只绘制“前半环”（背半环直接丢弃）

文件：`GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift`\n
函数：`makeSkeletonRotationGizmoRingTriangleVertices(...)` / `addTorus(...)`\n

```swift
// 功能：Blender 风格“半环可见”——基于 view-space z 将环切成前半环，背半环不生成任何顶点。
// 结果：即使 gizmoFacingMode == .local，前/背分界也会随 camera 变化，视觉上容易误解为“gizmo 在转”。\n
if effectiveHalfRingOnly {
    guard let clipped = clipSegmentToFrontHalf(p0: base0, p1: base1) else { continue }
    // ... 仅对 clipped 段生成 triangles ...
    continue
}\n
// 否则 full ring：直接对 base0/base1 段生成 triangles（不区分前/背）
```\n

### 2) 命中：同样只对“前半环”做 hit-test

文件：`GameEngine_Ver_1/MotionEditorApp/Runtime/SkeletonEditing/MotionEditorSkeletonGizmoController.swift`\n
函数：`gizmoHitTestAxis(...)` -> 内部 `scoreForRing(...)`\n

```swift
// 功能：当非 face-on 时，只对 clip 后的前半环段计算 ray-to-segment 距离。
if !faceOn {
    guard let clipped = clipSegmentToFrontHalf(p0: p0, p1: p1) else { continue }
    let c = closestRaySegment(ro: ro, rd: rd, a: clipped.0, b: clipped.1)
    best = min(best, c.dist2)
    continue
}
```\n

## 修改后

### 1) 渲染：Local 模式（idle/hover）显示“前实后虚”（背半环变暗 + 虚线）

文件：`GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift`\n
函数：`makeSkeletonRotationGizmoRingTriangleVertices(...)`\n

关键改动：\n
- 给 `makeSkeletonRotationGizmoRingTriangleVertices` 增加参数：\n
  - `gizmoFacingMode: RenderGizmoFacingMode`\n
- Local 模式 idle/hover：对 full ring 路径按 view-space z 进行前/背分类：\n
  - 前半环：正常颜色\n
  - 背半环：颜色乘 `backDimFactor = 0.35`，并按 `backDashStride = 2` 跳段形成虚线\n
- Screen 模式仍走原 half-ring-only。\n

```diff
// 文件：GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift
// 函数：makeSkeletonRotationGizmoRingTriangleVertices(...)
-private static func makeSkeletonRotationGizmoRingTriangleVertices(..., activeAxis: RenderGizmoAxis?, basisOverrideModel: ..., viewModel: ..., proj: ..., viewportRectPxTopLeft: ...) -> [VertexPCN]
+private static func makeSkeletonRotationGizmoRingTriangleVertices(..., activeAxis: RenderGizmoAxis?, gizmoFacingMode: RenderGizmoFacingMode, basisOverrideModel: ..., viewModel: ..., proj: ..., viewportRectPxTopLeft: ...) -> [VertexPCN]

// idle/hover：仅 Local 模式启用背半环显示（前实后虚）
if gizmoFacingMode == .local {
    addTorus(... halfRingOnly: false, backDashedWhenVisible: true)
} else {
    addTorus(... halfRingOnly: true,  backDashedWhenVisible: false) // Screen 模式保持半环
}\n
// 说明：背半环使用 RGB-only 方式实现“变暗+虚线”，不修改 shader/vertex 格式。\n
let backDimFactor: Float = 0.35
let backDashStride: Int = 2 // keep in sync with hit-test
```\n

同时更新两处调用点把 `item.debugSkeletonGizmoFacingMode` 传入：\n

```diff
// 文件：GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift
// 调用点（main pass + overlay pass）
 let gizmoVerts = Self.makeSkeletonRotationGizmoRingTriangleVertices(
     ...,
     activeAxis: item.debugGizmoActiveAxis,
+    gizmoFacingMode: item.debugSkeletonGizmoFacingMode,
     basisOverrideModel: basisOverrideModel,
     ...
 )
```\n

### 2) 命中：Local 模式允许背半环命中，但前半环优先；背半环虚线空段不可命中

文件：`GameEngine_Ver_1/MotionEditorApp/Runtime/SkeletonEditing/MotionEditorSkeletonGizmoController.swift`\n
函数：`gizmoHitTestAxis(...)`\n

关键改动：\n
- 将 `scoreForRing` 改为同时返回 `(front, back)`：`scoreForRingFrontBack(...)`\n
- Screen 模式：维持旧逻辑（仅 front）\n
- Local 模式：前/背都算，但选取时 **front 优先**；背半环按 `backDashStride=2` 跳段，使空段不可点\n

```diff
// 文件：GameEngine_Ver_1/MotionEditorApp/Runtime/SkeletonEditing/MotionEditorSkeletonGizmoController.swift
// 函数：gizmoHitTestAxis(...)
-func scoreForRing(u: SIMD3<Float>, v: SIMD3<Float>) -> Float
+func scoreForRingFrontBack(u: SIMD3<Float>, v: SIMD3<Float>) -> (front: Float, back: Float)

+let backDashStride: Int = 2 // Keep in sync with Renderer dashed-back-half style.

// 选取策略：front 优先；若 front 未命中，才使用 back 命中
+if let bestFront { return bestFront.axis }
+return bestBack?.axis
```\n

## 结果

- Local 模式下：环的“轴朝向”不依赖 camera；现在背半环也可见（虚线+变暗），你在转 camera 时看到的是“前/背提示”在变化，而不是误以为整个 gizmo 在跟随镜头旋转。\n
- 交互上：背半环可点，但不抢前半环；背半环的虚线空段不可点（与渲染一致）。\n

