# 20260312_130248_macos_log_panel_search_field_match_count

## 背景

这次记录对应的是 `日志搜索方案B` 在公共日志基类上的第二轮实现。

上一轮已经把 `macOS` 下 `GLB/FBX` 的 `mesh + log` 公共骨架抽到了 `MotionEditorSearchablePreviewPanelBase_macOS`。这一次继续在这层上补齐日志搜索能力，让两个面板一起获得：

1. 日志面板内嵌搜索框。
2. 实时匹配数显示。
3. 命中高亮。
4. 搜索时不再被自动滚底打断。

## 时间戳来源

```bash
# 文件路径: system date
# 函数: shell command
# 作用: 生成本次 commit record 的时间戳前缀
date +"%Y%m%d_%H%M%S"
```

执行结果：`20260312_130248`

## 涉及文件

- `GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorSearchablePreviewPanelBase_macOS.swift`

## 修改前的核心问题

修改前虽然已经有公共日志基类，但日志区域仍然只是一个纯 `NSTextView + NSScrollView`：

1. 没有搜索框。
2. 没有匹配数。
3. 没有高亮。
4. 每次日志刷新都会直接 `scrollToEndOfDocument(nil)`，用户一旦想在日志里查找旧内容，新增日志就会把视图重新拉到底部。

所以这一轮处理的根因不是“加一个输入框”，而是把日志区域从“纯输出控件”升级成“可搜索的日志展示容器”。

## 修改1：基类新增搜索状态与搜索 UI

### 修改前

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorSearchablePreviewPanelBase_macOS.swift
// 函数: 类型定义与成员区
// 作用: 修改前公共日志基类只有 status/textView/scrollView/meshTable 等基础控件，没有搜索输入、匹配数和搜索状态
class MotionEditorSearchablePreviewPanelBase_macOS: NSView, NSTableViewDataSource, NSTableViewDelegate {
    let tools: MotionEditorToolState
    let previewSource: MotionEditorToolState.PreviewSource

    var onRequestClose: (() -> Void)?

    let statusLabel = NSTextField(labelWithString: "")
    let textView = NSTextView()
    let scrollView = NSScrollView()
    let meshTableView = NSTableView()
    let meshScrollView = NSScrollView()
    let splitView = VerticalSplitContainerView_macOS()

    private let effectView = NSVisualEffectView()
    private let contentStack = NSStackView()
    private var meshList: [MotionEditorToolState.PreviewMeshListItem] = []
    private var selectedMeshResource: RenderMeshResource? = nil
    private var lastScrollWidth: CGFloat = -1
    private var didInstallCommonUI = false
    private var didBindSharedObservers = false
}
```

### 修改后

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorSearchablePreviewPanelBase_macOS.swift
// 函数: 类型定义与成员区 / configureSearchUI()
// 作用: 修改后在公共日志基类内加入搜索框、匹配数标签、日志容器视图，以及搜索状态缓存
class MotionEditorSearchablePreviewPanelBase_macOS: NSView, NSTableViewDataSource, NSTableViewDelegate, NSTextFieldDelegate, NSSearchFieldDelegate {
    let tools: MotionEditorToolState
    let previewSource: MotionEditorToolState.PreviewSource

    var onRequestClose: (() -> Void)?

    let statusLabel = NSTextField(labelWithString: "")
    let searchField = NSSearchField()
    let matchCountLabel = NSTextField(labelWithString: "0 matches")
    let textView = NSTextView()
    let scrollView = NSScrollView()
    let meshTableView = NSTableView()
    let meshScrollView = NSScrollView()
    let splitView = VerticalSplitContainerView_macOS()

    private let effectView = NSVisualEffectView()
    private let contentStack = NSStackView()
    private let logContainerView = NSView()
    private let logStackView = NSStackView()
    private var meshList: [MotionEditorToolState.PreviewMeshListItem] = []
    private var selectedMeshResource: RenderMeshResource? = nil
    private var lastScrollWidth: CGFloat = -1
    private var didInstallCommonUI = false
    private var didBindSharedObservers = false
    private var logText: String = ""
    private var searchQuery: String = ""
    private var matchRanges: [NSRange] = []

    private enum LogScrollMode {
        case scrollToEnd
        case preservePosition
        case scrollToFirstMatch
    }

    private func configureSearchUI() {
        searchField.placeholderString = "Search logs"
        searchField.delegate = self
        searchField.font = NSFont.systemFont(ofSize: 12, weight: .regular)
        searchField.sendsWholeSearchString = false

        matchCountLabel.font = NSFont.systemFont(ofSize: 11, weight: .regular)
        matchCountLabel.textColor = .secondaryLabelColor
        matchCountLabel.alignment = .right
    }
}
```

### 说明

这一步把搜索相关状态严格限制在基类本地，没有把 `searchQuery` 或 `matchCount` 提升到 `ToolState`。这样 `GLB/FBX` 共享同一套实现，但不会把纯展示态污染到共享状态层。

