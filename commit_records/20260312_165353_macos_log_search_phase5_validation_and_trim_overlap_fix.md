# 20260312_165353_macos_log_search_phase5_validation_and_trim_overlap_fix

## 背景

这次记录对应 `日志导航 B -> C` 方案里的 `阶段5`。

按原计划，`阶段5` 应该主要做验证与回归；但在实际验证过程中，暴露出了一个此前未覆盖到的根因问题：

- 当日志发生“头部裁剪 + 尾部追加”时
- 如果匹配词在多行里重复出现，且每个匹配的 `NSRange.length` 都一样
- 旧算法只按“范围长度 + 位置偏移”去对齐旧后缀和新前缀
- 就会把几何上等价、但语义不同的命中序列错误地视为同一批 surviving matches

所以这次阶段5不是纯验证，而是“验证发现问题 -> 修复根因 -> 重新验证通过”。

## 时间戳来源

```bash
# 文件路径: system date
# 函数: shell command
# 作用: 生成本次 commit record 的时间戳前缀
date +"%Y%m%d_%H%M%S"
#
# 输出:
# 20260312_165353
```

## 阶段5改动范围

```bash
# 文件路径: git status
# 函数: shell command
# 作用: 说明阶段5真正发生代码变更的文件范围
git status --short
#
# 输出:
#  M GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorLogSearchNavigator_macOS.swift
```

涉及文件：

- `GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorLogSearchNavigator_macOS.swift`

## 验证先暴露出来的问题

### 复现场景

```swift
// 文件路径: /tmp/motion_log_nav_phase5.swift
// 函数: Runner.main()
// 作用: 复现“日志头部裁剪后，当前命中从 3 / 4 漂移成错误位置”的阶段5验证场景
let nav = MotionEditorLogSearchNavigator_macOS(
    text: "A hit\nB hit\nC hit\nD hit",
    query: "hit"
)
_ = nav.moveNext()
_ = nav.moveNext()
print(nav.countText) // 期望此时是 3 / 4

nav.setText("C hit\nD hit\nE hit", preserveActiveMatch: true)
print(nav.countText)

// 修改前实际结果: 2 / 3
// 修改后实际结果: 1 / 3
```

### 修改前的验证输出

```bash
# 文件路径: /tmp/motion_log_nav_phase5.swift + GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorLogSearchNavigator_macOS.swift
# 函数: Runner.main() / remapActiveMatchIndexAfterLogUpdate(...)
# 作用: 阶段5第一次执行 helper 行为验证时，真实暴露出头部裁剪后的 active 命中漂移问题
# 输出节选:
# PASS: 移动到第三个命中
# FAIL: 头部裁剪后 active 命中重定位到存活后的对应位置
```

### 问题本质

旧逻辑的问题不在于“有没有做重定位”，而在于“重定位依据太弱”：

1. 旧算法只拿 `oldMatchRanges` / `newMatchRanges` 比较
2. 只看 `length` 是否一致、`location + delta` 是否能对齐
3. 如果匹配词都一样，比如都叫 `hit`
4. 那么 `B/C/D` 和 `C/D/E` 这种语义不同的序列，也可能在几何上成立

于是算法会把“应该被裁掉的前缀命中”误认为还活着，最终把当前命中漂到错误位置。

## 修改1：`setText(_:)` 传入旧文本和新文本，为重定位提供真实文本上下文

### 修改前

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorLogSearchNavigator_macOS.swift
// 函数: setText(_:, preserveActiveMatch:)
// 作用: 修改前只把旧的 matchRanges 和 active index 传给重定位函数，缺少 old/new text 上下文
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
```

### 修改后

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorLogSearchNavigator_macOS.swift
// 函数: setText(_:, preserveActiveMatch:)
// 作用: 修改后显式保留 oldText，并把 old/new text 一起传给重定位函数，让算法能按真实文本重叠来推断 surviving region
func setText(_ text: String, preserveActiveMatch: Bool = true) {
    let oldText = self.text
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
            oldText: oldText,
            oldMatchRanges: oldMatchRanges,
            oldActiveMatchIndex: oldActiveMatchIndex,
            newText: text,
            newMatchRanges: matchRanges
        )
    }
    clampAfterTextChange()
}
```

