# 20260312_163309_macos_log_search_navigator_logic_migration_phase4

## 背景

这次记录对应 `日志导航 B -> C` 方案里的 `阶段4`。

`阶段3` 已经把 `MotionEditorLogSearchNavigator_macOS.swift` 这个 helper 外壳立起来了，但当时 `MotionEditorSearchablePreviewPanelBase_macOS.swift` 还没有真正接过去，搜索状态、匹配算法、当前命中归一化和 live log append 的重定位逻辑仍然留在基类里。

所以这次 `阶段4` 的核心不是“新增功能”，而是把现有搜索导航逻辑真正迁移到 helper，让基类只保留：

1. `NSSearchField` / `NSSegmentedControl` / `NSTextView` 这些 UI
2. 高亮渲染
3. 滚动副作用
4. `ToolState` observer 绑定

## 时间戳来源

```bash
# 文件路径: system date
# 函数: shell command
# 作用: 生成本次 commit record 的时间戳前缀
date +"%Y%m%d_%H%M%S"
#
# 输出:
# 20260312_163309
```

## 阶段4改动范围

```bash
# 文件路径: git status
# 函数: shell command
# 作用: 说明阶段4实际改动集中在 helper 与基类两个文件
git status --short
#
# 输出:
#  M GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorLogSearchNavigator_macOS.swift
#  M GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorSearchablePreviewPanelBase_macOS.swift
```

涉及文件：

- `GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorLogSearchNavigator_macOS.swift`
- `GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorSearchablePreviewPanelBase_macOS.swift`

## 修改1：helper 补齐 UI 读取视图

这一部分是为了让基类在迁移后只读 helper 的快照和只读属性，不再自己拼滚动目标或判断搜索是否激活。

### 修改前

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorLogSearchNavigator_macOS.swift
// 函数: Snapshot / activeRange / countText / canMovePrevious / canMoveNext
// 作用: 修改前 helper 已有基础状态快照，但还没有给 UI 层直接消费的 preferredScrollRange / isSearchActive
struct Snapshot {
    let text: String
    let query: String
    let matchRanges: [NSRange]
    let activeMatchIndex: Int?

    var activeRange: NSRange? {
        guard let activeMatchIndex,
              matchRanges.indices.contains(activeMatchIndex) else {
            return nil
        }
        return matchRanges[activeMatchIndex]
    }

    var countText: String {
        let count = matchRanges.count
        if count > 0, let activeMatchIndex {
            return "\(activeMatchIndex + 1) / \(count)"
        }
        return count == 1 ? "1 match" : "\(count) matches"
    }

    var canMovePrevious: Bool {
        guard let activeMatchIndex else { return false }
        return activeMatchIndex > 0
    }

    var canMoveNext: Bool {
        guard let activeMatchIndex else { return false }
        return activeMatchIndex < (matchRanges.count - 1)
    }
}

var activeRange: NSRange? { snapshot.activeRange }
var countText: String { snapshot.countText }
var canMovePrevious: Bool { snapshot.canMovePrevious }
var canMoveNext: Bool { snapshot.canMoveNext }
```

### 修改后

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorLogSearchNavigator_macOS.swift
// 函数: Snapshot / preferredScrollRange / isSearchActive
// 作用: 修改后 helper 直接向 UI 提供推荐滚动目标和“搜索是否激活”的只读视图，基类无需再自己推断
struct Snapshot {
    let text: String
    let query: String
    let matchRanges: [NSRange]
    let activeMatchIndex: Int?

    var activeRange: NSRange? {
        guard let activeMatchIndex,
              matchRanges.indices.contains(activeMatchIndex) else {
            return nil
        }
        return matchRanges[activeMatchIndex]
    }

    var countText: String {
        let count = matchRanges.count
        if count > 0, let activeMatchIndex {
            return "\(activeMatchIndex + 1) / \(count)"
        }
        return count == 1 ? "1 match" : "\(count) matches"
    }

    var canMovePrevious: Bool {
        guard let activeMatchIndex else { return false }
        return activeMatchIndex > 0
    }

    var canMoveNext: Bool {
        guard let activeMatchIndex else { return false }
        return activeMatchIndex < (matchRanges.count - 1)
    }

    var preferredScrollRange: NSRange? {
        activeRange
    }
}

var activeRange: NSRange? { snapshot.activeRange }
var countText: String { snapshot.countText }
var canMovePrevious: Bool { snapshot.canMovePrevious }
var canMoveNext: Bool { snapshot.canMoveNext }
var isSearchActive: Bool { !query.isEmpty }
```

