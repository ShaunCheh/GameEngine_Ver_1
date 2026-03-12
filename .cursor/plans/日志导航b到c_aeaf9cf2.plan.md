---
name: 日志导航B到C
overview: 先在 macOS 公共日志基类中用 `NSSegmentedControl` 完成上一个/下一个匹配导航，再把搜索导航状态和算法抽成 helper，保持 GLB/FBX 共享接入，且不扩散到 ToolState/runtime/iOS。
todos:
  - id: freeze-bc-boundary
    content: 冻结边界：导航状态留在 macOS 日志层，不改 ToolState/runtime/iOS
    status: pending
  - id: phase-b-segmented-nav
    content: 在日志基类中加入 NSSegmentedControl、activeMatchIndex 和当前/总数反馈
    status: pending
  - id: phase-b-stabilize
    content: 稳定 query change、live log append、navigation click 三条路径的滚动与命中行为
    status: pending
  - id: phase-c-helper-shell
    content: 新增 MotionEditorLogSearchNavigator_macOS 并定义纯状态导航 API
    status: pending
  - id: phase-c-migrate-logic
    content: 把匹配计算和 prev/next 状态机从基类迁到 helper，保留基类 UI 副作用
    status: pending
  - id: phase-bc-verify
    content: 验证 GLB/FBX 导航一致性、边界禁用状态和静态检查结果
    status: pending
isProject: false
---

# 方案B -> 方案C 分阶段计划

## 目标

- 先在 [GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorSearchablePreviewPanelBase_macOS.swift](GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorSearchablePreviewPanelBase_macOS.swift) 内完成 `上一个匹配 / 下一个匹配` 导航，沿用当前基类承载搜索能力的架构。
- 再把 `query / matchRanges / activeMatchIndex / prev-next 导航` 从基类抽成 helper，避免 `MotionEditorSearchablePreviewPanelBase_macOS` 继续变胖。
- 保持 [GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorGlbPanelView_macOS.swift](GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorGlbPanelView_macOS.swift) 与 [GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorFbxImportPanelView_macOS.swift](GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorFbxImportPanelView_macOS.swift) 的接入方式不变；不改 [GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolState.swift](GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolState.swift)、runtime 和 iOS。

## 当前抓手

- 现有基类已经具备 `searchField`、`matchCountLabel`、`matchRanges`、`controlTextDidChange(_:)`、`refreshLogPresentation(scrollMode:)` 这些搜索基础设施，因此 B -> C 应该围绕基类演进，而不是改共享状态层。
- `GLB` 与 `FBX` 子类当前只是通过 `installCommonUI(...)` 接入公共日志壳层，说明导航按钮仍应先加在基类里，一次覆盖两个面板。
- [GameEngine_Ver_1/MainShell/Platforms/macOS/MainShellViewController_macOS.swift](GameEngine_Ver_1/MainShell/Platforms/macOS/MainShellViewController_macOS.swift) 已缓存 `glbPanelContainer / fbxPanelContainer`，因此搜索导航状态继续留在 view/helper 本地即可，不需要提升到 `ToolState`。

## 演进关系

```mermaid
flowchart TD
    ToolState["ToolState<br/>只保留 raw log / mesh / selection"]
    BasePanel["MotionEditorSearchablePreviewPanelBase_macOS<br/>UI 壳层、ToolState 绑定、NSTextView 副作用"]
    StageB["阶段B<br/>NSSegmentedControl + activeMatchIndex<br/>状态先留在基类"]
    StageC["阶段C<br/>MotionEditorLogSearchNavigator_macOS<br/>状态机和匹配算法抽离"]
    ToolState --> BasePanel
    StageB --> BasePanel
    StageC --> BasePanel
```



## 默认交互约定

- `Prev / Next` 默认不循环：第一个命中时禁用 `Prev`，最后一个命中时禁用 `Next`。
- 匹配数从当前的总数文案升级为 `当前 / 总数`，例如 `3 / 12`；无匹配时显示 `0 matches` 或 `No matches`。
- 继续保留“全部命中高亮”，但给当前命中增加一层更强的高亮样式。
- 搜索词变化时，若有命中，则当前命中重置到第一个；无命中则清空当前索引。
- 搜索非空时，日志更新仍保持“不要自动滚到底部”；只有显式点击 `Prev / Next` 时才滚到当前命中。

## 阶段1：方案B 先在基类里把导航交互做全

