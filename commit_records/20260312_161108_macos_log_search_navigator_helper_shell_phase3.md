# 20260312_161108_macos_log_search_navigator_helper_shell_phase3

## 背景

这次记录对应 `日志导航 B -> C` 方案里的 `阶段3`。

这一阶段的目标不是继续加 UI，而是先把搜索导航的“状态机壳层”从日志基类旁边立起来，为后面的 `阶段4` 迁移做准备。

按计划，这一步要满足两个边界：

1. 新增 `MotionEditorLogSearchNavigator_macOS.swift`
2. helper 只做 `Foundation` 级别的状态与算法，不接管 `NSTextView`、滚动、高亮和 `ToolState` 绑定

## 时间戳来源

```bash
# 文件路径: system date
# 函数: shell command
# 作用: 生成本次 commit record 的时间戳前缀
date +"%Y%m%d_%H%M%S"
#
# 输出:
# 20260312_161108
```

## 阶段3改动范围

```bash
# 文件路径: git status
# 函数: shell command
# 作用: 说明阶段3工作区实际只新增了 helper 文件，没有并发修改 UI 基类或工程配置文件
git status --short
#
# 输出:
# ?? GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorLogSearchNavigator_macOS.swift
```

涉及文件：

- `GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorLogSearchNavigator_macOS.swift`

## 修改前

阶段3之前，这个 helper 文件还不存在，搜索导航状态仍然只存在于日志基类内部。

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorLogSearchNavigator_macOS.swift
// 函数: N/A（修改前不存在）
// 作用: 阶段3之前还没有独立的搜索导航 helper，后续要迁移的状态机壳层尚未建立
// 该文件在修改前不存在。
```

## 修改1：新增 helper 壳层与 `Snapshot`

### 修改后

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorLogSearchNavigator_macOS.swift
// 函数: MotionEditorLogSearchNavigator_macOS / Snapshot
// 作用: 新增独立 helper，先把状态快照、当前命中范围、计数文案和前后跳可用性收口到一个纯 Foundation 类型中
#if os(macOS)
import Foundation

final class MotionEditorLogSearchNavigator_macOS {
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
    // ... 后续是状态字段、API 和纯算法 ...
}
#endif
```

### 说明

这里先把“状态长什么样、UI 将来应该读什么”定清楚。`Snapshot` 的作用就是给 `阶段4` 做准备，让基类未来可以只拿快照做渲染，而不用继续自己维护一堆分散状态。

## 修改2：新增核心状态字段与只读视图

### 修改后

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorLogSearchNavigator_macOS.swift
// 函数: snapshot / activeRange / countText / canMovePrevious / canMoveNext
// 作用: 把 text、query、matchRanges、activeMatchIndex 收成 helper 内部状态，并通过只读属性暴露给上层 UI
private(set) var text: String
private(set) var query: String
private(set) var matchRanges: [NSRange]
private(set) var activeMatchIndex: Int?

var snapshot: Snapshot {
    Snapshot(
        text: text,
        query: query,
        matchRanges: matchRanges,
        activeMatchIndex: activeMatchIndex
    )
}

var activeRange: NSRange? { snapshot.activeRange }
var countText: String { snapshot.countText }
var canMovePrevious: Bool { snapshot.canMovePrevious }
var canMoveNext: Bool { snapshot.canMoveNext }
```

### 说明

这一层的关键点是“状态只在 helper 内部可写，对外只读”。这样 `阶段4` 把基类接过去以后，UI 层只需要读 `snapshot` 和派发事件，不需要再碰内部状态机细节。

## 修改3：新增 `setText` / `setQuery` / `clampAfterTextChange`

### 修改后

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorLogSearchNavigator_macOS.swift
// 函数: init(text:query:) / setText(_:preserveActiveMatch:) / setQuery(_:) / clampAfterTextChange()
// 作用: 定义阶段4真正接线时会用到的三类入口：初始化、日志更新、搜索词变化
init(text: String = "", query: String = "") {
    self.text = text
    self.query = query
    self.matchRanges = Self.matchRanges(in: text, query: query)
    self.activeMatchIndex = query.isEmpty ? nil : 0
    clampAfterTextChange()
}

func setText(_ text: String, preserveActiveMatch: Bool = true) {
    let oldMatchRanges = matchRanges
    let oldActiveMatchIndex = activeMatchIndex

    self.text = text
    matchRanges = Self.matchRanges(in: text, query: query)

    guard !query.isEmpty else {
        activeMatchIndex = nil
        return
    }

    if preserveActiveMatch {
        activeMatchIndex = Self.remapActiveMatchIndexAfterLogUpdate(
            oldMatchRanges: oldMatchRanges,
            oldActiveMatchIndex: oldActiveMatchIndex,
            newMatchRanges: matchRanges
        )
    }
    clampAfterTextChange()
}

func setQuery(_ query: String) {
    self.query = query
    matchRanges = Self.matchRanges(in: text, query: query)
    activeMatchIndex = query.isEmpty ? nil : 0
    clampAfterTextChange()
}

func clampAfterTextChange() {
    guard !matchRanges.isEmpty else {
        activeMatchIndex = nil
        return
    }

    if let activeMatchIndex {
        self.activeMatchIndex = min(max(activeMatchIndex, 0), matchRanges.count - 1)
    } else if !query.isEmpty {
        activeMatchIndex = 0
    }
}
```

### 说明

这一步先把 `query change` 和 `live log append` 两条入口都在 helper 里定义好，但基类还没有切换到这些 API，所以阶段3本身不改变现有 UI 行为。

