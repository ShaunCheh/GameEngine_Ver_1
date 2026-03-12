# 20260312_152352_macos_log_panel_prev_next_segmented_navigation_phase1

## 背景

这次记录对应的是 `日志导航 B -> C` 方案里的 `阶段1` 实施。

在上一轮里，`GLB / FBX` 日志面板已经具备：

1. 搜索框。
2. 匹配数。
3. 全量命中高亮。

但仍然缺少“基于当前搜索结果进行前后跳转”的导航能力，所以用户虽然能看到匹配项，却无法顺着结果逐个定位。

这次阶段1的目标不是继续抽象，而是先在现有公共日志基类上把导航交互做全：

1. 增加 `Prev / Next` 导航控件。
2. 引入 `activeMatchIndex`。
3. 将匹配反馈升级为 `当前 / 总数`。
4. 对当前命中增加更强的视觉高亮。

## 时间戳来源

```bash
# 文件路径: system date
# 函数: shell command
# 作用: 生成本次 commit record 的时间戳前缀
date +"%Y%m%d_%H%M%S"
```

执行结果：`20260312_152352`

## 涉及文件

- `GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorSearchablePreviewPanelBase_macOS.swift`

## 修改前的核心问题

修改前公共日志基类虽然已经能搜索，但仍然停留在“只有搜索，没有导航”的状态：

1. 搜索行只有 `searchField + matchCountLabel`。
2. 匹配统计只知道“总共有几个”，不知道“当前停在哪一个”。
3. 搜索时只会滚到第一个命中，之后无法继续前进或后退。
4. 全部命中都用同一种黄色高亮，当前命中没有单独强调。

因此这次不是简单“多放两个按钮”，而是把搜索结果从“静态高亮”升级成“带当前焦点的可导航状态”。

## 修改1：搜索行加入 `NSSegmentedControl`

### 修改前

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorSearchablePreviewPanelBase_macOS.swift
// 函数: 类型定义与成员区 / configureLogContainer()
// 作用: 修改前搜索行只有搜索框和匹配数标签，没有 Prev / Next 导航控件
let statusLabel = NSTextField(labelWithString: "")
let searchField = NSSearchField()
let matchCountLabel = NSTextField(labelWithString: "0 matches")
let textView = NSTextView()
let scrollView = NSScrollView()

private func configureLogContainer() {
    let searchRow = NSStackView(views: [searchField, matchCountLabel])
    searchRow.orientation = .horizontal
    searchRow.spacing = 8
    searchRow.alignment = .centerY

    logStackView.addArrangedSubview(searchRow)
    logStackView.addArrangedSubview(scrollView)
}
```

### 修改后

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorSearchablePreviewPanelBase_macOS.swift
// 函数: 类型定义与成员区 / configureSearchUI() / configureLogContainer()
// 作用: 修改后把 Prev / Next 作为日志搜索行的一部分引入，并统一由基类管理
let statusLabel = NSTextField(labelWithString: "")
let searchField = NSSearchField()
let searchNavigationControl = NSSegmentedControl(
    labels: ["Prev", "Next"],
    trackingMode: .momentary,
    target: nil,
    action: nil
)
let matchCountLabel = NSTextField(labelWithString: "0 matches")
let textView = NSTextView()
let scrollView = NSScrollView()

private func configureSearchUI() {
    searchField.placeholderString = "Search logs"
    searchField.delegate = self

    searchNavigationControl.target = self
    searchNavigationControl.action = #selector(onSearchNavigationClicked(_:))
    searchNavigationControl.controlSize = .small
    searchNavigationControl.setContentHuggingPriority(.required, for: .horizontal)
    searchNavigationControl.setContentCompressionResistancePriority(.required, for: .horizontal)
    updateSearchNavigationUI()
}

private func configureLogContainer() {
    let searchRow = NSStackView(views: [searchField, searchNavigationControl, matchCountLabel])
    searchRow.orientation = .horizontal
    searchRow.spacing = 8
    searchRow.alignment = .centerY

    logStackView.addArrangedSubview(searchRow)
    logStackView.addArrangedSubview(scrollView)
}
```

### 说明

这里继续沿用现有基类架构，没有把按钮分散到 `GLB` 或 `FBX` 子类里。因为这两个面板已经共享同一个日志壳层，导航也应该在同一层统一生效。

