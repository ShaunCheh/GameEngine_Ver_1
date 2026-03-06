20260307_000438_motioneditor_fbx_panel_mesh_log_split_drag_divider

## Summary

- **需求**：MotionEditor 的 FBX 面板中，mesh 列表与日志区域之间增加分割线，拖动分割线可调整二者高度。
- **实现策略**：不使用系统 split 组件，新增自研 `VerticalSplitContainerView_*`（iOS/macOS 各一份），由其管理 `top/bottom` 内容与 divider 拖拽，并在 FBX 面板中用该容器承载 mesh/log 两块 UI。
- **附带修复**：
  - **macOS 编译错误**：将错误调用 `setHuggingPriority` 修正为 AppKit 正确 API `setContentHuggingPriority(_:for:)`。
  - **macOS 拖拽方向反了**：修正 `NSPanGestureRecognizer` 的 Y 方向（AppKit +Y 向上，向下拖动 `translation.y` 常为负）。

> 时间戳来源：系统命令 `date "+%Y%m%d_%H%M%S"` 输出。

## 变更文件

- 新增
  - `GameEngine_Ver_1/MotionEditorApp/UI/iOS/VerticalSplitContainerView_iOS.swift`
  - `GameEngine_Ver_1/MotionEditorApp/UI/macOS/VerticalSplitContainerView_macOS.swift`
- 修改
  - `GameEngine_Ver_1/MotionEditorApp/UI/iOS/MotionEditorFbxImportPanelView_iOS.swift`
  - `GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorFbxImportPanelView_macOS.swift`

## 1) 面板结构调整（Before/After）

### iOS：`MotionEditorFbxImportPanelView_iOS.buildUI()`

#### Before（mesh 与 log 直接作为 StackView arrangedSubviews；仅靠 min height 兜底）

```swift
// Path: GameEngine_Ver_1/MotionEditorApp/UI/iOS/MotionEditorFbxImportPanelView_iOS.swift
// Function: buildUI()
// Before: meshTable/textView 直接排在 stack 里；无法插入可拖拽 divider
let stack = UIStackView(arrangedSubviews: [title, row, scaleRow, statusLabel, meshTable, textView])
// ...
NSLayoutConstraint.activate([
    // ...
    meshTable.heightAnchor.constraint(greaterThanOrEqualToConstant: 120),
    textView.heightAnchor.constraint(greaterThanOrEqualToConstant: 180),
])
```

#### After（mesh/log 放入自研 split；stack 只关心 split 这一块）

```swift
// Path: GameEngine_Ver_1/MotionEditorApp/UI/iOS/MotionEditorFbxImportPanelView_iOS.swift
// Function: buildUI()
// After: 用 VerticalSplitContainer 承载 mesh/log；拖拽由 split 内部处理
let split = VerticalSplitContainerView_iOS()
split.minTopSizePt = 120
split.minBottomSizePt = 180
split.topRatio = 0.40
split.setTopContentView(meshTable)
split.setBottomContentView(textView)

let stack = UIStackView(arrangedSubviews: [title, row, scaleRow, statusLabel, split])
```

### macOS：`MotionEditorFbxImportPanelView_macOS.buildUI()`

#### Before（meshScrollView 与 log scrollView 直接相邻；只能用 min height 兜底）

```swift
// Path: GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorFbxImportPanelView_macOS.swift
// Function: buildUI()
// Before: meshScrollView/scrollView 直接排在 stack 里；无法插入可拖拽 divider
stack.addArrangedSubview(statusLabel)
stack.addArrangedSubview(meshScrollView)
stack.addArrangedSubview(scrollView)

NSLayoutConstraint.activate([
    // ...
    meshScrollView.heightAnchor.constraint(greaterThanOrEqualToConstant: 120),
    scrollView.heightAnchor.constraint(greaterThanOrEqualToConstant: 200),
])
```

#### After（mesh/log 放入自研 split；stack 只关心 split）

