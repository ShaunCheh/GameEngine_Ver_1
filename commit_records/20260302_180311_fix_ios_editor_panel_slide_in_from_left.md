20260302_180311_fix_ios_editor_panel_slide_in_from_left

## 目的

修复 iOS 横屏下从 **Game -> Editor** 切换时，panel 视觉上会 **先从屏幕左侧出现，再移动到右侧** 的动画问题。

## 问题现象

横屏状态下，Game 模式 panel 隐藏（fullscreen metal）。切到 Editor 时 panel 显示并伴随动画，但动画起点错误，表现为 panel 从左边滑入再“跑到”右边。

## 根因分析

在 `EditorSplitContainerView_iOS` 中，Game 模式会把 panel 相关 view 隐藏，并且启用 fullscreen 约束；此时 `panelHostView` 的 frame 可能是 **旧值/未定义值**。\n
当切到 Editor 时，如果直接在动画中触发第一轮 `AutoLayout` 布局（`layoutIfNeeded()`），系统会对比：\n
\n
- 起始：旧 frame（常见为 x=0 左侧）\n
- 结束：新约束解出来的 frame（横屏右侧）\n
\n
于是 AutoLayout 会插值动画，造成“从左到右滑过去”的错觉。

## 修改前

`setPanelVisible(true, animated: true)` 会立即切换 hidden 状态，并在同一轮流程里进入布局/动画，从而允许 AutoLayout 以旧 frame 作为动画起点。

```swift
// File: GameEngine_Ver_1/MainShell/UI/iOS/EditorSplitContainerView_iOS.swift
// Class: EditorSplitContainerView_iOS
// Function: setPanelVisible(_:animated:) (before)
// Purpose: 直接切换 hidden + 更新约束（在动画布局时可能从旧 frame 插值）
panelHostView.isHidden = false
dividerView.isHidden = false
updateAxisModeAndApplyConstraints(force: true)
applyPanelSizeFromRatio(animated: animated)
```

## 修改后

在显示 panel 时，先 **performWithoutAnimation** 做一次“最终布局落地”，确保 panel 立即处于正确位置；\n
如果需要动画，仅做 **alpha 淡入**，避免 frame 位移插值。\n
隐藏 panel 时则做 alpha 淡出，结束后再 hidden 并切回 fullscreen 约束。

```swift
// File: GameEngine_Ver_1/MainShell/UI/iOS/EditorSplitContainerView_iOS.swift
// Class: EditorSplitContainerView_iOS
// Function: setPanelVisible(_:animated:) (after)
// Purpose:
// - 显示：先无动画落地最终约束与 layoutIfNeeded，避免从旧 frame 插值
// - 动画：只做 alpha 淡入/淡出
UIView.performWithoutAnimation {
    self.updateAxisModeAndApplyConstraints(force: true)
    self.applyPanelSizeFromRatio(animated: false)
    self.layoutIfNeeded()
}
UIView.animate(withDuration: 0.18) {
    self.panelHostView.alpha = 1
    self.dividerView.alpha = 1
}
```

## 结果

- 横屏从 Game 切换到 Editor 时，panel 不再从左侧滑入再移动到右侧。\n
- panel 直接出现在最终正确位置（右侧），可选淡入显示。\n

