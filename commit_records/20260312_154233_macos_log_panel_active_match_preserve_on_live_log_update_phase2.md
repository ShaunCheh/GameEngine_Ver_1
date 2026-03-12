# 20260312_154233_macos_log_panel_active_match_preserve_on_live_log_update_phase2

## 背景

这次记录对应的是 `日志导航 B -> C` 方案里的 `阶段2` 实施。

上一轮阶段1已经把这些能力接进了公共日志基类：

1. `Prev / Next` 的 `NSSegmentedControl`
2. `activeMatchIndex`
3. `当前 / 总数` 匹配反馈
4. 当前命中的独立高亮

但当日志持续追加、甚至因为 `logMaxLines` 触发头部裁剪时，当前命中如果只靠旧的整数索引维持，就容易漂移到错误的匹配项上。

所以这次阶段2解决的不是“再加一个控件”，而是“在 live log update 场景下尽量保持当前命中语义稳定”。

## 时间戳来源

```bash
# 文件路径: system date
# 函数: shell command
# 作用: 生成本次 commit record 的时间戳前缀
date +"%Y%m%d_%H%M%S"
```

执行结果：`20260312_154233`

## 涉及文件

- `GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorSearchablePreviewPanelBase_macOS.swift`

## 修改前的核心问题

修改前虽然已经能做 `Prev / Next` 导航，但 `live log append` 这条路径还不够稳：

1. `setLogText(_:)` 在搜索非空时直接沿用旧的 `activeMatchIndex`
2. 日志更新后，`matchRanges` 会重新计算，但当前命中并没有尝试对齐“同一个仍然存活的匹配项”
3. 如果日志头部被裁掉，旧索引就可能漂移到新的错误命中上

也就是说，问题不在于“有没有当前索引”，而在于“当前索引能不能在日志变化后继续指向语义上同一个命中”。

## 修改1：`setLogText(_:)` 从“直接刷新”改成“先重定位当前命中，再刷新”

### 修改前

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorSearchablePreviewPanelBase_macOS.swift
// 函数: setLogText(_:)
// 作用: 修改前在搜索非空时，live log update 仍然直接刷新显示，没有为当前命中做重定位准备
final func setLogText(_ text: String) {
    logText = text
    let scrollMode: LogScrollMode = searchQuery.isEmpty ? .scrollToEnd : .preservePosition
    refreshLogPresentation(scrollMode: scrollMode)
}
```

### 修改后

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorSearchablePreviewPanelBase_macOS.swift
// 函数: setLogText(_:)
// 作用: 修改后在搜索非空时，先记录旧命中状态、预计算新命中集合、重定位 activeMatchIndex，再以 preservePosition 刷新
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

### 说明

这一步把 `live log update` 从“直接重刷”改成了“先对齐 active match，再重刷”。搜索为空时仍然保持原先的自动滚底行为；只有搜索非空时才进入这条稳定化路径。

## 修改2：`refreshLogPresentation(...)` 支持接收预计算匹配结果

### 修改前

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorSearchablePreviewPanelBase_macOS.swift
// 函数: refreshLogPresentation(scrollMode:)
// 作用: 修改前每次刷新都会在函数内部重新计算 matchRanges，无法复用 setLogText(_:) 里为 live update 预先得到的新匹配集合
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
    // ... 后续写回 textView、更新导航反馈、按 scrollMode 处理滚动 ...
}
```

### 修改后

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorSearchablePreviewPanelBase_macOS.swift
// 函数: refreshLogPresentation(scrollMode:precomputedMatchRanges:)
// 作用: 修改后允许外部传入预计算的匹配结果，避免 live update 路径重复计算并且确保 active 重定位和渲染使用同一份 matchRanges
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
    // ... 后续写回 textView、更新导航反馈、按 scrollMode 处理滚动 ...
}
```

### 说明

这一步的重点不是性能，而是一致性：`setLogText(_:)` 里刚算出来的新命中集合，不应该在渲染阶段再被重新算一遍，否则“重定位依据”和“最终显示结果”就不是同一份数据。

## 修改3：新增当前命中重定位逻辑，处理日志追加与头部裁剪

### 修改前

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorSearchablePreviewPanelBase_macOS.swift
// 函数: N/A（修改前不存在）
// 作用: 修改前没有针对 live log update 的 activeMatch 重定位逻辑
// 该部分在修改前不存在。
```

