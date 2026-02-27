---
name: gizmo_panel_slider_hover_highlight
overview: 按你选的方案1：让 `ImmediateUI.sliderFloat` 把 hovered 状态通过返回值暴露出来，Scene 每帧根据 hovered/active 更新 `writeGizmoAxisHighlight(hot:active:)`，实现“悬停哪条滑条就高亮哪条轴/环”。
todos:
  - id: ui-slider-result-hovered
    content: 在 `ImmediateUI.SliderResult` 增加 `hovered` 字段，并由 `sliderFloat` 返回该状态。
    status: pending
  - id: scene-panel-hover-highlight
    content: 在 `Nier2BSkeletonViewerScene.buildOverlayUI` 根据三条 slider 的 hovered/active 每帧调用 `writeGizmoAxisHighlight`，实现 hover 即高亮，且不与 ring hover 冲突。
    status: pending
isProject: false
---

## 目标

- 在 gizmo 浮动面板上：**hover 在 X/Y/Z 任一滑条时，对应 gizmo 轴（环）立即高亮**；不需要拖动才高亮。
- 不引入新的 ring hover/active 冲突与闪烁。

## 现状定位（关键代码点）

- `ImmediateUI.SliderResult` 目前只有 `changed/started/ended/active`，没有 `hovered`，但 `sliderFloat(...)` 内部已经计算了 `hovered`（`hasPointerPos && r.contains(pointerPosPx)`）。
  - 文件：[GameEngine_Ver_1/Rendering/ImmediateUI.swift](GameEngine_Ver_1/Rendering/ImmediateUI.swift)
- `Nier2BSkeletonViewerScene.buildOverlayUI(...)` 目前只在 slider `started` 时通过 `startPanelDrag(axis:)` 写高亮（`writeGizmoAxisHighlight(hot:nil, active: axis)`），所以只有拖动才亮。
  - 文件：[GameEngine_Ver_1/Runtime/Scenes/Nier2BSkeletonViewerScene.swift](GameEngine_Ver_1/Runtime/Scenes/Nier2BSkeletonViewerScene.swift)

## 实施方案（方案1）

### 1) 扩展 `ImmediateUI.SliderResult` 返回 hovered

- 修改文件：[GameEngine_Ver_1/Rendering/ImmediateUI.swift](GameEngine_Ver_1/Rendering/ImmediateUI.swift)
- 改动点：
  - 在 `struct SliderResult` 增加 `var hovered: Bool`
  - 在 `sliderFloat(...)` 返回时填入 `hovered: hovered`
- 预期影响面：仅 slider 的返回值结构体变化；调用方（目前只有 `Nier2BSkeletonViewerScene`）需要同步适配。

### 2) Scene：根据 slider hovered/active 每帧更新 gizmo 高亮

- 修改文件：[GameEngine_Ver_1/Runtime/Scenes/Nier2BSkeletonViewerScene.swift](GameEngine_Ver_1/Runtime/Scenes/Nier2BSkeletonViewerScene.swift)
- 改动点：在 `buildOverlayUI(...)` 构建三条 slider 后，新增一段“面板 hover 高亮”决策逻辑。
  - **优先级**：`active`（正在拖动 slider） > `hovered`（悬停 slider） > 不处理（交由 ring hover 逻辑）。
  - **写入方式**：
    - 若 `panelActiveAxis != nil`：`writeGizmoAxisHighlight(hot: nil, active: panelActiveAxis)`
    - 否则若 `panelHotAxis != nil`：`writeGizmoAxisHighlight(hot: panelHotAxis, active: nil)`
    - 否则：
      - 仅当指针在 `gizmoPanelRectPxTopLeft` 内（或 slider 曾 active）时清空：`writeGizmoAxisHighlight(hot: nil, active: nil)`
      - 若指针不在面板内：**不写**（避免抢占 ring hover 状态，避免一帧闪烁）。
- 与现有 ring hover/press 冲突控制：
  - macOS ring hover 已有 `pointerInPanel` gating（指针在面板上时不做环命中/hover），所以面板高亮不会被 update 覆盖。

### 3) 自检点（实现后）

- macOS：鼠标悬停在面板 X/Y/Z 任一 slider 上，对应轴环高亮；移出 slider 立即取消高亮；ring hover 不闪烁。
- iOS：
  - 若使用触控板/指针（能产生 hover）：同上。
  - 纯触摸设备没有 hover 时：按住 slider（active）时仍会高亮（等价于“触摸悬停”）。

## 可选后续

- 若你要求记录：新增一篇 `commit_records/<timestamp>_gizmo_panel_slider_hover_highlight.md`，按你既定格式记录本次改动（不修改任何既有 `.md`）。

