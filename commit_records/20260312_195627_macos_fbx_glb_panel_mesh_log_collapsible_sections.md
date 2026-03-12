# 20260312_195627_macos_fbx_glb_panel_mesh_log_collapsible_sections

## 背景

这次记录对应的是 `FBX/GLB` 面板里 `mesh` 列表和日志区域的“可展开/收起”实施。

这轮没有走“在某个面板里临时加两个隐藏开关”的最小改法，而是按 `方案C` 处理根因：

1. 先把上下 split 容器补成真正支持 `collapse/restore` 的基础能力。
2. 再把 `FBX/GLB` 面板内部的展开态放到 `MotionEditorLayoutState`。
3. 最后在共享基类 `MotionEditorSearchablePreviewPanelBase_macOS` 上统一接入 section header 和状态同步。

这样做的结果是：

1. `FBX` 和 `GLB` 共用一套折叠 UI 逻辑。
2. `ToolState` 和 runtime 的内容数据流不需要为了布局状态被污染。
3. 以后如果别的 `macOS` 面板也要上下 section 折叠，可以继续复用这套 split 能力。

## 时间戳来源

```bash
# 文件路径: system date
# 函数: shell command
# 作用: 生成本次 commit record 的时间戳前缀
date +"%Y%m%d_%H%M%S"
```

执行结果：`20260312_195627`

## 涉及文件

- `GameEngine_Ver_1/MotionEditorApp/UI/macOS/VerticalSplitContainerView_macOS.swift`
- `GameEngine_Ver_1/MotionEditorApp/Engine/MotionEditorLayoutState.swift`
- `GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorSearchablePreviewPanelBase_macOS.swift`
- `GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorFbxImportPanelView_macOS.swift`
- `GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorGlbPanelView_macOS.swift`
- `GameEngine_Ver_1/MainShell/Platforms/macOS/MainShellViewController_macOS.swift`

## 修改前的核心问题

修改前的问题不只是“没有折叠按钮”，而是这套结构从底层就没有 pane collapse 语义：

1. `VerticalSplitContainerView_macOS` 只有 `topRatio + minTopSizePt + minBottomSizePt`，只能拖拽分割，不能真正收起任一 pane。
2. `MotionEditorLayoutState` 只保存侧栏开关和宽度，没有 `FBX/GLB` 面板内部的布局状态。
3. `MotionEditorSearchablePreviewPanelBase_macOS` 直接把 `meshScrollView` 和 `logContainerView` 作为 split 的上下内容，没有 section header，也没有折叠状态同步。
4. `FBX/GLB` 面板构造链只注入 `tools`，共享基类拿不到 `layoutState`，因此不能把布局状态正确落到宿主状态层。

## 修改1：`VerticalSplitContainerView_macOS` 从“可拖拽”升级为“可拖拽 + 可折叠”

### 修改前

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/UI/macOS/VerticalSplitContainerView_macOS.swift
// 函数: topRatio / layout() / onDividerPan(_:)
// 作用: 修改前 split 只有比例布局，没有 pane collapse/restore 语义
var minTopSizePt: CGFloat = 120
var minBottomSizePt: CGFloat = 200

// 这里只能维护展开状态下的比例，无法表达“顶部/底部已收起”。
var topRatio: CGFloat = 0.40 {
    didSet {
        topRatio = min(0.95, max(0.05, topRatio))
        if !isDraggingDivider {
            needsLayout = true
        }
    }
}

override func layout() {
    super.layout()
    // 每次布局只会把 ratio 应用到 top 高度。
    applyTopHeightFromRatioIfNeeded()
}