### 说明

`阶段4` 并没有改变 helper 的状态机语义，而是把 UI 真正需要的只读接口补齐。这样基类后续只要读 `snapshot`、`preferredScrollRange` 和 `isSearchActive`，就可以把自己的判断逻辑删掉。

## 修改2：基类的搜索状态从四个字段收缩成一个 helper 真源

### 修改前

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorSearchablePreviewPanelBase_macOS.swift
// 函数: 类型成员区
// 作用: 修改前基类自己持有 logText、searchQuery、matchRanges、activeMatchIndex 四份搜索导航状态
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
private var activeMatchIndex: Int? = nil
```

### 修改后

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorSearchablePreviewPanelBase_macOS.swift
// 函数: 类型成员区
// 作用: 修改后基类把搜索导航状态收口到 searchNavigator，自己不再持有分散状态字段
private let effectView = NSVisualEffectView()
private let contentStack = NSStackView()
private let logContainerView = NSView()
private let logStackView = NSStackView()
private var meshList: [MotionEditorToolState.PreviewMeshListItem] = []
private var selectedMeshResource: RenderMeshResource? = nil
private var lastScrollWidth: CGFloat = -1
private var didInstallCommonUI = false
private var didBindSharedObservers = false
private let searchNavigator = MotionEditorLogSearchNavigator_macOS()
```

### 说明

这是阶段4最本质的结构变化。基类从“状态拥有者”退回到“UI 壳层”，`searchNavigator` 成为搜索导航的单一真源。

## 修改3：`setLogText(_:)` 从“基类内自算”改成“委托 helper”

### 修改前

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorSearchablePreviewPanelBase_macOS.swift
// 函数: setLogText(_:)
// 作用: 修改前基类自己处理旧匹配保存、新匹配计算、active index 重定位和 refresh 调用
final func setLogText(_ text: String) {
    let oldMatchRanges = matchRanges
    let oldActiveMatchIndex = activeMatchIndex
    logText = text
    if searchQuery.isEmpty {
        refreshLogPresentation(scrollMode: .scrollToEnd)
        return
    }

    let newMatchRanges = matchRanges(in: logText, query: searchQuery)
    activeMatchIndex = remapActiveMatchIndexAfterLogUpdate(
        oldMatchRanges: oldMatchRanges,
        oldActiveMatchIndex: oldActiveMatchIndex,
        newMatchRanges: newMatchRanges
    )
    refreshLogPresentation(
        scrollMode: .preservePosition,
        precomputedMatchRanges: newMatchRanges
    )
}
```

### 修改后

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorSearchablePreviewPanelBase_macOS.swift
// 函数: setLogText(_:)
// 作用: 修改后基类只把日志文本交给 helper 更新，再根据 helper 的状态决定滚动模式
final func setLogText(_ text: String) {
    searchNavigator.setText(text, preserveActiveMatch: true)
    let scrollMode: LogScrollMode = searchNavigator.isSearchActive ? .preservePosition : .scrollToEnd
    refreshLogPresentation(scrollMode: scrollMode)
}
```

### 说明

阶段2确定下来的 live log append 稳定化语义没有变，只是职责位置从基类迁到了 helper。

## 修改4：搜索框输入与 Prev / Next 点击从“直接改字段”改成“事件转发给 helper”

