# 20260312_175738_macos_main_shell_divider_visual_thin_keep_drag_hit_target

## 背景

这次记录对应的是主界面 `macOS` 左侧面板与右侧 `3D` 显示区域之间的左右分割条细化。

目标不是缩小拖拽热区，而是按“方案2”把分割条做成：

1. 视觉上更细
2. 拖拽热区保持不变
3. 面板宽度计算与拖拽逻辑保持不变

本轮只修改了主界面分割容器，不涉及面板内部上下分割条。

## 时间戳来源

```bash
# 文件路径: system date
# 函数: shell command
# 作用: 生成本次 commit record 的时间戳前缀
date +"%Y%m%d_%H%M%S"
#
# 输出:
# 20260312_175738
```

## 改动范围

```bash
# 文件路径: git status
# 函数: shell command
# 作用: 说明本轮主分割条细化只修改了一个 macOS 主界面容器文件
git status --short
#
# 输出:
#  M GameEngine_Ver_1/MainShell/UI/macOS/EditorSplitContainerView_macOS.swift
```

涉及文件：

- `GameEngine_Ver_1/MainShell/UI/macOS/EditorSplitContainerView_macOS.swift`

## 修改1：分割条结构从“整块着色 + grip”改成“透明热区 + 细线 + grip”

### 修改前

```swift
// 文件路径: GameEngine_Ver_1/MainShell/UI/macOS/EditorSplitContainerView_macOS.swift
// 函数: 类型成员区
// 作用: 修改前分割条只有 dividerView 和 dividerGrip，没有独立的细线视图
var onPanelWidthChanged: ((CGFloat) -> Void)?

private let dividerView = DividerView()
private let dividerGrip = NSView()

private var _toolbarWidth: CGFloat = 60
private var _minPanelWidth: CGFloat = 220
private var _maxPanelWidthRatio: CGFloat = 0.60
private var _dividerThickness: CGFloat = 10
```

### 修改后

```swift
// 文件路径: GameEngine_Ver_1/MainShell/UI/macOS/EditorSplitContainerView_macOS.swift
// 函数: 类型成员区
// 作用: 修改后新增独立的 dividerLine，用于把 10pt 热区和更细的视觉线条拆开
var onPanelWidthChanged: ((CGFloat) -> Void)?

private let dividerView = DividerView()
private let dividerLine = NSView()
private let dividerGrip = NSView()

private var _toolbarWidth: CGFloat = 60
private var _minPanelWidth: CGFloat = 220
private var _maxPanelWidthRatio: CGFloat = 0.60
private var _dividerThickness: CGFloat = 10
```

### 说明

这一改动把“命中层”和“视觉层”拆开了：`dividerView` 继续负责拖拽热区，`dividerLine` 负责细线视觉。

## 修改2：`commonInit()` 不再把整个 10pt 区域整块画出来

### 修改前

```swift
// 文件路径: GameEngine_Ver_1/MainShell/UI/macOS/EditorSplitContainerView_macOS.swift
// 函数: commonInit()
// 作用: 修改前整个 dividerView 都被 separatorColor 填充，所以 10pt 热区会完整显示成一条粗分割条
private func commonInit() {
    wantsLayer = true
    layer?.backgroundColor = NSColor.clear.cgColor

    toolbarHostView.translatesAutoresizingMaskIntoConstraints = false
    metalHostView.translatesAutoresizingMaskIntoConstraints = false
    panelHostView.translatesAutoresizingMaskIntoConstraints = false
    dividerView.translatesAutoresizingMaskIntoConstraints = false
    dividerGrip.translatesAutoresizingMaskIntoConstraints = false

    dividerView.wantsLayer = true
    dividerView.layer?.backgroundColor = NSColor.separatorColor.withAlphaComponent(0.9).cgColor

    dividerGrip.wantsLayer = true
    dividerGrip.layer?.backgroundColor = NSColor.tertiaryLabelColor.withAlphaComponent(0.35).cgColor
    dividerGrip.layer?.cornerRadius = 2.0

    addSubview(toolbarHostView)
    addSubview(panelHostView)
    addSubview(dividerView)
    addSubview(metalHostView)
    dividerView.addSubview(dividerGrip)

    NSLayoutConstraint.activate([
        dividerGrip.centerXAnchor.constraint(equalTo: dividerView.centerXAnchor),
        dividerGrip.centerYAnchor.constraint(equalTo: dividerView.centerYAnchor),
        dividerGrip.widthAnchor.constraint(equalToConstant: 4),
        dividerGrip.heightAnchor.constraint(equalToConstant: 36),
    ])

    let pan = NSPanGestureRecognizer(target: self, action: #selector(onDividerPan(_:)))
    dividerView.addGestureRecognizer(pan)
}
```

### 修改后