- 只改 [GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorSearchablePreviewPanelBase_macOS.swift](GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorSearchablePreviewPanelBase_macOS.swift)。
- 在现有 `searchRow` 上新增一个 `.momentary` 的 `NSSegmentedControl`，而不是两个独立 `NSButton`；原因是它属于“导航动作”，不是模式切换，也比两个按钮更紧凑。
- 在基类新增 `activeMatchIndex: Int?`，让它与现有 `matchRanges` 形成“命中列表 + 当前游标”的关系。
- 新增基类方法，职责先留在这一层：`moveToPreviousMatch()`、`moveToNextMatch()`、`currentMatchRange()`、`updateSearchNavigationUI()`、`scrollToActiveMatch()`。
- 把 `matchCountLabel` 升级成“当前/总数”语义，并根据 `activeMatchIndex` 与命中边界动态更新 segmented control 的可用状态。
- 继续保持 `GLB/FBX` 子类零结构改动；它们通过基类自动获得导航按钮和行为。

## 阶段2：方案B 稳定行为，把入口路径收口

- 在基类内把三类入口路径分清：`query change`、`live log append`、`navigation click`。
- `query change`：重算 `matchRanges`，若有结果则把 `activeMatchIndex` 设为 `0`，并滚到第一个命中。
- `navigation click`：只移动 `activeMatchIndex`，然后更新高亮、`当前/总数` 文案和滚动位置。
- `live log append`：保持现有 `.preservePosition` 方向，不因为新增日志而强制滚底；同时尽量保留当前命中，而不是每次重置到第一个。
- 针对 `ToolState.logMaxLines` 可能触发的头部裁剪，导航状态不要只靠旧整数索引硬保留；应优先按旧 active range 重新定位，找不到再退化到 clamp 或清空。

## 阶段3：方案C 引入 helper 外壳，但先不改 UI 壳层

- 新增暂定文件 [GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorLogSearchNavigator_macOS.swift](GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorLogSearchNavigator_macOS.swift)。
- helper 保持 `Foundation` 级别，不接触 `NSTextView`、`NSScrollView`、`NSAttributedString` 写入，也不负责 AppKit 滚动副作用。
- helper 只负责搜索导航状态机：`text`、`query`、`matchRanges`、`activeMatchIndex`、`countText`、`activeRange`，以及 `setText(...)`、`setQuery(...)`、`moveNext()`、`movePrevious()`、`clampAfterTextChange()` 这类 API。
- 基类继续保留 `NSSearchField`、`NSSegmentedControl`、`NSTextView`、`matchCountLabel`、高亮颜色、`scrollRangeToVisible(...)` 和 `ToolState` observer 绑定。

## 阶段4：方案C 真正迁移搜索逻辑，瘦身基类

- 把 `matchRanges(in:query:)`、当前命中归一化、上一条/下一条导航、`当前/总数` 文案生成从基类迁到 helper。
- 基类的 `controlTextDidChange(_:)` 和 segmented action 只做“事件转发 -> 取 snapshot -> 渲染 UI”三步。
- `refreshLogPresentation(scrollMode:)` 缩成 UI 渲染入口：从 helper 拿到 `allRanges / activeRange / countText / preferredScrollRange`，然后由基类负责高亮和滚动。
- 若后续发现高亮构建也开始变复杂，再单独评估是否补一个无状态 builder；这一轮不建议同时把 `NSAttributedString` builder 也抽出去，避免方案C一次性扩太大。

## 阶段5：验证与回归

- 验证 `GLB` 与 `FBX` 两个面板都出现导航控件，且交互一致。
- 验证无匹配时两个 segment 禁用；首命中禁用 `Prev`；尾命中禁用 `Next`。
- 验证 query 变化、日志持续追加、日志清空三条路径下，当前命中与滚动行为都符合默认约定。
- 验证当前命中有更强视觉反馈，不会和“全部命中高亮”混在一起。
- 对 [GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorSearchablePreviewPanelBase_macOS.swift](GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorSearchablePreviewPanelBase_macOS.swift) 与新增 helper 文件跑 `ReadLints`，并用现有 `swiftc -typecheck` 路径确认没有引入新的静态错误；继续忽略仓库里既有的 `Renderer.swift` 旧错误。

## 范围外

- 不把 `searchQuery`、`activeMatchIndex` 提升到 [GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolState.swift](GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolState.swift)。
- 不改 [GameEngine_Ver_1/MainShell/Platforms/macOS/MainShellViewController_macOS.swift](GameEngine_Ver_1/MainShell/Platforms/macOS/MainShellViewController_macOS.swift) 的 panel 容器缓存逻辑。
- 不在这一轮接入 `Enter / Shift-Enter`、正则、大小写开关、循环跳转或 iOS 搜索导航。先把 `方案B` 交互做稳，再按 `方案C` 抽干净。

