# 20260310_185649_macos_motioneditor_left_toolbar_triple_split

## 背景

这次修改的目标，是把 `Motion Editor` 左侧 UI 从“悬浮 `FBX` 按钮 + 可展开 panel”的二段式入口，升级成真正的三段式结构：

- 最左边是固定宽度工具条。
- 中间是按工具展开的侧栏 panel。
- 最右边是 `MTKView` 承载的 3D 视图。
- 拖动分割线时，变化的是侧栏 panel 和 3D 区域，不再影响工具条宽度。

## 时间戳来源

```bash
# 文件路径: system date
# 函数: shell command
# 作用: 生成本次 commit_records 文件名使用的时间戳前缀
date +"%Y%m%d_%H%M%S"
```

执行结果：`20260310_185649`

## 修改文件

- `GameEngine_Ver_1/MotionEditorApp/Engine/MotionEditorLayoutState.swift`
- `GameEngine_Ver_1/MainShell/UI/macOS/EditorSplitContainerView_macOS.swift`
- `GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorToolbarView_macOS.swift`
- `GameEngine_Ver_1/MainShell/Platforms/macOS/MainShellViewController_macOS.swift`

## 修改 1：`MotionEditorLayoutState` 从 `FBX` 专用状态提升为通用左侧 chrome 状态

### 修改前

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/Engine/MotionEditorLayoutState.swift
// 函数: init(), setFbxPanelVisible(_), setFbxPanelWidth(_)
// 作用: 只保存 FBX 面板的显隐和宽度，还没有“工具条 + 当前侧栏工具”这一层抽象
final class MotionEditorLayoutState {
    let fbxPanelDefaultWidth: CGFloat = 360
    let fbxPanelMinWidth: CGFloat = 300
    let fbxPanelMaxWidthRatio: CGFloat = 0.60

    private(set) var isFbxPanelVisible: Bool = false
    private(set) var fbxPanelWidth: CGFloat

    init() {
        self.fbxPanelWidth = fbxPanelDefaultWidth
    }

    func setFbxPanelVisible(_ visible: Bool) {
        isFbxPanelVisible = visible
    }

    func setFbxPanelWidth(_ width: CGFloat) {
        let next = width.isFinite ? width : fbxPanelWidth
        fbxPanelWidth = max(fbxPanelMinWidth, next)
    }
}
```

### 修改后

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/Engine/MotionEditorLayoutState.swift
// 函数: activateSidebarTool(_), closeSidebarPanel(), setSidebarPanelWidth(_)
// 作用: 把左侧 chrome 抽象成“工具条宽度 + 当前激活工具 + 侧栏宽度/显隐”，为多工具入口留出宿主状态层
enum MotionEditorSidebarTool: String, Equatable {
    case fbx
}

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

    func activateSidebarTool(_ tool: MotionEditorSidebarTool) {
        activeSidebarTool = tool
        isSidebarPanelVisible = true
    }

    func closeSidebarPanel() {
        activeSidebarTool = nil
        isSidebarPanelVisible = false
    }

    func setSidebarPanelWidth(_ width: CGFloat) {
        let next = width.isFinite ? width : sidebarPanelWidth
        sidebarPanelWidth = max(sidebarPanelMinWidth, next)
    }
}
```

## 修改 2：`EditorSplitContainerView_macOS` 从两段式升级成三段式容器

### 修改前

```swift
// 文件路径: GameEngine_Ver_1/MainShell/UI/macOS/EditorSplitContainerView_macOS.swift
// 函数: setPanelVisible(_:animated:), setPanelWidth(_:animated:), availableWidthForPanel()
// 作用: 修改前只有 panel + metal 两段；panel 收起后就是纯全屏 metal，没有固定左侧工具条这一段
final class EditorSplitContainerView_macOS: NSView {
    let metalHostView = NSView()
    let panelHostView = NSView()

    private var splitConstraints: [NSLayoutConstraint] = []
    private var fullscreenConstraints: [NSLayoutConstraint] = []
    private var panelWidthConstraint: NSLayoutConstraint?
    private var dividerWidthConstraint: NSLayoutConstraint?

    private var isPanelVisible: Bool = false

    func setPanelVisible(_ visible: Bool, animated: Bool = false) {
        _ = animated
        if isPanelVisible == visible {
            if visible { applyDesiredPanelWidthIfNeeded() }
            return
        }

        isPanelVisible = visible
        panelHostView.isHidden = !visible
        dividerView.isHidden = !visible
        updateConstraintsForVisibility()
    }

    private func availableWidthForPanel() -> CGFloat {
        max(0, bounds.width - dividerThickness)
    }
}
```