```swift
// Path: GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorFbxImportPanelView_macOS.swift
// Function: buildUI()
// After: 用 VerticalSplitContainer 承载 mesh/log；拖拽由 split 内部处理
let split = VerticalSplitContainerView_macOS()
split.minTopSizePt = 120
split.minBottomSizePt = 200
split.topRatio = 0.40
split.setTopContentView(meshScrollView)
split.setBottomContentView(scrollView)

stack.addArrangedSubview(statusLabel)
stack.addArrangedSubview(split)
```

## 2) 自研分割容器实现（关键逻辑）

### iOS：`VerticalSplitContainerView_iOS`

```swift
// Path: GameEngine_Ver_1/MotionEditorApp/UI/iOS/VerticalSplitContainerView_iOS.swift
// Function: onDividerPan(_:)
// Purpose: 拖拽 divider 调整 topHostView.height 常量；并按 minTop/minBottom 做 clamp
@objc private func onDividerPan(_ g: UIPanGestureRecognizer) {
    let t = g.translation(in: self)
    g.setTranslation(.zero, in: self)

    let avail = availableSplitHeight()
    guard avail > 1 else { return }

    let cur = topHeightConstraint?.constant ?? (avail * topRatio)
    let next = clampTopHeight(cur + t.y, avail: avail) // drag down => top bigger
    topHeightConstraint?.constant = next
    topRatio = min(0.95, max(0.05, next / avail))

    setNeedsLayout()
    layoutIfNeeded()
}
```

### macOS：`VerticalSplitContainerView_macOS`

```swift
// Path: GameEngine_Ver_1/MotionEditorApp/UI/macOS/VerticalSplitContainerView_macOS.swift
// Function: onDividerPan(_:)
// Purpose: 拖拽 divider 调整 topHostView.height 常量；并按 minTop/minBottom 做 clamp
@objc private func onDividerPan(_ g: NSPanGestureRecognizer) {
    let t = g.translation(in: self)
    g.setTranslation(.zero, in: self)

    let avail = availableSplitHeight()
    guard avail > 1 else { return }

    let cur = topHeightConstraint?.constant ?? (avail * topRatio)
    let next = clampTopHeight(cur - t.y, avail: avail)
    topHeightConstraint?.constant = next
    topRatio = min(0.95, max(0.05, next / avail))

    needsLayout = true
    layoutSubtreeIfNeeded()
}
```

## 3) macOS 编译错误修复（API 更正）

### Before（错误 API：`NSView` 没有 `setHuggingPriority`）

```swift
// Path: GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorFbxImportPanelView_macOS.swift
// Function: buildUI()
// Before: 编译错误：Value of type 'VerticalSplitContainerView_macOS' has no member 'setHuggingPriority'
split.setHuggingPriority(.defaultLow, for: .vertical)
split.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
```

### After（正确 API：`setContentHuggingPriority` + 明确 Priority 类型）

```swift
// Path: GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorFbxImportPanelView_macOS.swift
// Function: buildUI()
// After: 使用 AppKit 正确 API，且让 defaultLow 的类型推断明确
split.setContentHuggingPriority(NSLayoutConstraint.Priority.defaultLow, for: .vertical)
split.setContentCompressionResistancePriority(NSLayoutConstraint.Priority.defaultLow, for: .vertical)
```

## 4) macOS 拖拽方向修复（与鼠标移动方向一致）

### 根因

AppKit 视图坐标系 **+Y 向上**。实际向下拖动时，`NSPanGestureRecognizer.translation(in:).y` 往往为**负值**。如果直接用 `cur + t.y`，就会造成“鼠标向下拖，divider 反向”的现象。

### Before（方向反了）

```swift
// Path: GameEngine_Ver_1/MotionEditorApp/UI/macOS/VerticalSplitContainerView_macOS.swift
// Function: onDividerPan(_:)
// Before: 使用 cur + t.y，向下拖时 t.y 为负，导致 topHeight 变小（方向相反）
let next = clampTopHeight(cur + t.y, avail: avail)
```

### After（方向正确）

```swift
// Path: GameEngine_Ver_1/MotionEditorApp/UI/macOS/VerticalSplitContainerView_macOS.swift
// Function: onDividerPan(_:)
// After: 使用 cur - t.y，让 divider 随鼠标移动：向下拖 => top 变大
let next = clampTopHeight(cur - t.y, avail: avail)
```

