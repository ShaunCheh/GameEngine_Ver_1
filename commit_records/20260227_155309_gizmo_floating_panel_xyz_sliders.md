20260227_155309_gizmo_floating_panel_xyz_sliders

## 需求

当显示骨骼旋转 gizmo 时，在 gizmo 旁边显示一个**位置跟随 gizmo**的浮动面板（非固定屏幕位置），面板内有 **X/Y/Z 三个滑动条**，用于驱动对应轴的旋转拖拽。

关键确认：

- 滑动条语义 **跟随现有 `GizmoDragMode`（delta/absolute）**
- 平台范围：**iOS + macOS 都显示**
- 需要避免交互冲突：拖动滑条期间不应触发骨骼 picking，也不应驱动相机 orbit

## 修改前 / 修改后（如实说明）

- **修改前**
  - `ImmediateUI` 只有 `button/checkbox/scroll`，没有 slider 控件
  - `Nier2BSkeletonViewerScene` 没有“gizmo 旁浮动面板”，只能通过直接拖拽 gizmo 环来旋转
  - iOS 上精确点击/拖拽 gizmo 环不友好，缺少可替代的连续调节入口

- **修改后**
  - `ImmediateUI` 新增 `sliderFloat(...)`，可复用的横向滑动条控件（支持 started/changed/ended/active）
  - `Nier2BSkeletonViewerScene.buildOverlayUI(...)` 使用 `ImmediateUI.beginMenuPanel(...)` 在 gizmo 屏幕投影点旁渲染一个浮动面板，包含 X/Y/Z 三个滑条
  - 滑条驱动旋转复用现有 `applyGizmoRotationDelta/Absolute`，并在拖拽开始时锁定 `axisLocal/startExtraRot`，避免抖动根因回归
  - 交互冲突处理：
    - slider 拖拽中抑制相机 orbit 输入
    - slider 松手那一帧也阻止 SceneStack 把 release 当作骨骼 pick
    - macOS 下鼠标在面板上时不触发 gizmo 环的 hover/press 命中

## 关键改动（代码）

### 1) `ImmediateUI` 新增 `sliderFloat`，并修复触摸 ended 帧释放判定

```swift
// GameEngine_Ver_1/Rendering/ImmediateUI.swift
// beginFrame(...): iOS 触摸 `.ended` 帧也保留 pointerPos，用于控件正确判断 release inside
func beginFrame(
    windowSizePx: CGSize,
    input: InputSystem.InputSnapshot,
    fontAtlas: CoreTextFontAtlas
) {
    // Treat touch as mouse if available (iOS).
    //
    // Important:
    // - Even when the touch phase is `.ended`, we still want a valid pointer position in this frame
    //   so widgets can correctly detect "release inside" behavior.
    var down = input.pressedMouseButtons.contains(.left)
    if !down, let firstTouch = input.touches.first {
        down = (firstTouch.phase == .began || firstTouch.phase == .moved)
        pointerPosPx = firstTouch.positionPx
        hasPointerPos = true
    }
    // ...
}
```

```swift
// GameEngine_Ver_1/Rendering/ImmediateUI.swift
// sliderFloat(...): 新增横向浮点滑条；返回 started/changed/ended/active 便于 Scene 侧做锁定状态机
struct SliderResult: Equatable {
    var changed: Bool
    var started: Bool
    var ended: Bool
    var active: Bool
}

@discardableResult
func sliderFloat(
    _ label: String,
    value: inout Float,
    min minValue: Float,
    max maxValue: Float,
    step: Float? = nil,
    widthPx: CGFloat? = nil
) -> SliderResult {
    // 交互：hover + pressEdge -> activeId；active + mouseDown -> pointer.x 映射到值；releaseEdge -> ended
    // 绘制：label(left) + value(right) + track/thumb
}
```

### 2) Scene：新增浮动面板状态机，并将滑条映射到现有旋转应用