### 修改后

```swift
// 文件路径: GameEngine_Ver_1/MainShell/UI/macOS/EditorSplitContainerView_macOS.swift
// 函数: setToolbarVisible(_:animated:), setToolbarContentView(_), setPanelVisible(_:animated:), onDividerPan(_)
// 作用: 容器现在拆成 toolbar + panel + divider + metal；panel 拖宽时只重新分配 panel 与 3D 视图的宽度
final class EditorSplitContainerView_macOS: NSView {
    let toolbarHostView = NSView()
    let panelHostView = NSView()
    let metalHostView = NSView()

    var toolbarWidth: CGFloat {
        get { _toolbarWidth }
        set {
            let clamped = max(1, newValue)
            if abs(_toolbarWidth - clamped) <= 0.5 { return }
            _toolbarWidth = clamped
            toolbarWidthConstraint?.constant = clamped
            needsLayout = true
        }
    }

    private var toolbarAndPanelConstraints: [NSLayoutConstraint] = []
    private var toolbarOnlyConstraints: [NSLayoutConstraint] = []
    private var fullscreenConstraints: [NSLayoutConstraint] = []
    private var toolbarWidthConstraint: NSLayoutConstraint?
    private var panelWidthConstraint: NSLayoutConstraint?

    private var isToolbarVisible: Bool = false
    private var isPanelVisible: Bool = false

    func setToolbarVisible(_ visible: Bool, animated: Bool = false) {
        _ = animated
        isToolbarVisible = visible
        updateChildHiddenState()
        updateConstraintsForVisibility()
    }

    func setToolbarContentView(_ v: NSView?) {
        toolbarHostView.subviews.forEach { $0.removeFromSuperview() }
        guard let v else { return }
        toolbarHostView.addSubview(v)
    }

    private func updateChildHiddenState() {
        toolbarHostView.isHidden = !isToolbarVisible
        let showPanel = (isToolbarVisible && isPanelVisible)
        panelHostView.isHidden = !showPanel
        dividerView.isHidden = !showPanel
    }

    private func availableWidthForPanel() -> CGFloat {
        let toolbarReserved = isToolbarVisible ? toolbarWidth : 0
        return max(0, bounds.width - toolbarReserved - dividerThickness)
    }

    @objc private func onDividerPan(_ g: NSPanGestureRecognizer) {
        guard isToolbarVisible, isPanelVisible else { return }
        // 这里的拖拽只修改 panel 宽度，不修改工具条宽度
    }
}
```

## 修改 3：新增 `MotionEditorToolbarView_macOS`，把 `FBX` 入口从 root 浮层迁入固定左侧工具条

### 修改前

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorToolbarView_macOS.swift
// 函数: N/A（修改前不存在）
// 作用: 修改前没有独立工具条 view；FBX 入口由 MainShell root 直接持有
// 修改前不存在该文件
```

### 修改后

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorToolbarView_macOS.swift
// 函数: buildUI(), setActiveTool(_), onFbxClicked(_)
// 作用: 统一承载左侧工具按钮、选中态和分隔线，让 shell 只负责注入和路由，不直接负责按钮具体搭建
final class MotionEditorToolbarView_macOS: NSView {
    var onSelectTool: ((MotionEditorSidebarTool) -> Void)?

    private let fbxButton: NSButton = {
        let b = NSButton(title: "FBX", target: nil, action: nil)
        b.setButtonType(.toggle)
        b.bezelStyle = .texturedRounded
        b.font = NSFont.systemFont(ofSize: 11, weight: .semibold)
        return b
    }()

    func setActiveTool(_ tool: MotionEditorSidebarTool?) {
        fbxButton.state = (tool == .fbx) ? .on : .off
    }

    private func buildUI() {
        let effect = NSVisualEffectView()
        let separator = NSView()
        let stack = NSStackView()
        // effect 负责工具条背景，separator 负责右侧边界，stack 负责垂直排布工具按钮
    }

    @objc private func onFbxClicked(_ sender: NSButton) {
        _ = sender
        onSelectTool?(.fbx)
    }
}
```

