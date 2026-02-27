---
name: gizmo_floating_slider_panel
overview: 在显示骨骼旋转 gizmo 时，在其屏幕旁边渲染一个跟随的浮动面板，提供 X/Y/Z 三个可拖动滑动条来驱动现有 gizmo 的旋转逻辑（匹配 delta/absolute 模式），同时避免与骨骼 picking、相机 orbit 输入冲突。
todos:
  - id: ui-slider-widget
    content: 在 `ImmediateUI.swift` 增加 `sliderFloat` 控件（含 started/ended/active/changed 结果、绘制 track/thumb、拖拽更新 value）。
    status: pending
  - id: scene-floating-panel
    content: 在 `Nier2BSkeletonViewerScene.buildOverlayUI` 用 `ctx.ui.beginMenuPanel` 画跟随 gizmo 的浮动面板，并渲染 X/Y/Z 三个 slider。
    status: pending
  - id: scene-rotation-apply
    content: 为 slider 增加 `GizmoPanelDragState`，按 `GizmoDragMode` 复用 `applyGizmoRotationDelta/Absolute`，并复用 axisLocal 锁定逻辑。
    status: pending
  - id: conflict-pick-camera
    content: 扩展 `isGizmoDragging` 与 release pending，阻止本帧 pick；并在 slider 激活时跨平台抑制相机 orbit 输入。
    status: pending
  - id: overlay-structure
    content: 重构 `buildOverlayUI` 的早退逻辑：即使不画 indices，也能显示 gizmo panel；同时保持现有索引/高亮 overlay 不回归。
    status: pending
isProject: false
---

## 目标与约束

- **目标**：当 gizmo 可见（已选中骨骼 + gizmo 开关开启）时，在 gizmo 附近显示一个浮动面板；面板包含 3 个滑动条（X/Y/Z），拖动滑动条等价于“拖拽对应轴的 gizmo 环”。
- **语义**：滑动条行为 **跟随现有 `GizmoDragMode`（delta/absolute）**，并复用现有 snap 逻辑（macOS 可用 Shift；iOS 无 Shift 则自然不触发）。
- **平台范围**：**iOS + macOS 都显示**。
- **重要冲突处理**：滑动条交互期间
  - 阻止 SceneStack 把“抬手/鼠标松开”当成骨骼 pick（复用/扩展 `isGizmoDragging` 语义）。
  - 抑制相机 orbit 的 pointerDelta/scroll 等输入（目前只在 macOS gizmo 环拖拽时抑制）。

## 关键现状（用于落地）

- `ImmediateUI` 已支持在任意像素矩形绘制并交互的面板：`beginMenuPanel(title:rectPx:)` / `endPanel()`，以及按钮/勾选框（无 slider）。
- UI 合成链路会 **同时合并** `ImmediateUI.endFrame()` 与 scene 返回的 `RenderUIDrawList`（见 `SceneStackGameInstance`），所以 `Nier2BSkeletonViewerScene.buildOverlayUI` 可以：
  - 用 `ctx.ui` 画交互面板（滑条），同时
  - 继续返回现有 `RenderUIBuilder` 的索引/高亮 drawlist。

## 实现设计（方案A：补齐 slider 控件 + 场景内小状态机）

### 1) 在 `ImmediateUI` 增加一个 `sliderFloat`

- **改动文件**：[GameEngine_Ver_1/Rendering/ImmediateUI.swift](GameEngine_Ver_1/Rendering/ImmediateUI.swift)
- **新增 API（建议形状）**：
  - `func sliderFloat(_ label: String, value: inout Float, min: Float, max: Float, step: Float? = nil, widthPx: CGFloat? = nil) -> SliderResult`
  - `SliderResult` 至少包含：`changed / started / ended / active`（便于 scene 锁定 startExtraRot 与 axisLocal）。
- **交互规则**：
  - hovered + press edge -> active（类似 `button`/`checkbox` 的 `hotId/activeId` 机制）。
  - active + mouseDown -> 按 pointer.x 映射到 0..1，更新 value（clamp）。
  - release edge -> ended。
- **绘制**：同现有 widget 体系，用 `fillRect`/`strokeRect`/`drawText` 画：一行 label + value 文本，下面一条 track 和 thumb（或同一行右侧 track）。

### 2) 在 `Nier2BSkeletonViewerScene` 里渲染并驱动“浮动面板 + 三滑条”