@objc private func onDividerPan(_ g: NSPanGestureRecognizer) {
    let avail = availableSplitHeight()
    let cur = topHeightConstraint?.constant ?? (avail * topRatio)
    let next = clampTopHeight(cur - t.y, avail: avail)
    topHeightConstraint?.constant = next
    topRatio = min(0.95, max(0.05, next / avail))
}
```

### 修改后

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/UI/macOS/VerticalSplitContainerView_macOS.swift
// 函数: applyPaneState(...) / applyTopHeightFromCurrentState() / onDividerPan(_:)
// 作用: 修改后 split 同时支持展开态比例、顶部折叠、底部折叠，以及恢复上次展开比例
var collapsedTopSizePt: CGFloat = 0 {
    didSet { invalidateSplitLayout() }
}
var collapsedBottomSizePt: CGFloat = 0 {
    didSet { invalidateSplitLayout() }
}

var topRatio: CGFloat {
    get { storedExpandedTopRatio }
    set { setExpandedTopRatio(newValue, notify: true) }
}

var onExpandedTopRatioChanged: ((CGFloat) -> Void)?

private(set) var isTopCollapsed: Bool = false
private(set) var isBottomCollapsed: Bool = false

func applyPaneState(
    topCollapsed: Bool,
    bottomCollapsed: Bool,
    expandedTopRatio: CGFloat? = nil
) {
    // 统一收口 pane 状态，避免顶部和底部同时被折叠。
    let resolved = resolvePaneCollapseState(
        topCollapsed: topCollapsed,
        bottomCollapsed: bottomCollapsed
    )
    if let expandedTopRatio {
        setExpandedTopRatio(expandedTopRatio, notify: false)
    }
    isTopCollapsed = resolved.topCollapsed
    isBottomCollapsed = resolved.bottomCollapsed
    invalidateSplitLayout()
}

private func applyTopHeightFromCurrentState() {
    let avail = availableSplitHeight()
    let nextTopHeight: CGFloat
    if isTopCollapsed {
        // 顶部收起时，只保留 header 所需高度。
        nextTopHeight = min(max(0, collapsedTopSizePt), avail)
    } else if isBottomCollapsed {
        // 底部收起时，顶部吃满剩余空间。
        let collapsedBottom = min(max(0, collapsedBottomSizePt), avail)
        nextTopHeight = max(0, avail - collapsedBottom)
    } else {
        let desired = avail * storedExpandedTopRatio
        nextTopHeight = clampTopHeight(desired, avail: avail)
    }
    topHeightConstraint?.constant = nextTopHeight
}

@objc private func onDividerPan(_ g: NSPanGestureRecognizer) {
    // 折叠态下不允许拖 divider，避免产生无意义交互。
    guard !isTopCollapsed, !isBottomCollapsed else { return }
    let avail = availableSplitHeight()
    let cur = topHeightConstraint?.constant ?? clampTopHeight(avail * storedExpandedTopRatio, avail: avail)
    let next = clampTopHeight(cur - t.y, avail: avail)
    topHeightConstraint?.constant = next
    setExpandedTopRatio(next / avail, notify: true)
}
```

### 说明

这一层处理的是根因：先让 split 容器具备可折叠 pane 的正式能力，而不是在上层 view 里靠隐藏子视图硬拼。

## 修改2：`MotionEditorLayoutState` 新增 `FBX/GLB` 面板内部布局状态

### 修改前

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/Engine/MotionEditorLayoutState.swift
// 函数: 类型定义与成员区 / setSidebarPanelWidth(_:)
// 作用: 修改前 LayoutState 只管理宿主侧栏显隐和宽度，不管理 FBX/GLB 面板内部布局
final class MotionEditorLayoutState {
    let toolbarWidth: CGFloat = 60
    let sidebarPanelDefaultWidth: CGFloat = 360
    let sidebarPanelMinWidth: CGFloat = 300
    let sidebarPanelMaxWidthRatio: CGFloat = 0.60

    private(set) var activeSidebarTool: MotionEditorSidebarTool? = nil
    private(set) var isSidebarPanelVisible: Bool = false
    private(set) var sidebarPanelWidth: CGFloat

    init() {
        self.sidebarPanelWidth = sidebarPanelDefaultWidth
    }

