20260305_120832_motioneditor_fbx_log_panel_text_not_visible_fix

## Summary

- **现象**（macOS）：FBX 面板点击 Run 后只看到 `Running...`，面板里的日志文本区域看起来是空的；但 `Copy All` 能复制出完整日志内容。\n
- **根因**：日志文本实际已写入 `NSTextView.string`，但 `NSTextView/NSTextContainer` 的布局配置不足（containerSize/宽度跟踪/文字颜色/布局刷新），再叠加面板可能被 AutoLayout 压扁，导致 **文本不渲染或渲染为不可见**。\n
- **修复**：\n
  - macOS：补齐 `NSTextView` 的 TextContainer 宽度跟踪、containerSize、文字颜色、以及 layout 时更新 containerSize；并在设置文本后 `ensureLayout` 再滚动。\n
  - macOS：宿主层给 FBX 面板加最小高度，避免 panel 被压扁导致 scrollView 没空间。\n
  - iOS：补齐 `UITextView.textColor`（提升在毛玻璃/暗色背景下可读性）。\n
  - 增强诊断：在点击 FBX 按钮/Run/Clear 时追加 `[UI] ...` 日志，帮助区分“UI 刷新链路”与“runtime 导入链路”。\n

## 变更文件

- `GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorFbxImportPanelView_macOS.swift`
- `GameEngine_Ver_1/MotionEditorApp/Engine/MotionEditorEngine.swift`
- `GameEngine_Ver_1/MotionEditorApp/UI/iOS/MotionEditorFbxImportPanelView_iOS.swift`

---

## 1) macOS：NSTextView 文本存在但不可见（TextContainer/布局修复）

### Before

```swift
// Path: GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorFbxImportPanelView_macOS.swift
// Type: MotionEditorFbxImportPanelView_macOS
// Function: buildUI(), setLogText(_:)
// Problem:
// - NSTextView 只设置了 font/backgroundInset
// - 未显式设置 textColor / drawsBackground
// - 未配置 textContainer.widthTracksTextView / containerSize
// - setLogText 后直接 scrollToEnd，可能在 layout 未完成时滚动/渲染不稳定
textView.font = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
textView.backgroundColor = .clear
textView.textContainerInset = NSSize(width: 10, height: 10)

private func setLogText(_ text: String) {
    textView.string = text
    textView.scrollToEndOfDocument(nil)
}
```

### After

```swift
// Path: GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorFbxImportPanelView_macOS.swift
// Type: MotionEditorFbxImportPanelView_macOS
// Functions: buildUI(), setLogText(_:) , layout()
// Fix:
// - 显式设置 textColor，并禁用背景绘制
// - 让 textContainer 跟随 view 宽度，且 containerSize 高度为极大值
// - layout() 内根据 scrollView.contentSize.width 更新 containerSize，避免宽度为 0 导致不渲染
// - setLogText 后 ensureLayout，再 scrollToEnd，确保布局完成后滚动
textView.font = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
textView.drawsBackground = false
textView.textColor = .labelColor
textView.textContainerInset = NSSize(width: 10, height: 10)
textView.isHorizontallyResizable = false
textView.isVerticallyResizable = true
textView.autoresizingMask = [.width]
textView.textContainer?.widthTracksTextView = true
textView.textContainer?.containerSize = NSSize(width: 1, height: CGFloat.greatestFiniteMagnitude)

private func setLogText(_ text: String) {
    textView.string = text
    if let c = textView.textContainer, let lm = textView.layoutManager {
        lm.ensureLayout(for: c)
    }
    textView.scrollToEndOfDocument(nil)
}

override func layout() {
    super.layout()
    let w = scrollView.contentSize.width
    if w.isFinite, w > 1, abs(w - lastScrollWidth) > 0.5 {
        lastScrollWidth = w
        textView.textContainer?.containerSize = NSSize(width: w, height: CGFloat.greatestFiniteMagnitude)
    }
}
```

---

## 2) macOS：宿主层给 FBX 面板加最小高度（避免被压扁）

### Before

```swift
// Path: GameEngine_Ver_1/MotionEditorApp/Engine/MotionEditorEngine.swift
// Function: bind(view: NSView, window: NSWindow)
// Problem: panel 只有 top/left/width/bottom<= 约束，理论上可能在窗口较小或布局竞争时被压扁
NSLayoutConstraint.activate([
    p.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 12),
    p.topAnchor.constraint(equalTo: view.topAnchor, constant: 56),
    p.widthAnchor.constraint(equalToConstant: 360),
    p.bottomAnchor.constraint(lessThanOrEqualTo: view.bottomAnchor, constant: -12),
])
```

### After

```swift
// Path: GameEngine_Ver_1/MotionEditorApp/Engine/MotionEditorEngine.swift
// Function: bind(view: NSView, window: NSWindow)
// Fix: 加最小高度，确保 scrollView 有空间显示文本
NSLayoutConstraint.activate([
    p.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 12),
    p.topAnchor.constraint(equalTo: view.topAnchor, constant: 56),
    p.widthAnchor.constraint(equalToConstant: 360),
    p.bottomAnchor.constraint(lessThanOrEqualTo: view.bottomAnchor, constant: -12),
    p.heightAnchor.constraint(greaterThanOrEqualToConstant: 320),
])
```

---

## 3) iOS：补齐 UITextView 文字颜色（可读性修复）

### Before

```swift
// Path: GameEngine_Ver_1/MotionEditorApp/UI/iOS/MotionEditorFbxImportPanelView_iOS.swift
// Function: buildUI()
// Problem: 未显式设置 textColor，在毛玻璃/暗色下可能可读性不稳定
textView.backgroundColor = .clear
textView.textContainerInset = UIEdgeInsets(top: 10, left: 10, bottom: 10, right: 10)
```

### After

```swift
// Path: GameEngine_Ver_1/MotionEditorApp/UI/iOS/MotionEditorFbxImportPanelView_iOS.swift
// Function: buildUI()
// Fix: 明确使用系统 label 色，保证暗色/亮色都可读
textView.backgroundColor = .clear
textView.textColor = .label
textView.textContainerInset = UIEdgeInsets(top: 10, left: 10, bottom: 10, right: 10)
```

---

## 4) 诊断增强：点击按钮/Run/Clear 立刻写入 `[UI] ...` 行

### After

```swift
// Path: GameEngine_Ver_1/MotionEditorApp/Engine/MotionEditorEngine.swift
// Function: onFbxButtonTapped_iOS(), onFbxButtonTapped_macOS(_:)
// Purpose: 立即写入 UI 日志，验证“面板刷新链路”与“runtime 导入链路”是否分离
tools.appendFbxImportLogLine("[UI] tap FBX button")
tools.enqueue(.fbxImportRunA2_2A)
```

```swift
// Path: GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorFbxImportPanelView_macOS.swift
// Function: onRunClicked(), onClearClicked()
// Purpose: Run/Clear 点击时先写日志，再 enqueue 事件
tools.appendFbxImportLogLine("[UI] enqueue fbxImportRunA2_2A")
tools.enqueue(.fbxImportRunA2_2A)
```