## 修改2：日志底部容器从纯 `scrollView` 升级为 `搜索行 + 日志滚动区`

### 修改前

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorSearchablePreviewPanelBase_macOS.swift
// 函数: buildCommonUI() / configureScrollViews() / configureSplitView()
// 作用: 修改前 split 的 bottom host 直接挂载 scrollView，日志区域没有独立搜索容器
private func buildCommonUI(
    title: String,
    actionButtonPrefixViews: [NSView],
    contentViewsBeforeStatus: [NSView]
) {
    configureTextView()
    configureMeshTableView()
    configureScrollViews()
    configureSplitView()
}

private func configureScrollViews() {
    meshScrollView.documentView = meshTableView
    meshScrollView.hasVerticalScroller = true
    meshScrollView.drawsBackground = false

    scrollView.documentView = textView
    scrollView.hasVerticalScroller = true
    scrollView.drawsBackground = false
}

private func configureSplitView() {
    splitView.translatesAutoresizingMaskIntoConstraints = false
    splitView.minTopSizePt = 120
    splitView.minBottomSizePt = 200
    splitView.topRatio = 0.40
    splitView.setTopContentView(meshScrollView)
    splitView.setBottomContentView(scrollView)
}
```

### 修改后

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorSearchablePreviewPanelBase_macOS.swift
// 函数: buildCommonUI() / configureLogContainer() / configureSplitView()
// 作用: 修改后为日志区新增独立容器，让搜索行和日志滚动区都属于 split 的 bottom host
private func buildCommonUI(
    title: String,
    actionButtonPrefixViews: [NSView],
    contentViewsBeforeStatus: [NSView]
) {
    configureTextView()
    configureSearchUI()
    configureMeshTableView()
    configureScrollViews()
    configureLogContainer()
    configureSplitView()
}

private func configureLogContainer() {
    let searchRow = NSStackView(views: [searchField, matchCountLabel])
    searchRow.orientation = .horizontal
    searchRow.spacing = 8
    searchRow.alignment = .centerY

    logStackView.orientation = .vertical
    logStackView.alignment = .leading
    logStackView.spacing = 8

    logContainerView.addSubview(logStackView)
    logStackView.addArrangedSubview(searchRow)
    logStackView.addArrangedSubview(scrollView)

    NSLayoutConstraint.activate([
        logStackView.leadingAnchor.constraint(equalTo: logContainerView.leadingAnchor),
        logStackView.trailingAnchor.constraint(equalTo: logContainerView.trailingAnchor),
        logStackView.topAnchor.constraint(equalTo: logContainerView.topAnchor),
        logStackView.bottomAnchor.constraint(equalTo: logContainerView.bottomAnchor),
    ])
}

private func configureSplitView() {
    splitView.translatesAutoresizingMaskIntoConstraints = false
    splitView.minTopSizePt = 120
    splitView.minBottomSizePt = 200
    splitView.topRatio = 0.40
    splitView.setTopContentView(meshScrollView)
    splitView.setBottomContentView(logContainerView)
}
```

### 说明

这里的关键是“搜索框跟日志继承在一块”。搜索框不是外挂在 panel 顶部，而是明确成为日志区域的一部分，布局边界和职责边界都在基类内闭合。

## 修改3：日志刷新从“直接写字符串并滚底”改成“搜索驱动的展示刷新”

### 修改前

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorSearchablePreviewPanelBase_macOS.swift
// 函数: setLogText(_:)
// 作用: 修改前每次日志更新都直接覆盖文本并滚到底部，不支持高亮，也无法在搜索时保留用户视口
final func setLogText(_ text: String) {
    textView.string = text
    if let container = textView.textContainer, let layoutManager = textView.layoutManager {
        layoutManager.ensureLayout(for: container)
    }
    textView.scrollToEndOfDocument(nil)
}
```

### 修改后

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorSearchablePreviewPanelBase_macOS.swift
// 函数: setLogText(_:) / controlTextDidChange(_:) / refreshLogPresentation(scrollMode:)
// 作用: 修改后把日志显示切到统一刷新流程，支持搜索词变化、匹配统计、高亮和按场景控制滚动策略
final func setLogText(_ text: String) {
    logText = text
    let scrollMode: LogScrollMode = searchQuery.isEmpty ? .scrollToEnd : .preservePosition
    refreshLogPresentation(scrollMode: scrollMode)
}

func controlTextDidChange(_ obj: Notification) {
    guard obj.object as AnyObject? === searchField else { return }
    searchQuery = searchField.stringValue
    let scrollMode: LogScrollMode = searchQuery.isEmpty ? .scrollToEnd : .scrollToFirstMatch
    refreshLogPresentation(scrollMode: scrollMode)
}

private func refreshLogPresentation(scrollMode: LogScrollMode) {
    let attributed = NSMutableAttributedString(
        string: logText,
        attributes: baseLogAttributes()
    )
    matchRanges = matchRanges(in: logText, query: searchQuery)
    for range in matchRanges {
        attributed.addAttributes(searchHighlightAttributes(), range: range)
    }

    if let textStorage = textView.textStorage {
        textStorage.setAttributedString(attributed)
    } else {
        textView.string = logText
    }
    updateMatchCountLabel()

    switch scrollMode {
    case .scrollToEnd:
        textView.scrollToEndOfDocument(nil)
    case .preservePosition:
        break
    case .scrollToFirstMatch:
        if let firstMatch = matchRanges.first {
            textView.scrollRangeToVisible(firstMatch)
        }
    }
}
```