## 修改4：新增 `movePrevious` / `moveNext`

### 修改后

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorLogSearchNavigator_macOS.swift
// 函数: movePrevious() / moveNext()
// 作用: 在 helper 中定义 prev/next 状态推进规则，后续基类只需要转发按钮事件
@discardableResult
func movePrevious() -> Bool {
    guard let activeMatchIndex, activeMatchIndex > 0 else { return false }
    self.activeMatchIndex = activeMatchIndex - 1
    return true
}

@discardableResult
func moveNext() -> Bool {
    guard let activeMatchIndex,
          activeMatchIndex < (matchRanges.count - 1) else { return false }
    self.activeMatchIndex = activeMatchIndex + 1
    return true
}
```

### 说明

这里返回 `Bool`，是为了让上层 UI 在 `阶段4` 接线时可以直接知道这次按钮点击是否真的移动了当前命中。

## 修改5：新增纯匹配算法与 live log 重定位算法

### 修改后

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorLogSearchNavigator_macOS.swift
// 函数: matchRanges(in:query:) / remapActiveMatchIndexAfterLogUpdate(...) / removedPrefixMatchCountAfterLogUpdate(...)
// 作用: 把匹配计算、当前命中重定位和头部裁剪后的索引映射逻辑预先封装进 helper，为阶段4迁移做准备
private static func matchRanges(in text: String, query: String) -> [NSRange] {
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

private static func remapActiveMatchIndexAfterLogUpdate(
    oldMatchRanges: [NSRange],
    oldActiveMatchIndex: Int?,
    newMatchRanges: [NSRange]
) -> Int? {
    guard !newMatchRanges.isEmpty else { return nil }
    guard let oldActiveMatchIndex,
          oldMatchRanges.indices.contains(oldActiveMatchIndex) else {
        return nil
    }
    guard let removedPrefixMatchCount = removedPrefixMatchCountAfterLogUpdate(
        oldMatchRanges: oldMatchRanges,
        newMatchRanges: newMatchRanges
    ) else {
        return min(max(oldActiveMatchIndex, 0), newMatchRanges.count - 1)
    }

    if oldActiveMatchIndex < removedPrefixMatchCount {
        return 0
    }

    let remappedIndex = oldActiveMatchIndex - removedPrefixMatchCount
    if newMatchRanges.indices.contains(remappedIndex) {
        return remappedIndex
    }
    return min(max(remappedIndex, 0), newMatchRanges.count - 1)
}

private static func removedPrefixMatchCountAfterLogUpdate(
    oldMatchRanges: [NSRange],
    newMatchRanges: [NSRange]
) -> Int? {
    guard !oldMatchRanges.isEmpty else { return 0 }
    // ... 继续通过旧后缀与新前缀的重叠关系推导 removedPrefixMatchCount ...
    return bestRemovedCount
}
```

### 说明

这部分算法并不是阶段3新发明的交互，而是把阶段2已经验证过的稳定化语义先复制进 helper。这样阶段4迁移时，不需要一边重构、一边重新设计行为规则。

## 工程接入边界

阶段3只新增了 Swift 文件，没有改 `GameEngine_Ver_1.xcodeproj/project.pbxproj`。原因不是漏改，而是当前工程根组本身就是文件系统同步组。

```text
// 文件路径: GameEngine_Ver_1.xcodeproj/project.pbxproj
// 函数: N/A（工程根组定义）
// 作用: 说明工程使用 PBXFileSystemSynchronizedRootGroup，因此新增源文件无需手工补 PBXFileReference
/* Begin PBXFileSystemSynchronizedRootGroup section */
		281D262A2F0E0B9E000E0BBB /* GameEngine_Ver_1 */ = {
			isa = PBXFileSystemSynchronizedRootGroup;
			path = GameEngine_Ver_1;
			sourceTree = "<group>";
		};
/* End PBXFileSystemSynchronizedRootGroup section */
```

## 阶段3后的真实状态

这一轮最重要的“修改后”事实有两个：

1. `MotionEditorLogSearchNavigator_macOS` 已经存在，后续要迁移的状态和算法已经有了承载点。
2. `MotionEditorSearchablePreviewPanelBase_macOS.swift` 还没有正式接入它，所以 `FBX/GLB` 现有搜索导航行为在阶段3不会变化。

也就是说，阶段3完成的是“立边界”，不是“切行为”。

## 验证

### Lint

```bash
# 文件路径: GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorLogSearchNavigator_macOS.swift
# 函数: ReadLints
# 作用: 检查新 helper 文件是否引入新的 IDE 诊断问题
# 结果:
# No linter errors found.
```

### Swift 静态检查

```bash
# 文件路径: xcrun swiftc
# 函数: shell command
# 作用: 对全仓库 Swift 文件执行 typecheck，确认阶段3新增 helper 没有带来新的静态错误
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

- 新增 helper 文件没有带来新的 `lint` 问题。
- 全量 `swiftc -typecheck` 没有新增与阶段3相关的静态错误。
- 静态检查仍然只停在仓库里已有的 `GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift` 旧错误上。

## 阶段3结论

阶段3完成后，`方案C` 的 helper 外壳已经立起来了，下一步就可以进入 `阶段4`：

- 把 `matchRanges(in:query:)`
- 当前命中归一化
- `movePrevious()` / `moveNext()`
- `countText`
- live log append 的命中重定位

这些逻辑从 `MotionEditorSearchablePreviewPanelBase_macOS.swift` 真正迁到 helper，让基类只保留 UI 渲染与副作用。