### 修改前

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorSearchablePreviewPanelBase_macOS.swift
// 函数: controlTextDidChange(_:) / onSearchNavigationClicked(_:)
// 作用: 修改前 query change 和 navigation click 都直接操作基类自己的搜索状态字段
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
```

### 修改后

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorSearchablePreviewPanelBase_macOS.swift
// 函数: controlTextDidChange(_:) / onSearchNavigationClicked(_:)
// 作用: 修改后基类只转发事件给 helper，再根据返回结果决定是否刷新与滚动
func controlTextDidChange(_ obj: Notification) {
    guard obj.object as AnyObject? === searchField else { return }
    searchNavigator.setQuery(searchField.stringValue)
    let scrollMode: LogScrollMode = searchNavigator.isSearchActive ? .scrollToActiveMatch : .scrollToEnd
    refreshLogPresentation(scrollMode: scrollMode)
}

@objc private func onSearchNavigationClicked(_ sender: NSSegmentedControl) {
    defer { sender.selectedSegment = -1 }

    let didMove: Bool
    switch sender.selectedSegment {
    case 0:
        didMove = searchNavigator.movePrevious()
    case 1:
        didMove = searchNavigator.moveNext()
    default:
        didMove = false
    }

    if didMove {
        refreshLogPresentation(scrollMode: .scrollToActiveMatch)
    }
}
```

### 说明

到这一步，基类已经不再“知道”如何重置 active index、如何前后跳，它只负责把 UI 事件转发给 helper。

## 修改5：`refreshLogPresentation(...)` 缩成 UI 渲染入口

### 修改前

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorSearchablePreviewPanelBase_macOS.swift
// 函数: refreshLogPresentation(scrollMode:precomputedMatchRanges:)
// 作用: 修改前这个函数既负责渲染，也负责匹配计算、active 归一化和当前命中选择
private func refreshLogPresentation(
    scrollMode: LogScrollMode,
    precomputedMatchRanges: [NSRange]? = nil
) {
    let attributed = NSMutableAttributedString(
        string: logText,
        attributes: baseLogAttributes()
    )
    matchRanges = precomputedMatchRanges ?? matchRanges(in: logText, query: searchQuery)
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

    if let container = textView.textContainer, let layoutManager = textView.layoutManager {
        layoutManager.ensureLayout(for: container)
    }

    switch scrollMode {
    case .scrollToEnd:
        textView.scrollToEndOfDocument(nil)
    case .preservePosition:
        break
    case .scrollToActiveMatch:
        scrollToActiveMatch()
    }
}
```

### 修改后

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorSearchablePreviewPanelBase_macOS.swift
// 函数: refreshLogPresentation(scrollMode:)
// 作用: 修改后这个函数只从 helper 读取 snapshot，然后负责高亮渲染、文案回写和滚动副作用
private func refreshLogPresentation(scrollMode: LogScrollMode) {
    let snapshot = searchNavigator.snapshot
    let attributed = NSMutableAttributedString(
        string: snapshot.text,
        attributes: baseLogAttributes()
    )
    for range in snapshot.matchRanges {
        attributed.addAttributes(searchHighlightAttributes(), range: range)
    }
    if let activeRange = snapshot.activeRange {
        attributed.addAttributes(activeMatchHighlightAttributes(), range: activeRange)
    }

    if let textStorage = textView.textStorage {
        textStorage.setAttributedString(attributed)
    } else {
        textView.string = snapshot.text
    }
    updateSearchNavigationUI(snapshot: snapshot)

    if let container = textView.textContainer, let layoutManager = textView.layoutManager {
        layoutManager.ensureLayout(for: container)
    }

    switch scrollMode {
    case .scrollToEnd:
        textView.scrollToEndOfDocument(nil)
    case .preservePosition:
        break
    case .scrollToActiveMatch:
        scrollToActiveMatch(range: snapshot.preferredScrollRange)
    }
}
```

### 说明

这里就是阶段4真正落地后的职责分界线：helper 负责“算”，基类负责“画”和“滚”。

## 修改6：基类删除匹配算法与状态机，只保留 UI 适配方法