### 说明

这一步解决了两个核心问题：

1. 搜索词变化时，匹配数和高亮能够跟着更新。
2. 搜索非空时，新增日志不会强制把用户从当前查看位置拉回到底部。

## 修改4：新增匹配统计与高亮算法

### 修改前

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorSearchablePreviewPanelBase_macOS.swift
// 函数: N/A（修改前不存在）
// 作用: 修改前没有匹配计算、匹配数刷新和高亮属性定义
// 该部分在修改前不存在。
```

### 修改后

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorSearchablePreviewPanelBase_macOS.swift
// 函数: baseLogAttributes() / searchHighlightAttributes() / matchRanges(in:query:) / updateMatchCountLabel()
// 作用: 修改后新增统一的日志字体属性、搜索高亮样式、大小写不敏感匹配算法，以及匹配数字段更新
private func baseLogAttributes() -> [NSAttributedString.Key: Any] {
    [
        .font: NSFont.monospacedSystemFont(ofSize: 11, weight: .regular),
        .foregroundColor: NSColor.labelColor,
    ]
}

private func searchHighlightAttributes() -> [NSAttributedString.Key: Any] {
    [
        .backgroundColor: NSColor.systemYellow.withAlphaComponent(0.35),
    ]
}

private func matchRanges(in text: String, query: String) -> [NSRange] {
    guard !query.isEmpty else { return [] }

    let nsText = text as NSString
    var searchRange = NSRange(location: 0, length: nsText.length)
    var ranges: [NSRange] = []

    while searchRange.length > 0 {
        let found = nsText.range(
            of: query,
            options: [.caseInsensitive, .literal],
            range: searchRange
        )
        if found.location == NSNotFound { break }
        ranges.append(found)

        let nextLocation = found.location + max(found.length, 1)
        if nextLocation >= nsText.length { break }
        searchRange = NSRange(location: nextLocation, length: nsText.length - nextLocation)
    }

    return ranges
}

private func updateMatchCountLabel() {
    let count = matchRanges.count
    matchCountLabel.stringValue = count == 1 ? "1 match" : "\(count) matches"
}
```

### 说明

首版实现故意保持简单：

- 普通字符串匹配。
- 大小写不敏感。
- 全量高亮。
- 只显示总命中数，不做上/下跳转。

这样可以先把搜索基础能力稳定地落在基类里，后续要扩展导航或高级搜索时也有清晰挂点。

## 验证

### Lint

```text
# 文件路径: IDE diagnostics
# 函数: ReadLints
# 作用: 检查本次修改的日志基类文件是否引入新的诊断问题
No linter errors found.
```

### Swift 静态检查

```bash
# 文件路径: xcrun swiftc
# 函数: shell command
# 作用: 对全仓库 Swift 文件做 typecheck，确认这次日志搜索改动没有引入新的静态错误
python3 - <<'PY'
from pathlib import Path
import subprocess
root = Path('/Users/shaun/Library/Mobile Documents/com~apple~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1')
files = sorted(str(p) for p in root.rglob('*.swift'))
cmd = ['xcrun', 'swiftc', '-typecheck', *files]
proc = subprocess.run(cmd, capture_output=True, text=True)
print(proc.stdout)
print(proc.stderr)
raise SystemExit(proc.returncode)
PY
```

结果说明：

- 这次新增的 `searchField.delegate` 在初版实现时缺少 `NSSearchFieldDelegate` 适配，已在同轮修正。
- 修正后，本次改动面没有新增 `lint` 或 `typecheck` 错误。
- 全量 `swiftc -typecheck` 仍然停在仓库里已有的 `GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift` 旧错误上，与这次日志搜索改动无关。

## 本轮结论

这次修改后，`GLB/FBX` 两个面板已经通过共享基类一起获得日志搜索能力：

1. 搜索框在日志面板内部。
2. 匹配数实时显示。
3. 命中内容高亮。
4. 搜索过程中不会因为日志刷新被强制拉回到底部。

这一步把“可搜索日志面板”的基础能力完整落在了 `MotionEditorSearchablePreviewPanelBase_macOS`，后续如果还要补 `next/prev` 命中跳转、大小写开关或正则，都可以继续沿着这层扩展。