### 修改后

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorSearchablePreviewPanelBase_macOS.swift
// 函数: remapActiveMatchIndexAfterLogUpdate(...) / removedPrefixMatchCountAfterLogUpdate(...)
// 作用: 修改后通过“旧命中集合后缀”与“新命中集合前缀”的对齐关系，尽量把当前命中映射到同一个仍然存活的匹配项
private func remapActiveMatchIndexAfterLogUpdate(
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

private func removedPrefixMatchCountAfterLogUpdate(
    oldMatchRanges: [NSRange],
    newMatchRanges: [NSRange]
) -> Int? {
    guard !oldMatchRanges.isEmpty else { return 0 }

    var bestRemovedCount: Int? = nil
    var bestOverlapCount: Int = -1

    for removedCount in 0...oldMatchRanges.count {
        let overlapCount = oldMatchRanges.count - removedCount
        if overlapCount == 0 {
            if bestRemovedCount == nil {
                bestRemovedCount = removedCount
                bestOverlapCount = 0
            }
            continue
        }
        guard overlapCount <= newMatchRanges.count else { continue }

        let delta = newMatchRanges[0].location - oldMatchRanges[removedCount].location
        var isValidOverlap = true
        for offset in 0..<overlapCount {
            let oldRange = oldMatchRanges[removedCount + offset]
            let newRange = newMatchRanges[offset]
            if oldRange.length != newRange.length ||
                (oldRange.location + delta) != newRange.location {
                isValidOverlap = false
                break
            }
        }

        if isValidOverlap && overlapCount > bestOverlapCount {
            bestRemovedCount = removedCount
            bestOverlapCount = overlapCount
        }
    }

    return bestRemovedCount
}
```

### 说明

这里的核心判断是假设日志更新模式是“尾部追加 + 必要时头部裁剪”，所以旧命中集合的一个后缀，理论上应该能与新命中集合的一个前缀对齐。只要能找出被裁掉了多少个旧命中，就能把旧的 `activeMatchIndex` 映射到新的命中集合上。

## 修改4：阶段2后的行为语义

### 修改前

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorSearchablePreviewPanelBase_macOS.swift
// 函数: setLogText(_:) / moveToPreviousMatch() / moveToNextMatch()
// 作用: 修改前 query change 和 navigation click 已经可用，但 live log append 还没有“保留当前命中”的语义
// query change: 会重置到第一个命中
// navigation click: 会根据 activeMatchIndex 前后跳转
// live log append: 只是 preservePosition，不保证 active 命中语义稳定
```

### 修改后

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorSearchablePreviewPanelBase_macOS.swift
// 函数: setLogText(_:) / refreshLogPresentation(scrollMode:precomputedMatchRanges:)
// 作用: 修改后 query change / navigation click / live log append 三条路径的职责边界更明确
// query change:
// - 仍然把 activeMatchIndex 重置到第一个命中
// - 滚到当前命中
//
// navigation click:
// - 仍然只改 activeMatchIndex
// - 仍然滚到当前命中
//
// live log append:
// - 搜索为空时继续自动滚底
// - 搜索非空时先重定位 activeMatchIndex，再 preservePosition 刷新
// - 尽量保持“当前命中”语义稳定，而不是只保留旧整数索引
```

### 说明

阶段2没有新增新的 UI 控件，而是把现有交互路径稳定化。这样阶段3再引入 helper 外壳时，就不是在一个不稳定的行为基础上继续拆分。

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
# 作用: 对全仓库 Swift 文件做 typecheck，确认这次阶段2稳定化改动没有引入新的静态错误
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
- 全量 `swiftc -typecheck` 没有新增本轮阶段2改动相关的错误。
- 静态检查仍然停在仓库里已有的 `GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift` 旧错误上，与这次日志命中保持稳定化无关。

## 阶段2结论

阶段2完成后，日志导航的三条路径已经更接近稳定状态：

1. `query change` 仍然重置到第一个命中。
2. `navigation click` 仍然围绕 `activeMatchIndex` 前后跳转。
3. `live log append` 在搜索非空时不再只是“保留滚动位置”，而是会先尽量重定位当前命中。

这意味着 `方案B` 在行为层已经更完整了，接下来就可以进入 `阶段3`：先引入 helper 外壳，但暂时不改 UI 壳层。