### 修改前

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorSearchablePreviewPanelBase_macOS.swift
// 函数: matchRanges(in:query:) / updateSearchNavigationUI() / normalizeActiveMatchIndex() / currentMatchRange() / moveToPreviousMatch() / moveToNextMatch() / remapActiveMatchIndexAfterLogUpdate(...)
// 作用: 修改前基类自己维护所有搜索算法、边界判断与当前命中重定位逻辑
private func matchRanges(in text: String, query: String) -> [NSRange] { /* ... */ }
private func updateSearchNavigationUI() { /* ... */ }
private func normalizeActiveMatchIndex() { /* ... */ }
private func currentMatchRange() -> NSRange? { /* ... */ }
private func moveToPreviousMatch() { /* ... */ }
private func moveToNextMatch() { /* ... */ }
private func remapActiveMatchIndexAfterLogUpdate(
    oldMatchRanges: [NSRange],
    oldActiveMatchIndex: Int?,
    newMatchRanges: [NSRange]
) -> Int? { /* ... */ }
```

### 修改后

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorSearchablePreviewPanelBase_macOS.swift
// 函数: updateSearchNavigationUI(snapshot:) / scrollToActiveMatch(range:)
// 作用: 修改后基类只保留和 AppKit 控件直接相关的 UI 适配方法，算法全部交给 helper
private func updateSearchNavigationUI(snapshot: MotionEditorLogSearchNavigator_macOS.Snapshot) {
    matchCountLabel.stringValue = snapshot.countText
    searchNavigationControl.setEnabled(snapshot.canMovePrevious, forSegment: 0)
    searchNavigationControl.setEnabled(snapshot.canMoveNext, forSegment: 1)
}

private func scrollToActiveMatch(range: NSRange?) {
    if let range {
        textView.scrollRangeToVisible(range)
    }
}
```

### 说明

这一步完成后，`MotionEditorSearchablePreviewPanelBase_macOS.swift` 里已经没有搜索状态机和匹配算法残留了。

## 阶段4后的真实状态

阶段4完成后的结构可以概括成一句话：

`MotionEditorLogSearchNavigator_macOS` 是搜索导航的真源，`MotionEditorSearchablePreviewPanelBase_macOS` 只是 UI 壳层。

这意味着后续再扩展搜索导航行为时，优先动 helper，而不是继续让基类变胖。

## 验证

### Lint

```bash
# 文件路径: GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorSearchablePreviewPanelBase_macOS.swift
# 函数: ReadLints
# 作用: 检查阶段4迁移后的基类与 helper 是否引入新的 IDE 诊断问题
# 结果:
# No linter errors found.
```

### Swift 静态检查

```bash
# 文件路径: xcrun swiftc
# 函数: shell command
# 作用: 对全仓库 Swift 文件执行 typecheck，确认阶段4迁移没有引入新的静态错误
python3 - <<'PY'
from pathlib import Path
import subprocess
root = Path('/Users/shaun/Library/Mobile Documents/com~apple~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1')
files = sorted(str(p) for p in root.rglob('*.swift'))
cmd = ['xcrun', 'swiftc', '-typecheck', *files]
proc = subprocess.run(cmd, capture_output=True, text=True)
print(proc.stderr)
raise SystemExit(proc.returncode)
PY
```

结果说明：

- `MotionEditorSearchablePreviewPanelBase_macOS.swift` 与 `MotionEditorLogSearchNavigator_macOS.swift` 没有新增 `lint` 问题。
- 全量 `swiftc -typecheck` 没有新增本轮阶段4相关的错误。
- 静态检查仍然只停在仓库里已有的 `GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift` 旧错误上。

## 阶段4结论

阶段4完成后，`方案C` 的迁移目标已经实现：

1. 搜索状态与算法真正迁到了 helper。
2. 基类只负责 UI 渲染、副作用和事件转发。
3. `GLB/FBX` 面板仍然保持通过基类共享接入，不需要改子类结构。

下一步就只剩 `阶段5`：做 `GLB/FBX` 两个面板的行为一致性与边界回归验证。