```swift
// GameEngine_Ver_1/Runtime/Scenes/Nier2BSkeletonViewerScene.swift
// GizmoPanelDragState: slider 拖拽的锁定状态（axisLocal/startExtraRot/appliedAngle）
private struct GizmoPanelDragState {
    var jointIndex: Int
    var axis: GizmoAxis
    var axisLocal: SIMD3<Float>
    var startExtraRot: simd_quatf
    var appliedAngleRad: Float
}

private var gizmoPanelDragState: GizmoPanelDragState? = nil
private var gizmoPanelReleasePending: Bool = false // 松手那一帧阻止 picking
private var gizmoPanelRectPxTopLeft: CGRect = .zero // 供 macOS 侧 ring hit-test 过滤
private var gizmoPanelValueDegX: Float = 0
private var gizmoPanelValueDegY: Float = 0
private var gizmoPanelValueDegZ: Float = 0
```

```swift
// GameEngine_Ver_1/Runtime/Scenes/Nier2BSkeletonViewerScene.swift
// update(...): 清理 releasePending，并跨平台同步 gizmoJoint/facingMode 到 renderable（供渲染/交互一致）
func update(input: InputSystem.InputSnapshot, viewportRectPxTopLeft: CGRect) {
    if gizmoPanelReleasePending {
        gizmoPanelReleasePending = false
        gizmoPanelDragState = nil
        gizmoPanelValueDegX = 0
        gizmoPanelValueDegY = 0
        gizmoPanelValueDegZ = 0
        writeGizmoAxisHighlight(hot: gizmoHotAxis, active: nil)
    }

    let selectedChild = world.renderables[ownerEntity]?.debugSelectedSkeletonBone
    let gizmoJoint: Int? = {
        guard let selectedChild else { return nil }
        _ = ensureSkeletonDebugLoadedIfNeeded()
        return resolveGizmoJointIndex(selectedChild: selectedChild)
    }()
    writeGizmoJointIndexToWorld(gizmoJoint)
    writeGizmoFacingModeToWorld(gizmoFacingMode)
    // ...
}
```

```swift
// GameEngine_Ver_1/Runtime/Scenes/Nier2BSkeletonViewerScene.swift
// buildOverlayUI(...): 在 gizmo 屏幕投影点旁渲染浮动面板（X/Y/Z sliders），并按 DragMode 应用旋转
func buildOverlayUI(ctx: SceneOverlayUIContext) -> RenderUIDrawList? {
    // 1) 计算 gizmoJoint / gizmoFrameForJoint
    // 2) 将 frame.center 投影到屏幕得到 centerPx
    // 3) 计算并 clamp panelRect，写入 gizmoPanelRectPxTopLeft
    // 4) ui.beginMenuPanel(...) + 三个 ui.sliderFloat(...)
    //    - started：锁定 axisLocal/startExtraRot（把屏幕/骨骼轴投影到 joint local）
    //    - changed：按 gizmoDragMode 调用 applyGizmoRotationDelta/Absolute（可选 Shift snap）
    //    - ended：设置 gizmoPanelReleasePending = true（阻止本帧 pick）
    // 5) 保持原有 overlay（骨骼高亮/索引）逻辑不回归
}
```

### 3) 冲突处理：扩展 `isGizmoDragging` + 抑制相机 orbit

```swift
// GameEngine_Ver_1/Runtime/Scenes/Nier2BSkeletonViewerScene.swift
// isGizmoDragging: slider 拖拽/松手 pending 期间也视为“在操作 gizmo”，用于 SceneStack 阻止 picking
var isGizmoDragging: Bool {
    gizmoDragState != nil || gizmoPanelDragState != nil || gizmoPanelReleasePending
}
```

```swift
// GameEngine_Ver_1/Runtime/Scenes/Nier2BSkeletonViewerScene.swift
// update(...): 当 ring 或 slider 正在拖拽时，抑制 orbit 输入（跨平台）
var camInput = input
if gizmoDragState != nil || gizmoPanelDragState != nil {
    camInput.pointerDeltaPx = .zero
    camInput.scrollDelta = .zero
    camInput.magnificationDelta = 0
    camInput.rotationDeltaRad = 0
    camInput.touches = []
}
CameraControllerSystem.step(world: &world, input: camInput, viewportRectPxTopLeft: viewportRectPxTopLeft, orbitConfig: orbitConfig)
```

