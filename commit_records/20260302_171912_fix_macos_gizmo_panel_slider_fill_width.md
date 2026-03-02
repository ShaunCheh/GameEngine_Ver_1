20260302_171912_fix_macos_gizmo_panel_slider_fill_width

## 目的

修复 macOS 上 MotionEditor 的 gizmo 面板里，`NSSlider` **没有铺满面板宽度**的问题（只显示很短的一段）。

## 修改前

`MotionEditorGizmoPanelView_macOS` 使用 `NSStackView` 且 `alignment = .leading`，没有对 arranged subviews 的宽度做约束。\n
在该布局下，`NSSlider` 会保持自身的 **intrinsic width**，因此视觉上只占面板的一小部分。

```swift
// File: GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorGizmoPanelView_macOS.swift
// Class: MotionEditorGizmoPanelView_macOS
// Function: buildUI()
// Purpose: 构建 gizmo 面板（修改前：slider 依赖 intrinsic width，未被拉伸）
let stack = NSStackView()
stack.orientation = .vertical
stack.alignment = .leading
stack.spacing = 10

stack.addArrangedSubview(makeAxisRow(axis: .x, label: "X (deg)", color: .systemRed, slider: sliderX))
stack.addArrangedSubview(makeAxisRow(axis: .y, label: "Y (deg)", color: .systemGreen, slider: sliderY))
stack.addArrangedSubview(makeAxisRow(axis: .z, label: "Z (deg)", color: .systemBlue, slider: sliderZ))
```

## 修改后

保持 `NSStackView.alignment = .leading`（该属性类型是 `NSLayoutConstraint.Attribute`，并不存在 `.fill`），改为用 **AutoLayout 约束**显式拉伸宽度：

- 对 `stack.arrangedSubviews`：加 `widthAnchor == stack.widthAnchor`，让每一行铺满 stack 宽度
- 对每个 axis row 内的 `slider`：加 `leading/trailing` 约束到 row，确保 slider 真正拉伸到整行宽度
- 同时用 hugging/compression priority 让 slider 优先拉伸

```swift
// File: GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorGizmoPanelView_macOS.swift
// Class: MotionEditorGizmoPanelView_macOS
// Function: buildUI()
// Purpose: 通过 width 约束强制行宽铺满，从而让 NSSlider 拉伸到面板宽度
let stack = NSStackView()
stack.orientation = .vertical
stack.alignment = .leading
stack.spacing = 10

let rowX = makeAxisRow(axis: .x, label: "X (deg)", color: .systemRed, slider: sliderX)
let rowY = makeAxisRow(axis: .y, label: "Y (deg)", color: .systemGreen, slider: sliderY)
let rowZ = makeAxisRow(axis: .z, label: "Z (deg)", color: .systemBlue, slider: sliderZ)
stack.addArrangedSubview(rowX)
stack.addArrangedSubview(rowY)
stack.addArrangedSubview(rowZ)

for v in stack.arrangedSubviews {
    v.translatesAutoresizingMaskIntoConstraints = false
    v.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
}
```

```swift
// File: GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorGizmoPanelView_macOS.swift
// Function: makeAxisRow(axis:label:color:slider:)
// Purpose: slider 绑定到 row 左右边缘，确保铺满宽度
slider.setContentHuggingPriority(.defaultLow, for: .horizontal)
slider.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

NSLayoutConstraint.activate([
    slider.leadingAnchor.constraint(equalTo: row.leadingAnchor),
    slider.trailingAnchor.constraint(equalTo: row.trailingAnchor),
])
```

## 结果

- macOS 上 gizmo 面板内的 `NSSlider` 将随面板宽度拉伸，铺满可用宽度，不再只显示一小段。