- **改动文件**：[GameEngine_Ver_1/Runtime/Scenes/Nier2BSkeletonViewerScene.swift](GameEngine_Ver_1/Runtime/Scenes/Nier2BSkeletonViewerScene.swift)
- **新增场景状态**（示例）：
  - `private struct GizmoPanelDragState { jointIndex:Int; axis:GizmoAxis; axisLocal:SIMD3<Float>; startExtraRot:simd_quatf; appliedAngleRad:Float }`
  - `private var gizmoPanelDragState: GizmoPanelDragState?`
  - `private var gizmoPanelReleasePending: Bool`（用于“本帧释放仍阻止 pick”，在 `update` 中清理）
  - `private var gizmoPanelValueDegX/Y/Z: Float`（显示用；默认 0；仅激活轴更新）
- **显示条件**：
  - `debugShowSkeletonRotationGizmo == true`
  - `selectedChild != nil`
  - 可解析到 `gizmoJoint = resolveGizmoJointIndex(selectedChild:)`
  - `gizmoFrameForJoint(gizmoJoint)` 成功，并能 `projectToScreenPx(frame.center)`
- **面板定位**：
  - 以 gizmo center 的屏幕点为锚，向右偏移若干像素（按 `display.scale` 缩放），计算 `panelRect`。
  - 对 `panelRect` 做 viewport/safe area clamp，避免出屏。
- **轴与局部轴锁定（复用现有 gizmo 拖拽根因修复）**：
  - 当某个 slider `started`：
    - 锁定 `lockedFrame = GizmoFrame(center:x:y:z:radius)`（来自 `gizmoFrameForJoint`）。
    - 取 `axisModel` 为 `lockedFrame.(x|y|z)`。
    - 复用现有逻辑把 `axisModel` 投到 joint local：`axisLocal = dot(axisModel, jointBasisModelForJoint(...))` 并 normalize（见现有 gizmo 环拖拽启动路径）。
    - 记录 `startExtraRot`，并清零 `appliedAngleRad`。
- **应用旋转（匹配 DragMode）**：
  - slider 的 `valueDeg` 转 `targetAngleRad`。
  - `delta` 模式：`deltaApply = target - applied`，调用 `applyGizmoRotationDelta(...)`，更新 `applied`。
  - `absolute` 模式：调用 `applyGizmoRotationAbsolute(... startExtraRot ...)`，并把 `applied = target`。
  - 复用 snap（只在检测到 Shift 时启用；iOS 无 Shift 自然不触发）。
- **与相机/拾取冲突**：
  - 扩展 `isGizmoDragging`：当 `gizmoDragState != nil || gizmoPanelDragState != nil || gizmoPanelReleasePending` 返回 true。
  - 在 `buildOverlayUI` 检测 slider `ended` 时：
    - **不要立刻清空** `gizmoPanelDragState`，只设置 `gizmoPanelReleasePending = true`，确保 `SceneStackGameInstance` 本帧 pick 分支仍被阻止。
  - 在 `update(...)` 的开头（消费 input 前或后均可，但要在相机系统前）：
    - 若 `gizmoPanelReleasePending == true`：清空 `gizmoPanelDragState`，把 3 个 `gizmoPanelValueDeg`* 归零，清除 `gizmoPanelReleasePending`。
  - 抑制相机 orbit：把现有
    - `#if os(macOS) if gizmoDragState != nil { ... } #endif`
    - 改为当 `gizmoDragState != nil || gizmoPanelDragState != nil` 时在 **所有平台** 清掉 `camInput.pointerDeltaPx/scrollDelta/...`。

### 3) 保持现有 overlay（索引/线段高亮）不回归

- `Nier2BSkeletonViewerScene.buildOverlayUI` 当前有早退条件：`guard debugShowJointIndices || wantsSegmentHighlight else { return nil }`。
- 为了让“浮动面板”在不显示 indices 的情况下也能出现，需要把函数结构改成：
  - 先尝试构建 gizmo panel（`ctx.ui.beginMenuPanel` + 3 sliders），不依赖 indices。
  - 再按需构建并 `return` 现有 `RenderUIBuilder` 的 drawlist（若为空返回 nil）。

## 需要重点验证的行为（实现后）

- iOS：拖动 slider 时不会触发骨骼 pick；松手那一帧也不会误 pick。
- macOS：slider 与环拖拽互不干扰；Shift snapping 对 slider 同样生效。
- 相机：slider 激活期间 orbit 不会被 pointerDelta 带动。
- gizmo jitter：slider 采用“启动时锁定 axisLocal + frame”策略，不引入新的反馈抖动。