## 修改 4：`MainShellViewController_macOS` 改成通过工具条和侧栏容器装配 editor shell

### 修改前

```swift
// 文件路径: GameEngine_Ver_1/MainShell/Platforms/macOS/MainShellViewController_macOS.swift
// 函数: loadView(), viewDidLoad(), configureEditorShell(for:animated:), onFbxButtonTapped(_)
// 作用: 修改前 FBX 按钮是 root 上的悬浮控件；shell 只向 split 注入 panel，不负责独立工具条
private let fbxButton: NSButton = {
    let b = NSButton(title: "FBX", target: nil, action: nil)
    b.bezelStyle = .texturedRounded
    b.font = NSFont.systemFont(ofSize: 12, weight: .semibold)
    b.isHidden = true
    return b
}()

override func loadView() {
    let root = NSView(frame: mtkView.frame)
    root.addSubview(splitView)
    root.addSubview(modeButton)
    root.addSubview(fbxButton)
}

override func viewDidLoad() {
    super.viewDidLoad()
    fbxButton.target = self
    fbxButton.action = #selector(onFbxButtonTapped(_:))
}

private func configureEditorShell(for engine: MotionEditorEngine, animated: Bool) {
    splitView.minPanelWidth = engine.layoutState.fbxPanelMinWidth
    splitView.maxPanelWidthRatio = engine.layoutState.fbxPanelMaxWidthRatio
    splitView.onPanelWidthChanged = { [weak engine] width in
        engine?.layoutState.setFbxPanelWidth(width)
    }
    splitView.setPanelWidth(engine.layoutState.fbxPanelWidth)
    let panelContainer = ensureFbxPanelContainer(for: engine)
    if panelContainer.superview !== splitView.panelHostView {
        splitView.setPanelContentView(panelContainer)
    }
    splitView.setPanelVisible(engine.layoutState.isFbxPanelVisible, animated: animated)
    fbxButton.isHidden = false
}

@objc private func onFbxButtonTapped(_ sender: NSButton) {
    _ = sender
    let engine = editorEngine ?? ensureEditorEngine()
    guard let engine else { return }
    engine.layoutState.setFbxPanelVisible(true)
    configureEditorShell(for: engine, animated: false)
}
```

### 修改后

```swift
// 文件路径: GameEngine_Ver_1/MainShell/Platforms/macOS/MainShellViewController_macOS.swift
// 函数: configureEditorShell(for:animated:), ensureToolbarView(for:), currentSidebarPanelContainer(for:), onToolbarSelectFbx(engine:)
// 作用: shell 现在同时装配 toolbarHostView 和 panelHostView；FBX 入口不再悬浮，而是变成左侧工具条里的工具按钮
private var toolbarView: MotionEditorToolbarView_macOS?

override func loadView() {
    let root = NSView(frame: mtkView.frame)
    root.addSubview(splitView)
    root.addSubview(modeButton)
    // 不再把 FBX 按钮作为 root 浮层加入
}

private func configureEditorShell(for engine: MotionEditorEngine, animated: Bool) {
    splitView.toolbarWidth = engine.layoutState.toolbarWidth
    splitView.minPanelWidth = engine.layoutState.sidebarPanelMinWidth
    splitView.maxPanelWidthRatio = engine.layoutState.sidebarPanelMaxWidthRatio
    splitView.onPanelWidthChanged = { [weak engine] width in
        engine?.layoutState.setSidebarPanelWidth(width)
    }
    splitView.setPanelWidth(engine.layoutState.sidebarPanelWidth)

    let toolbar = ensureToolbarView(for: engine)
    if toolbar.superview !== splitView.toolbarHostView {
        splitView.setToolbarContentView(toolbar)
    }
    toolbar.setActiveTool(engine.layoutState.activeSidebarTool)
    splitView.setToolbarVisible(true, animated: animated)

    let panelContainer = currentSidebarPanelContainer(for: engine)
    if let panelContainer, panelContainer.superview !== splitView.panelHostView {
        splitView.setPanelContentView(panelContainer)
    } else if panelContainer == nil {
        splitView.setPanelContentView(nil)
    }
    splitView.setPanelVisible(engine.layoutState.isSidebarPanelVisible, animated: animated)
}

private func ensureToolbarView(for engine: MotionEditorEngine) -> MotionEditorToolbarView_macOS {
    if let existing = toolbarView {
        existing.setActiveTool(engine.layoutState.activeSidebarTool)
        return existing
    }

    let toolbar = MotionEditorToolbarView_macOS()
    toolbar.onSelectTool = { [weak self, weak engine] tool in
        guard let self, let engine else { return }
        switch tool {
        case .fbx:
            self.onToolbarSelectFbx(engine: engine)
        }
    }
    toolbarView = toolbar
    return toolbar
}

private func currentSidebarPanelContainer(for engine: MotionEditorEngine) -> NSView? {
    switch engine.layoutState.activeSidebarTool {
    case .fbx:
        return ensureFbxPanelContainer(for: engine)
    case nil:
        return nil
    }
}

private func onToolbarSelectFbx(engine: MotionEditorEngine) {
    engine.layoutState.activateSidebarTool(.fbx)
    configureEditorShell(for: engine, animated: false)
    engine.tools.appendFbxImportLogLine("[UI] tap FBX button")
    engine.tools.enqueue(.fbxImportRunA2_2A)
}
```