```swift
// 文件路径: GameEngine_Ver_1/MainShell/UI/macOS/EditorSplitContainerView_macOS.swift
// 函数: commonInit()
// 作用: 修改后 dividerView 变成透明热区容器，只渲染中间 1pt 细线和更细的 grip，从视觉上减薄分割条
private func commonInit() {
    wantsLayer = true
    layer?.backgroundColor = NSColor.clear.cgColor

    toolbarHostView.translatesAutoresizingMaskIntoConstraints = false
    metalHostView.translatesAutoresizingMaskIntoConstraints = false
    panelHostView.translatesAutoresizingMaskIntoConstraints = false
    dividerView.translatesAutoresizingMaskIntoConstraints = false
    dividerLine.translatesAutoresizingMaskIntoConstraints = false
    dividerGrip.translatesAutoresizingMaskIntoConstraints = false

    dividerView.wantsLayer = true
    dividerView.layer?.backgroundColor = NSColor.clear.cgColor

    dividerLine.wantsLayer = true
    dividerLine.layer?.backgroundColor = NSColor.separatorColor.withAlphaComponent(0.9).cgColor

    dividerGrip.wantsLayer = true
    dividerGrip.layer?.backgroundColor = NSColor.tertiaryLabelColor.withAlphaComponent(0.35).cgColor
    dividerGrip.layer?.cornerRadius = 1.5

    addSubview(toolbarHostView)
    addSubview(panelHostView)
    addSubview(dividerView)
    addSubview(metalHostView)
    dividerView.addSubview(dividerLine)
    dividerView.addSubview(dividerGrip)

    NSLayoutConstraint.activate([
        // 保留 10pt 外层热区，但只渲染中间 1pt 细线，避免整块区域都显得很粗。
        dividerLine.centerXAnchor.constraint(equalTo: dividerView.centerXAnchor),
        dividerLine.topAnchor.constraint(equalTo: dividerView.topAnchor),
        dividerLine.bottomAnchor.constraint(equalTo: dividerView.bottomAnchor),
        dividerLine.widthAnchor.constraint(equalToConstant: 1.0),

        dividerGrip.centerXAnchor.constraint(equalTo: dividerView.centerXAnchor),
        dividerGrip.centerYAnchor.constraint(equalTo: dividerView.centerYAnchor),
        dividerGrip.widthAnchor.constraint(equalToConstant: 3),
        dividerGrip.heightAnchor.constraint(equalToConstant: 32),
    ])

    let pan = NSPanGestureRecognizer(target: self, action: #selector(onDividerPan(_:)))
    dividerView.addGestureRecognizer(pan)
}
```

### 说明

这一步是这次视觉细化的核心：

1. `dividerView` 继续存在，但变成透明
2. `dividerLine` 只画中间一条 `1pt` 竖线
3. `dividerGrip` 从 `4 x 36` 调整为 `3 x 32`

所以用户看到的是更细的分割条，但鼠标命中的还是完整外层区域。

## 修改3：拖拽热区、宽度计算、cursor 逻辑刻意保持不变

### 本轮未改动的关键路径

```swift
// 文件路径: GameEngine_Ver_1/MainShell/UI/macOS/EditorSplitContainerView_macOS.swift
// 函数: dividerThickness / availableWidthForPanel() / onDividerPan(_:) / DividerView.resetCursorRects()
// 作用: 这一段本轮刻意不改，确保拖拽热区宽度、panel 宽度计算和左右拖拽 cursor 都保持原行为
var dividerThickness: CGFloat {
    get { _dividerThickness }
    set {
        let clamped = max(1, newValue)
        if abs(_dividerThickness - clamped) <= 0.5 { return }
        _dividerThickness = clamped
        dividerWidthConstraint?.constant = clamped
        needsLayout = true
    }
}

private func availableWidthForPanel() -> CGFloat {
    let toolbarReserved = isToolbarVisible ? toolbarWidth : 0
    return max(0, bounds.width - toolbarReserved - dividerThickness)
}

@objc private func onDividerPan(_ g: NSPanGestureRecognizer) {
    guard isToolbarVisible, isPanelVisible else { return }
    let t = g.translation(in: self)
    g.setTranslation(.zero, in: self)
    let avail = availableWidthForPanel()
    guard avail > 1 else { return }
    // ... 保持原有 panel 宽度拖拽逻辑不变 ...
}

private final class DividerView: NSView {
    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .resizeLeftRight)
    }
}
```

### 说明

也就是说，这次不是“把 divider 从 10pt 改成更小的真实宽度”，而是“保留 10pt 的热区，只把它画细”。

## 范围外

### 本轮未动的相似分割组件

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/UI/macOS/VerticalSplitContainerView_macOS.swift
// 函数: 类型成员区
// 作用: 这是面板内部上下分割条，不是主界面左右分割条，本轮没有改动它
final class VerticalSplitContainerView_macOS: NSView {
    let topHostView = NSView()
    let bottomHostView = NSView()

    var minTopSizePt: CGFloat = 120
    var minBottomSizePt: CGFloat = 200

    /// Thickness of the interactive divider area.
    var dividerThickness: CGFloat = 10 {
        didSet { dividerThicknessConstraint?.constant = dividerThickness }
    }
    // ...
}
```

## 验证

### Lint

```bash
# 文件路径: GameEngine_Ver_1/MainShell/UI/macOS/EditorSplitContainerView_macOS.swift
# 函数: ReadLints
# 作用: 检查主分割条细化后是否引入新的 IDE 诊断问题
# 结果:
# No linter errors found.
```

### Swift 静态检查

```bash
# 文件路径: xcrun swiftc
# 函数: shell command
# 作用: 对主分割条文件做定点 typecheck，确认视觉细化没有引入新的 Swift 静态错误
xcrun swiftc -typecheck "/Users/shaun/Library/Mobile Documents/com~apple~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/MainShell/UI/macOS/EditorSplitContainerView_macOS.swift"
#
# 输出:
# （空）
# exit code: 0
```

## 结果

这次调整后，主界面左右分割条的效果变成：

1. 外层 `10pt` 命中热区仍然保留
2. 视觉上只剩一条居中 `1pt` 细线
3. grip 更细更短
4. 面板宽度拖拽、cursor、宽度计算都保持原行为

因此这次是一次“纯视觉细化，不动交互宽度”的主界面分割条优化。