### 说明

这是阶段5修复的第一步：不给重定位函数“猜”，而是把它真正需要的 `oldText/newText` 明确传进去。

## 修改2：重定位算法从“几何重叠”升级为“真实文本重叠”

### 修改前

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorLogSearchNavigator_macOS.swift
// 函数: remapActiveMatchIndexAfterLogUpdate(...) / removedPrefixMatchCountAfterLogUpdate(...)
// 作用: 修改前只根据 range 的长度和位移关系去推断 removedPrefixMatchCount，遇到重复匹配词时会误判 surviving matches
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

### 修改后

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorLogSearchNavigator_macOS.swift
// 函数: remapActiveMatchIndexAfterLogUpdate(...) / removedPrefixMatchCountAfterLogUpdate(...) / removedPrefixUTF16LengthAfterLogUpdate(...)
// 作用: 修改后先比较 old suffix 与 new prefix 的真实文本重叠，再把 removedPrefixUTF16Length 换算成 removedPrefixMatchCount
private static func remapActiveMatchIndexAfterLogUpdate(
    oldText: String,
    oldMatchRanges: [NSRange],
    oldActiveMatchIndex: Int?,
    newText: String,
    newMatchRanges: [NSRange]
) -> Int? {
    guard !newMatchRanges.isEmpty else { return nil }
    guard let oldActiveMatchIndex,
          oldMatchRanges.indices.contains(oldActiveMatchIndex) else {
        return nil
    }
    guard let removedPrefixMatchCount = removedPrefixMatchCountAfterLogUpdate(
        oldText: oldText,
        oldMatchRanges: oldMatchRanges,
        newText: newText,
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
    oldText: String,
    oldMatchRanges: [NSRange],
    newText: String,
    newMatchRanges: [NSRange]
) -> Int? {
    guard !oldMatchRanges.isEmpty else { return 0 }
    guard let removedPrefixUTF16Length = removedPrefixUTF16LengthAfterLogUpdate(
        oldText: oldText,
        newText: newText
    ) else {
        return nil
    }

    let removedPrefixMatchCount = oldMatchRanges.prefix {
        $0.location < removedPrefixUTF16Length
    }.count
    guard removedPrefixMatchCount <= newMatchRanges.count else {
        return nil
    }
    return removedPrefixMatchCount
}

private static func removedPrefixUTF16LengthAfterLogUpdate(
    oldText: String,
    newText: String
) -> Int? {
    let oldNSString = oldText as NSString
    let newNSString = newText as NSString
    let oldLength = oldNSString.length
    let newLength = newNSString.length
    let maxOverlapLength = min(oldLength, newLength)

    for overlapLength in stride(from: maxOverlapLength, through: 1, by: -1) {
        let oldRange = NSRange(location: oldLength - overlapLength, length: overlapLength)
        let newRange = NSRange(location: 0, length: overlapLength)
        if oldNSString.substring(with: oldRange) == newNSString.substring(with: newRange) {
            return oldLength - overlapLength
        }
    }

    if oldLength == 0 {
        return 0
    }
    return nil
}
```

### 说明

新的判断链路是：

1. 先找出 `oldText` 的最长后缀与 `newText` 的最长前缀重叠
2. 用它推出旧日志被裁掉了多少个 UTF16 单元
3. 再看有多少旧命中落在这个被裁掉的前缀里
4. 最后据此把旧的 `activeMatchIndex` 映射到新的命中集合

这样就不再依赖“命中词是不是都长得一样”，而是依赖“真实 surviving text 是什么”。

## 修改3：阶段5验证与回归结果

### `GLB` / `FBX` 继续共享同一套日志导航壳层

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorGlbPanelView_macOS.swift
// 函数: init(tools:)
// 作用: 验证 GLB 面板仍然直接继承公共日志基类，阶段5没有破坏共享接入方式
final class MotionEditorGlbPanelView_macOS: MotionEditorSearchablePreviewPanelBase_macOS {
    init(tools: MotionEditorToolState) {
        super.init(tools: tools, previewSource: .glb)
        installCommonUI(
            title: "GLB",
            initialStatusText: "GLB character overview."
        )
    }
}
```

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorFbxImportPanelView_macOS.swift
// 函数: init(tools:)
// 作用: 验证 FBX 面板仍然直接继承公共日志基类，阶段5没有把导航能力分叉到子类里
final class MotionEditorFbxImportPanelView_macOS: MotionEditorSearchablePreviewPanelBase_macOS {
    init(tools: MotionEditorToolState) {
        super.init(tools: tools, previewSource: .fbx)
        configureControls()
        installCommonUI(
            title: "FBX Import",
            actionButtonPrefixViews: [
                makeActionButton(title: "Run (2A.fbx)", action: #selector(onRunClicked))
            ],
            contentViewsBeforeStatus: [
                makeScaleRow(),
                makeToggleStack(),
                makeDisplayHintLabel(),
            ]
        )
    }
}
```

### 修改后的 helper 行为验证输出

```bash
# 文件路径: /tmp/motion_log_nav_phase5.swift + GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorLogSearchNavigator_macOS.swift
# 函数: Runner.main() / MotionEditorLogSearchNavigator_macOS
# 作用: 阶段5修复后重跑 helper 状态机验证，覆盖无匹配、首尾边界、query change、日志追加、头部裁剪、日志清空等路径
# 输出:
# PASS: 无匹配时 countText 为 0 matches
# PASS: 无匹配时 Prev 禁用
# PASS: 无匹配时 Next 禁用
# PASS: query change 后默认定位到第一个命中
# PASS: 首命中时 Prev 禁用
# PASS: 首命中时 Next 可用
# PASS: 中间命中可前进
# PASS: 前进后 countText 更新到 2 / 3
# PASS: 可前进到最后一个命中
# PASS: 末命中时 countText 更新到 3 / 3
# PASS: 末命中时 Next 禁用
# PASS: 末命中继续 Next 不移动
# PASS: 末命中时 Prev 可回退
# PASS: 回退后 countText 回到 2 / 3
# PASS: 初始化 query 时命中第一个 bar
# PASS: 移动到第二个 bar
# PASS: 日志追加后保留当前命中语义
# PASS: 移动到第三个命中
# PASS: 头部裁剪后 active 命中重定位到存活后的对应位置
# PASS: 裁剪后首命中 Prev 禁用
# PASS: 裁剪后仍可继续向后导航
# PASS: 初始 alpha 查询命中两个结果
# PASS: query change 后重置到新结果的第一个命中
# PASS: 单命中时两个方向都禁用
# PASS: 日志清空后 countText 归零
# PASS: 日志清空后 activeRange 清空
# ALL_HELPER_CHECKS_PASSED
```

### Lint

```bash
# 文件路径: GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorSearchablePreviewPanelBase_macOS.swift / GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorLogSearchNavigator_macOS.swift
# 函数: ReadLints
# 作用: 检查阶段5修复后相关文件是否引入新的 IDE 诊断问题
# 结果:
# No linter errors found.
```

### Swift 静态检查

```bash
# 文件路径: xcrun swiftc
# 函数: shell command
# 作用: 对全仓库 Swift 文件执行 typecheck，确认阶段5修复没有引入新的静态错误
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

- 阶段5修复没有引入新的 `lint` 问题。
- 全量 `swiftc -typecheck` 没有新增本轮相关错误。
- 静态检查仍然只停在仓库里既有的 `GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift` 旧错误上。

## 阶段5结论

阶段5最终完成的不是单纯“验收”，而是：

1. 对 `GLB/FBX` 共享日志导航路径做了结构验证。
2. 对 helper 状态机做了执行级验证。
3. 验证过程中发现了“头部裁剪 + 重复命中词”下的 active 命中漂移。
4. 在 `MotionEditorLogSearchNavigator_macOS.swift` 中从根因上修复了重定位算法。
5. 重新验证后，相关场景全部通过。

到这里，`日志导航 B -> C` 这条分阶段计划已经从“实现”推进到了“验证发现问题并修正”的闭环状态。