## 修改2：引入 `activeMatchIndex`，把搜索结果变成可导航状态

### 修改前

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorSearchablePreviewPanelBase_macOS.swift
// 函数: 类型定义与成员区 / controlTextDidChange(_:) / refreshLogPresentation(scrollMode:)
// 作用: 修改前只有 searchQuery 和 matchRanges，没有当前命中索引，也没有前后跳转动作
private var logText: String = ""
private var searchQuery: String = ""
private var matchRanges: [NSRange] = []

private enum LogScrollMode {
    case scrollToEnd
    case preservePosition
    case scrollToFirstMatch
}

func controlTextDidChange(_ obj: Notification) {
    guard obj.object as AnyObject? === searchField else { return }
    searchQuery = searchField.stringValue
    let scrollMode: LogScrollMode = searchQuery.isEmpty ? .scrollToEnd : .scrollToFirstMatch
    refreshLogPresentation(scrollMode: scrollMode)
}

private func refreshLogPresentation(scrollMode: LogScrollMode) {
    matchRanges = matchRanges(in: logText, query: searchQuery)
    // ... 全量高亮 ...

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

### 修改后

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorSearchablePreviewPanelBase_macOS.swift
// 函数: 类型定义与成员区 / controlTextDidChange(_:) / onSearchNavigationClicked(_:) / moveToPreviousMatch() / moveToNextMatch()
// 作用: 修改后引入当前命中索引，并通过 segmented control 驱动前后导航
private var logText: String = ""
private var searchQuery: String = ""
private var matchRanges: [NSRange] = []
private var activeMatchIndex: Int? = nil

private enum LogScrollMode {
    case scrollToEnd
    case preservePosition
    case scrollToActiveMatch
}

func controlTextDidChange(_ obj: Notification) {
    guard obj.object as AnyObject? === searchField else { return }
    searchQuery = searchField.stringValue
    activeMatchIndex = searchQuery.isEmpty ? nil : 0
    let scrollMode: LogScrollMode = searchQuery.isEmpty ? .scrollToEnd : .scrollToActiveMatch
    refreshLogPresentation(scrollMode: scrollMode)
}

@objc private func onSearchNavigationClicked(_ sender: NSSegmentedControl) {
    defer { sender.selectedSegment = -1 }

    switch sender.selectedSegment {
    case 0:
        moveToPreviousMatch()
    case 1:
        moveToNextMatch()
    default:
        break
    }
}

private func moveToPreviousMatch() {
    guard let activeMatchIndex, activeMatchIndex > 0 else { return }
    self.activeMatchIndex = activeMatchIndex - 1
    refreshLogPresentation(scrollMode: .scrollToActiveMatch)
}

private func moveToNextMatch() {
    guard let activeMatchIndex,
          activeMatchIndex < (matchRanges.count - 1) else { return }
    self.activeMatchIndex = activeMatchIndex + 1
    refreshLogPresentation(scrollMode: .scrollToActiveMatch)
}
```

### 说明

这一步让搜索状态从“只有命中集合”变成“命中集合 + 当前游标”。后续不管是继续做阶段2的稳定化，还是阶段C把状态机抽成 helper，都会以这个模型为基础。

## 修改3：从“总数显示”升级成“当前 / 总数”，并给当前命中单独高亮

### 修改前

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorSearchablePreviewPanelBase_macOS.swift
// 函数: refreshLogPresentation(scrollMode:) / searchHighlightAttributes() / updateMatchCountLabel()
// 作用: 修改前所有命中只有统一的黄色高亮，右侧标签只显示总匹配数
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
}

private func searchHighlightAttributes() -> [NSAttributedString.Key: Any] {
    [
        .backgroundColor: NSColor.systemYellow.withAlphaComponent(0.35),
    ]
}

private func updateMatchCountLabel() {
    let count = matchRanges.count
    matchCountLabel.stringValue = count == 1 ? "1 match" : "\(count) matches"
}
```

### 修改后

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorSearchablePreviewPanelBase_macOS.swift
// 函数: refreshLogPresentation(scrollMode:) / activeMatchHighlightAttributes() / updateSearchNavigationUI()
// 作用: 修改后在全量命中高亮之外，对当前命中叠加更强高亮，并把右侧标签升级为“当前 / 总数”
private func refreshLogPresentation(scrollMode: LogScrollMode) {
    let attributed = NSMutableAttributedString(
        string: logText,
        attributes: baseLogAttributes()
    )
    matchRanges = matchRanges(in: logText, query: searchQuery)
    normalizeActiveMatchIndex()
    for range in matchRanges {
        attributed.addAttributes(searchHighlightAttributes(), range: range)
    }
    if let activeRange = currentMatchRange() {
        attributed.addAttributes(activeMatchHighlightAttributes(), range: activeRange)
    }

    if let textStorage = textView.textStorage {
        textStorage.setAttributedString(attributed)
    } else {
        textView.string = logText
    }
    updateSearchNavigationUI()
}

private func activeMatchHighlightAttributes() -> [NSAttributedString.Key: Any] {
    [
        .backgroundColor: NSColor.systemOrange.withAlphaComponent(0.55),
    ]
}

private func updateSearchNavigationUI() {
    let count = matchRanges.count
    if count > 0, let activeMatchIndex {
        matchCountLabel.stringValue = "\(activeMatchIndex + 1) / \(count)"
    } else {
        matchCountLabel.stringValue = count == 1 ? "1 match" : "\(count) matches"
    }

    let hasMatches = count > 0
    let active = activeMatchIndex ?? 0
    searchNavigationControl.setEnabled(hasMatches && active > 0, forSegment: 0)
    searchNavigationControl.setEnabled(hasMatches && active < (count - 1), forSegment: 1)
}
```

### 说明

这一步把“当前命中”从纯内部状态变成了可见反馈：

1. 文案能告诉用户现在停在第几个结果。
2. 按钮能告诉用户是否还能继续前后导航。
3. 视觉上能明确区分“所有命中”和“当前命中”。

## 修改4：补齐当前命中归一化与滚动辅助方法

### 修改前

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorSearchablePreviewPanelBase_macOS.swift
// 函数: N/A（修改前不存在）
// 作用: 修改前没有当前命中的归一化、取当前 range、滚动到当前命中等辅助方法
// 该部分在修改前不存在。
```

### 修改后

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorSearchablePreviewPanelBase_macOS.swift
// 函数: normalizeActiveMatchIndex() / currentMatchRange() / scrollToActiveMatch()
// 作用: 修改后为当前命中增加边界保护、range 读取和滚动辅助，保证 Prev / Next 导航稳定工作
private func normalizeActiveMatchIndex() {
    guard !matchRanges.isEmpty else {
        activeMatchIndex = nil
        return
    }

    if let activeMatchIndex {
        self.activeMatchIndex = min(max(activeMatchIndex, 0), matchRanges.count - 1)
    } else if !searchQuery.isEmpty {
        activeMatchIndex = 0
    }
}

private func currentMatchRange() -> NSRange? {
    guard let activeMatchIndex,
          matchRanges.indices.contains(activeMatchIndex) else {
        return nil
    }
    return matchRanges[activeMatchIndex]
}

private func scrollToActiveMatch() {
    if let activeRange = currentMatchRange() {
        textView.scrollRangeToVisible(activeRange)
    }
}
```

### 说明

这几个辅助方法虽然不长，但它们把“导航状态”和“文本滚动”之间的耦合点明确了，后续阶段2要做更稳的 live-log 保持策略，阶段C要把状态机抽成 helper，也都会以这一层为切入点。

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
# 作用: 对全仓库 Swift 文件做 typecheck，确认这次导航增强没有引入新的静态错误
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

- 本次改动文件没有新增 `lint` 问题。
- 全量 `swiftc -typecheck` 没有新增本轮导航改动相关的错误。
- 静态检查仍然停在仓库里已有的 `GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift` 旧错误上，与这次日志导航增强无关。

## 阶段1结论

这次阶段1完成后，`GLB / FBX` 共享的日志基类已经从“可搜索”升级为“可搜索且可导航”：

1. 搜索行新增 `Prev / Next` 分段控件。
2. 搜索结果现在有 `activeMatchIndex`。
3. 右侧反馈从总数升级为 `当前 / 总数`。
4. 当前命中获得单独的高亮和滚动定位能力。

也就是说，`方案B` 的第一段目标已经落地，接下来就可以继续做 `阶段2`：把 `query change / live log append / navigation click` 三条路径的当前命中保持策略进一步稳定下来。