    func setSidebarPanelWidth(_ width: CGFloat) {
        let next = width.isFinite ? width : sidebarPanelWidth
        sidebarPanelWidth = max(sidebarPanelMinWidth, next)
    }
}
```

### 修改后

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/Engine/MotionEditorLayoutState.swift
// 函数: PreviewPanelLayoutState / getPreviewPanelLayout(source:) / setPreviewPanelLayout(_:source:)
// 作用: 修改后 LayoutState 按 preview source 保存 mesh/log 展开态和展开时的分割比例
final class MotionEditorLayoutState {
    struct PreviewPanelLayoutState: Equatable {
        var isMeshSectionExpanded: Bool
        var isLogSectionExpanded: Bool
        var expandedTopRatio: CGFloat

        static let `default` = PreviewPanelLayoutState(
            isMeshSectionExpanded: true,
            isLogSectionExpanded: true,
            expandedTopRatio: 0.40
        )
    }

    private var previewPanelLayoutBySource: [MotionEditorToolState.PreviewSource: PreviewPanelLayoutState] = [
        .glb: .default,
        .fbx: .default,
    ]

    func getPreviewPanelLayout(source: MotionEditorToolState.PreviewSource) -> PreviewPanelLayoutState {
        previewPanelLayoutBySource[source] ?? .default
    }

    func setPreviewPanelLayout(
        _ state: PreviewPanelLayoutState,
        source: MotionEditorToolState.PreviewSource
    ) {
        // 统一做清洗，避免两个 section 同时折叠，也避免 ratio 非法。
        let fallback = previewPanelLayoutBySource[source] ?? .default
        previewPanelLayoutBySource[source] = sanitizedPreviewPanelLayout(
            state,
            fallback: fallback
        )
    }
}
```

### 说明

这里明确把 `mesh/log` 展开态归为 host layout 状态，而不是继续塞进 `ToolState`。这样 `ToolState` 仍然只负责内容状态和 runtime 桥接。

## 修改3：共享基类接入 section header、折叠逻辑和状态同步

### 修改前

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorSearchablePreviewPanelBase_macOS.swift
// 函数: 成员区 / configureSplitView()
// 作用: 修改前共享基类直接把 meshScrollView 和 logContainerView 挂到 split 上，没有 header，也没有 layoutState
class MotionEditorSearchablePreviewPanelBase_macOS: NSView, NSTableViewDataSource, NSTableViewDelegate, NSTextFieldDelegate, NSSearchFieldDelegate {
    let tools: MotionEditorToolState
    let previewSource: MotionEditorToolState.PreviewSource

    let meshScrollView = NSScrollView()
    let splitView = VerticalSplitContainerView_macOS()

    private let effectView = NSVisualEffectView()
    private let contentStack = NSStackView()
    private let logContainerView = NSView()
    private let logStackView = NSStackView()

