20260302_190309_motioneditor_gizmo_ring_drag_rotate

## 目的

在 MotionEditor 中实现 **gizmo 旋转环拖拽**（iOS + macOS）：

- 悬停环：高亮对应轴（hot）
- 按下并拖拽环：锁定对应轴（active），沿该轴对目标 joint 进行旋转变换
- 支持与 `Nier2BSkeletonViewerScene` 对齐的行为要点（本阶段先落地到 MotionEditor 内的默认配置）：\n
  - delta/absolute（代码结构已具备）\n
  - snap step（Shift 吸附，macOS）\n
  - parent/child target joint（resolve gizmo joint index）\n
  - screen/local facing（gizmo basis）

整体按“方案3（工具层抽象）”落实：\n
Renderer 仅负责绘制（`RenderItem.debug*` 字段），交互/数学/姿态编辑全部在 MotionEditor 工具层与 runtime 内完成。

## 修改前

MotionEditor 只有：

- CPU picking 选中骨骼（child joint index）
- 原生面板 slider 驱动旋转（`tools.drainEvents()` -> `applyRotationDelta`）

但没有“环 hover/drag 交互”，因此无法直接拖动 gizmo 环来旋转骨骼。

## 修改后

### A) 工具层：补齐 gizmo 环交互所需的 CPU 数学与姿态编辑接口

在 `MotionEditorSkeletonGizmoController` 中新增/补齐：

- gizmo frame（center + basis + radius）计算\n
- invMVP unproject ray（MODEL space）\n
- 环命中（hit-test X/Y/Z）\n
- 环角度计算（stable angle：closest point + plane projection + atan2）\n
- absolute 旋转应用（与 delta 并存）\n

```swift
// File: GameEngine_Ver_1/MotionEditorApp/Runtime/SkeletonEditing/MotionEditorSkeletonGizmoController.swift
// Class: MotionEditorSkeletonGizmoController
// Purpose: gizmo 环交互的 CPU 数学 + jointMatricesModel 姿态编辑
final class MotionEditorSkeletonGizmoController {
    enum GizmoAxis { case x, y, z }
    enum GizmoDragMode { case delta, absolute }
    struct GizmoFrame { var center: SIMD3<Float>; var x: SIMD3<Float>; var y: SIMD3<Float>; var z: SIMD3<Float>; var radius: Float }

    // Func: gizmoFrameForJoint(...)
    // Purpose: 根据 facingMode（screen/local）计算 gizmo basis，并给出半径
    func gizmoFrameForJoint(_ jointIndex: Int, viewMatrix: simd_float4x4, modelMatrix: simd_float4x4) -> GizmoFrame?

    // Func: gizmoHitTestAxis(...)
    // Purpose: 指针命中哪个环（X/Y/Z）
    func gizmoHitTestAxis(positionPxTopLeft: CGPoint, viewportRectPxTopLeft: CGRect, lens: PerspectiveLens,
                          viewMatrix: simd_float4x4, modelMatrix: simd_float4x4, jointIndex: Int) -> GizmoAxis?

    // Func: gizmoAngleAtPointerPx(...)
    // Purpose: 计算指针在指定环上的角度（用于 delta/absolute）
    func gizmoAngleAtPointerPx(positionPxTopLeft: CGPoint, viewportRectPxTopLeft: CGRect, lens: PerspectiveLens,
                               viewMatrix: simd_float4x4, modelMatrix: simd_float4x4,
                               jointIndex: Int, axis: GizmoAxis) -> Float?

    // Func: applyRotationAbsolute(...)
    // Purpose: absolute 模式下应用旋转（与 delta 模式并存）
    func applyRotationAbsolute(jointIndex: Int, axisLocal: SIMD3<Float>, angleRad: Float, startExtraRot: simd_quatf)
}
```

### B) Runtime：新增 ring drag 状态机并驱动 RenderItem debug 字段

`MotionEditorPhase1Runtime.tick(ctx:)` 内新增：

- `ringHotAxis`：hover 高亮\n
- `ringDragState`：拖拽锁定（保存 joint/axis/locked frame/startAngle/prevAngle/accum/snap）\n
- 拖拽时抑制 orbit 相机输入\n
- 输出到渲染字段：\n
  - `debugGizmoHotAxis`（hover）\n
  - `debugGizmoActiveAxis`（dragging）\n
  - `jointMatricesModel`（由 controller 重建 palette）\n

```swift
// File: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Class: MotionEditorPhase1Runtime
// Function: tick(ctx:)
// Purpose: 环 hover/drag 交互 -> 旋转骨骼 -> 写回 RenderItem debug 字段
final class MotionEditorPhase1Runtime: MotionEditorRuntime {
    // State:
    // - ringHotAxis / ringDragState
    // - press edge via prevPressedMouseButtons
    // - suppress orbit while dragging ring
}
```

## 行为变化（验收点）

- 选中骨骼后：移动指针/手指到 gizmo 环附近，会高亮对应轴。\n
- 按下并拖动环：沿该轴旋转骨骼，mesh/skeleton/gizmo 同步变形。\n
- 拖动环时相机 orbit 不会抢输入（被抑制）。\n

