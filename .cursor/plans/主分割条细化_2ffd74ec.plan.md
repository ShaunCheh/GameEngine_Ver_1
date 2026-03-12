---
name: 主分割条细化
overview: 把 macOS 主界面左右分割条改成“视觉更细，但拖拽热区不变”的方案2实现。改动聚焦在自定义 split 容器的 divider 视觉层，不触碰面板内部上下分割、ToolState 或运行时逻辑。
todos:
  - id: inspect-divider-visuals
    content: 在 `EditorSplitContainerView_macOS` 中拆分分割条的视觉层与命中热区
    status: pending
  - id: keep-hit-target
    content: 保持 `dividerThickness`、拖拽手势、cursor 和 panel 宽度计算逻辑不变
    status: pending
  - id: add-thin-divider-line
    content: 用居中细线替代整块 10pt 着色，并按需要弱化或收细 grip
    status: pending
  - id: verify-main-shell-divider
    content: 验证主界面左右分割条视觉变细且拖拽体验不退化
    status: pending
isProject: false
---

# 主分割条方案2实施计划

## 目标

把主界面左侧面板与右侧 3D 显示区域之间的分割条改成“看起来更细”，但保持现在的拖拽手感不变。

## 现状定位

- 主分割条实现位于 [GameEngine_Ver_1/MainShell/UI/macOS/EditorSplitContainerView_macOS.swift](GameEngine_Ver_1/MainShell/UI/macOS/EditorSplitContainerView_macOS.swift)。
- 当前“粗”的直接原因是：`dividerThickness` 默认是 `10`，而且 `commonInit()` 里给整个 `dividerView` 直接上了 `separatorColor` 背景，所以 10pt 热区被整块画出来。
- 外层控制器 [GameEngine_Ver_1/MainShell/Platforms/macOS/MainShellViewController_macOS.swift](GameEngine_Ver_1/MainShell/Platforms/macOS/MainShellViewController_macOS.swift) 只负责设置 `toolbarWidth`、`sidebarPanelMinWidth`、`sidebarPanelMaxWidthRatio`、`sidebarPanelWidth`，不依赖 divider 的具体视觉实现。
- 容易误改的相似组件是 [GameEngine_Ver_1/MotionEditorApp/UI/macOS/VerticalSplitContainerView_macOS.swift](GameEngine_Ver_1/MotionEditorApp/UI/macOS/VerticalSplitContainerView_macOS.swift)，它是面板内部上下分割，不是这次要处理的主界面左右分割。

## 实施策略

- 保留 `EditorSplitContainerView_macOS.dividerThickness = 10`，继续把它当成拖拽热区宽度。
- 保留 `DividerView.resetCursorRects()`、`NSPanGestureRecognizer`、`onDividerPan(_:)`、`availableWidthForPanel()`、`clampPanelWidth(...)` 这条链路不动，避免影响拖拽手感和 panel 宽度计算。
- 把 `dividerView` 从“整块着色的可见条”改成“透明命中容器”。
- 在 `dividerView` 中新增一条居中的细竖线视图，例如 `dividerLine`，只让这条 1 到 2pt 的线承担主要视觉表现。
- 根据最终效果，再决定是否保留 `dividerGrip` 但弱化其视觉权重，或者把 grip 也收细；前提是不缩小整个 `dividerView` 的命中区域。

## 预期改动文件

- 主要修改：[GameEngine_Ver_1/MainShell/UI/macOS/EditorSplitContainerView_macOS.swift](GameEngine_Ver_1/MainShell/UI/macOS/EditorSplitContainerView_macOS.swift)
- 只读核对，不预期修改：[GameEngine_Ver_1/MainShell/Platforms/macOS/MainShellViewController_macOS.swift](GameEngine_Ver_1/MainShell/Platforms/macOS/MainShellViewController_macOS.swift)
- 明确不动：[GameEngine_Ver_1/MotionEditorApp/UI/macOS/VerticalSplitContainerView_macOS.swift](GameEngine_Ver_1/MotionEditorApp/UI/macOS/VerticalSplitContainerView_macOS.swift)

## 验证点

- 分割条视觉宽度明显变细，但鼠标抓取拖拽区域仍然接近现在的 10pt。
- 左右拖拽时，panel 宽度变化逻辑与当前一致。
- `resizeLeftRight` cursor 仍覆盖完整拖拽热区。
- panel 显示/隐藏、toolbar 显示/隐藏时，divider 的显隐与布局不回归。
- 不影响面板内部 mesh/log 的上下分割条。

## 风险控制

- 不把 `dividerThickness` 暴露到 `MotionEditorLayoutState`，避免为了一个纯 view 层视觉问题扩大状态面。
- 不改 `MainShellViewController_macOS` 的接线逻辑，除非实现时发现必须新增一个 view 层初始化参数。
- 不改 iOS split 容器，避免跨平台连带变化。