## 修改 5：`FBX` panel 内容区约束从“给顶部留按钮位”改成“填满侧栏容器”

### 修改前

```swift
// 文件路径: GameEngine_Ver_1/MainShell/Platforms/macOS/MainShellViewController_macOS.swift
// 函数: ensureFbxPanelContainer(for:)
// 作用: 修改前因为 FBX 按钮悬浮在左上角，panel 顶部特地让出 56pt
NSLayoutConstraint.activate([
    panel.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 12),
    panel.trailingAnchor.constraint(equalTo: container.trailingAnchor),
    panel.topAnchor.constraint(equalTo: container.topAnchor, constant: 56),
    panel.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -12),
    minH,
])
```

### 修改后

```swift
// 文件路径: GameEngine_Ver_1/MainShell/Platforms/macOS/MainShellViewController_macOS.swift
// 函数: ensureFbxPanelContainer(for:)
// 作用: FBX 按钮已经移到固定工具条，panel 内容区现在按常规 inset 填满整个侧栏容器
NSLayoutConstraint.activate([
    panel.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 12),
    panel.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -12),
    panel.topAnchor.constraint(equalTo: container.topAnchor, constant: 12),
    panel.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -12),
    minH,
])
```

## 验证

### Lints

本次改动后，针对以下文件执行了 IDE lints 检查，未发现新增问题：

- `GameEngine_Ver_1/MotionEditorApp/Engine/MotionEditorLayoutState.swift`
- `GameEngine_Ver_1/MainShell/UI/macOS/EditorSplitContainerView_macOS.swift`
- `GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorToolbarView_macOS.swift`
- `GameEngine_Ver_1/MainShell/Platforms/macOS/MainShellViewController_macOS.swift`

### 构建

```bash
# 文件路径: GameEngine_Ver_1.xcodeproj
# 函数: xcodebuild build
# 作用: 验证这次三段式布局改造没有引入新的明显编译问题
DEVELOPER_DIR="/Applications/Xcode.app/Contents/Developer" \
xcodebuild -project "GameEngine_Ver_1.xcodeproj" \
  -scheme "GameEngine_Ver_1" \
  -derivedDataPath ".build/DerivedData" \
  build
```

构建仍然失败在既有环境问题，而不是这次 Swift 改动本身：

```text
# 文件路径: GameEngine_Ver_1/SharedHost/Rendering/Shaders.metal
# 函数: CompileMetalFile
# 作用: 当前机器缺少 Metal Toolchain，导致 metal 编译步骤无法完成
error: error: cannot execute tool 'metal' due to missing Metal Toolchain; use: xcodebuild -downloadComponent MetalToolchain
```

## 结果

这次修改完成后，`Motion Editor` 左侧布局已经变成：

- 固定宽度工具条。
- 工具驱动的可展开侧栏 panel。
- 可被真实挤压缩放的右侧 3D 区域。

同时，左侧布局真源也已经从 `FBX` 专用字段升级成通用的 sidebar/tool 状态，为后续增加更多左侧工具入口保留了结构空间。
