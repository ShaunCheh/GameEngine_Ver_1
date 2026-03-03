20260303_141025_fix_gizmo_drag_sensitivity_feedback_loop

## 问题现象

在 Motion Editor 拖拽 gizmo 环时：

- 绿色轴（`axis=y`）的响应明显比红/蓝轴“灵敏很多”
- 甚至出现“鼠标几乎不动，关节还在持续旋转”的异常

对应日志片段（`dPx=(0,0)` 但 `dDeg` 持续产生）：

```text
[GizmoDbg][drag] axis=y ... dPx=(0.00,0.00) |d|=0.00 angleDeg=... dDeg=34.669 ...
... (持续多帧) ...
```

## 根因：拖拽过程中产生了“正反馈回路”（frame 每帧重算导致 angle 映射漂移）

### 触发完整流程（修改前）

文件：`GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift`  
函数：`tick(ctx:)`

1) **dragStart**：计算 `frame = gizmoFrameForJoint(...)`，同时计算 `startAngle = gizmoAngleAtPointerPx(...)`，并把 `frame` 存入 `RingDragState.frame`

2) **dragging 每帧**：

- 调用 `gizmoController.gizmoAngleAtPointerPx(...)` 计算当前 `angle`
- 计算 `delta = wrapDelta(angle - prevAngle)`
- 将 `delta` 通过 `applyRotationDelta`/`applyRotationAbsolute` 应用到当前关节

关键问题在于：`gizmoAngleAtPointerPx(...)` 内部会 **每帧重新计算 gizmo frame**（来自 `gizmoFrameForJoint(...)`），而 `gizmoFrameForJoint(...)` 依赖当前关节姿态（palette / basis），这在拖拽应用旋转后会变化。

文件：`GameEngine_Ver_1/MotionEditorApp/Runtime/SkeletonEditing/MotionEditorSkeletonGizmoController.swift`  
函数：`gizmoAngleAtPointerPx(...)`

```swift
// 修改前：每帧使用当前 joint pose 重新构造 frame
guard let frame = gizmoFrameForJoint(jointIndex, viewMatrix: viewMatrix, modelMatrix: modelMatrix) else { return nil }
return gizmoAngleAtPointer(ray: ray, frame: frame, axis: axis)
```

于是形成回路：

```text
dragging:
  pointer 不动
  -> 每帧重算 frame（frame 随 joint pose 变化）
  -> 同一屏幕点映射出的 angle 发生变化
  -> delta != 0
  -> applyRotationDelta 更新 joint pose
  -> 下一帧 frame 又变 ...
```

这个回路的强弱会因轴/视角不同而不同，因此表现为某些轴（你这里的 `y`）异常敏感。

## 修复策略：拖拽期间锁存（latch）frame，用“dragStart 时的 frame”计算 angle

### 修改后流程

- **dragStart**：仍然计算 `frame`，并把它存入 `RingDragState.frame`
- **dragging**：不再每帧重算 frame；改为使用 `RingDragState.frame`（latched frame）计算 angle

### 代码修改点

#### 1) Controller 新增 API：基于显式 frame 计算 angle

文件：`GameEngine_Ver_1/MotionEditorApp/Runtime/SkeletonEditing/MotionEditorSkeletonGizmoController.swift`  
函数：`gizmoAngleAtPointerPxUsingLatchedFrame(...)`

```diff
+/// Pointer->angle using an explicit (latched) gizmo frame.
+/// Used to avoid feedback loops during dragging.
+func gizmoAngleAtPointerPxUsingLatchedFrame(..., frame: GizmoFrame, axis: GizmoAxis) -> Float? {
+    guard let ray = gizmoRayModel(...) else { return nil }
+    return gizmoAngleAtPointer(ray: ray, frame: frame, axis: axis)
+}
```

#### 2) Runtime 拖拽开始与拖拽中改为使用 latched frame

文件：`GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift`  
函数：`tick(ctx:)`（ring drag 状态机）

```diff
// dragging：用 st.frame（dragStart 锁存）计算 angle，避免 frame 漂移
-if let angle = gizmoController.gizmoAngleAtPointerPx(..., jointIndex: st.jointIndex, axis: st.axis) {
+if let angle = gizmoController.gizmoAngleAtPointerPxUsingLatchedFrame(..., frame: st.frame, axis: st.axis) {
    ...
}

// dragStart：用同一套 latched-frame API，确保 startAngle 与后续一致
-if let startAngle = gizmoController.gizmoAngleAtPointerPx(..., jointIndex: gizmoJoint, axis: axis) {
+if let startAngle = gizmoController.gizmoAngleAtPointerPxUsingLatchedFrame(..., frame: frame, axis: axis) {
    ringDragState = RingDragState(... frame: frame, startAngleRad: startAngle, ...)
}
```

#### 3) 诊断日志改进：degPerPx 在 |d| 很小时输出 NA（避免误导）

文件：`GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift`  
函数：`tick(ctx:)`

```swift
// 修改后：当 |d| < 0.25 px 时 degPerPx=NA，避免 0 除导致的巨大数值干扰判断
let degPerPxStr: String = {
    if pxDist < 0.25 { return \"NA\" }
    let v = deltaDeg / max(1e-4, pxDist)
    return String(format: \"%.4f\", v)
}()
```

## 预期结果（验证点）

- 当鼠标不动（`dPx≈0`）时，`angleDeg`/`dDeg` 不应再持续漂移，关节不会再“自动旋转”。\n
- 各轴的 `degPerPx` 将主要由几何映射决定，不会再因为“frame 每帧变化”的反馈被放大。\n