    private func configureSplitView() {
        splitView.translatesAutoresizingMaskIntoConstraints = false
        splitView.minTopSizePt = 120
        splitView.minBottomSizePt = 200
        splitView.topRatio = 0.40

        // 这里只是简单的上下内容，没有“section + header + collapsed state”结构。
        splitView.setTopContentView(meshScrollView)
        splitView.setBottomContentView(logContainerView)
    }
}
```

### 修改后

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorSearchablePreviewPanelBase_macOS.swift
// 函数: configureSectionContainers() / configureSplitView() / applyPreviewPanelLayoutState() / toggleSectionLayout(isMeshSection:)
// 作用: 修改后共享基类统一构建 mesh/log section header，并把折叠状态与 LayoutState 双向同步
class MotionEditorSearchablePreviewPanelBase_macOS: NSView, NSTableViewDataSource, NSTableViewDelegate, NSTextFieldDelegate, NSSearchFieldDelegate {
    let tools: MotionEditorToolState
    let layoutState: MotionEditorLayoutState
    let previewSource: MotionEditorToolState.PreviewSource

    private let meshSectionView = NSStackView()
    private let logSectionView = NSStackView()
    private let meshSectionHeaderButton = NSButton(title: "", target: nil, action: nil)
    private let logSectionHeaderButton = NSButton(title: "", target: nil, action: nil)

    private static let sectionHeaderHeight: CGFloat = 26

    private func configureSectionContainers() {
        // 先把 header 和 body 组合成 section，再交给 split 管理。
        configureSectionView(
            meshSectionView,
            headerButton: meshSectionHeaderButton,
            action: #selector(onMeshSectionHeaderClicked),
            bodyView: meshScrollView
        )
        configureSectionView(
            logSectionView,
            headerButton: logSectionHeaderButton,
            action: #selector(onLogSectionHeaderClicked),
            bodyView: logContainerView
        )
    }

    private func configureSplitView() {
        splitView.minTopSizePt = 120
        splitView.minBottomSizePt = 200
        splitView.collapsedTopSizePt = Self.sectionHeaderHeight
        splitView.collapsedBottomSizePt = Self.sectionHeaderHeight
        splitView.onExpandedTopRatioChanged = { [weak self] ratio in
            // 拖 divider 时，把新的展开比例回写到 LayoutState。
            guard let self else { return }
            var state = self.layoutState.getPreviewPanelLayout(source: self.previewSource)
            state.expandedTopRatio = ratio
            self.layoutState.setPreviewPanelLayout(state, source: self.previewSource)
        }
        splitView.setTopContentView(meshSectionView)
        splitView.setBottomContentView(logSectionView)
    }

    private func applyPreviewPanelLayoutState() {
        let state = layoutState.getPreviewPanelLayout(source: previewSource)
        meshScrollView.isHidden = !state.isMeshSectionExpanded
        logContainerView.isHidden = !state.isLogSectionExpanded
        splitView.applyPaneState(
            topCollapsed: !state.isMeshSectionExpanded,
            bottomCollapsed: !state.isLogSectionExpanded,
            expandedTopRatio: state.expandedTopRatio
        )
        updateSectionHeaderTitles(state: state)
    }

    private func toggleSectionLayout(isMeshSection: Bool) {
        var state = layoutState.getPreviewPanelLayout(source: previewSource)
        if isMeshSection {
            let next = !state.isMeshSectionExpanded
            if !next && !state.isLogSectionExpanded {
                statusLabel.stringValue = "At least one section must remain expanded."
                return
            }
            state.isMeshSectionExpanded = next
        } else {
            let next = !state.isLogSectionExpanded
            if !next && !state.isMeshSectionExpanded {
                statusLabel.stringValue = "At least one section must remain expanded."
                return
            }
            state.isLogSectionExpanded = next
        }
        layoutState.setPreviewPanelLayout(state, source: previewSource)
        applyPreviewPanelLayoutState()
    }
}
```

### 说明

这一步是这轮修改的主落点：

1. `FBX/GLB` 公共基类统一拥有 `Meshes` / `Logs` 的 header。
2. 点击 header 时不会清空日志、不会重建列表，只是切换布局状态。
3. divider 拖拽仍然保留，但只在双展开时有效。
4. 面板切走再切回时，展开态和上次 ratio 能从 `layoutState` 里恢复。

## 修改4：`FBX/GLB` 子类与 `MainShell` 构造链显式传入 `layoutState`

### 修改前

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorFbxImportPanelView_macOS.swift
// 函数: init(tools:)
// 作用: 修改前 FBX 子类只能拿到 tools，无法访问宿主布局状态
init(tools: MotionEditorToolState) {
    super.init(tools: tools, previewSource: .fbx)
}
```

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorGlbPanelView_macOS.swift
// 函数: init(tools:)
// 作用: 修改前 GLB 子类同样只拿到 tools，布局状态无法沿构造链传入
init(tools: MotionEditorToolState) {
    super.init(tools: tools, previewSource: .glb)
}
```

```swift
// 文件路径: GameEngine_Ver_1/MainShell/Platforms/macOS/MainShellViewController_macOS.swift
// 函数: ensureGlbPanelContainer(for:) / ensureFbxPanelContainer(for:)
// 作用: 修改前 MainShell 实例化面板时只注入 tools
let panel = MotionEditorGlbPanelView_macOS(tools: engine.tools)
let panel = MotionEditorFbxImportPanelView_macOS(tools: engine.tools)
```

### 修改后

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorFbxImportPanelView_macOS.swift
// 函数: init(tools:layoutState:)
// 作用: 修改后 FBX 子类把 layoutState 继续透传给共享基类，自身仍只保留 FBX 专属控件
init(tools: MotionEditorToolState, layoutState: MotionEditorLayoutState) {
    super.init(tools: tools, layoutState: layoutState, previewSource: .fbx)
}
```

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorGlbPanelView_macOS.swift
// 函数: init(tools:layoutState:)
// 作用: 修改后 GLB 子类也沿同一路径接入 layoutState
init(tools: MotionEditorToolState, layoutState: MotionEditorLayoutState) {
    super.init(tools: tools, layoutState: layoutState, previewSource: .glb)
}
```

```swift
// 文件路径: GameEngine_Ver_1/MainShell/Platforms/macOS/MainShellViewController_macOS.swift
// 函数: ensureGlbPanelContainer(for:) / ensureFbxPanelContainer(for:)
// 作用: 修改后 MainShell 显式把 engine.layoutState 注入 FBX/GLB 面板，形成完整依赖链
let panel = MotionEditorGlbPanelView_macOS(
    tools: engine.tools,
    layoutState: engine.layoutState
)

let panel = MotionEditorFbxImportPanelView_macOS(
    tools: engine.tools,
    layoutState: engine.layoutState
)
```

### 说明

这一步确保布局状态来源是清晰的：`MainShell -> layoutState -> 共享预览基类`，而不是让基类去错误地从 `tools` 里兜底拿布局信息。

## 本次刻意保持不变的部分

这轮修改只动布局与 UI 结构，没有顺手去改内容状态或 runtime 数据流：

1. `MotionEditorToolState` 里的 `logLines / logTextCache / meshList / selectedMeshResource` 不变。
2. `MotionEditorPhase1Runtime` 里 `setPreviewMeshList(...)`、`appendFbxImportLogLine(...)`、`appendGlbPreviewLogLine(...)` 的发布链路不变。
3. `MotionEditorLogSearchNavigator_macOS` 的搜索状态依然是 view-local，没有被提升到 `LayoutState`。

这样可以保证这次修改只解决“布局状态与折叠能力”的问题，不把范围扩散到 runtime。

## 验证

### Lints

已对本次修改涉及文件执行 `ReadLints`，结果是：`No linter errors found.`

### 编译验证

尝试执行了 `xcodebuild` 做 `macOS` 编译检查，但当前机器的 active developer directory 不是完整 Xcode，而是 `CommandLineTools`，因此无法完成构建。

```bash
# 文件路径: system xcodebuild
# 函数: shell command
# 作用: 尝试对 macOS 工程执行编译验证，但当前环境缺少完整 Xcode
xcodebuild -project "GameEngine_Ver_1.xcodeproj" -scheme "GameEngine_Ver_1" -destination "platform=macOS" build
```

命令结果摘要：

- 失败原因：`xcode-select: error: tool 'xcodebuild' requires Xcode, but active developer directory '/Library/Developer/CommandLineTools' is a command line tools instance`

## 结果总结

这次修改后，`FBX/GLB` 面板里的 `mesh` 列表和日志区域已经具备以下行为：

1. 可以分别展开/收起。
2. 至少保留一个 section 处于展开状态。
3. 两个 section 都展开时，仍然支持拖拽 divider 调整比例。
4. 拖拽得到的展开比例会写回 `MotionEditorLayoutState`。
5. 面板切换回来时，能恢复各自 source 的展开态和 ratio。

本次只新增了这份记录文件，没有做提交。
