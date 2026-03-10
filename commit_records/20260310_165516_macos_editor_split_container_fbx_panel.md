# 20260310_165516_macos_editor_split_container_fbx_panel

## 背景

这次修改的目标是把 `macOS` 下 `MotionEditor` 的 `FBX` 面板从 overlay 模式改成真正的 split layout：

- `MTKView` 不再铺满整个 root view 后再被 `FBX` 面板覆盖。
- `FBX` 面板进入独立的 editor split 容器，拖拽右边框时会真实缩窄 viewport。
- 面板宽度/显隐状态不再塞进 `MotionEditorToolState`，而是拆到独立的 `MotionEditorLayoutState`，并由 `MotionEditorEngine` 持有。

## 时间戳来源

```bash
# 文件路径: system date
# 函数: shell command
# 作用: 生成本次记录文件名使用的时间戳
date +"%Y%m%d_%H%M%S"
```

执行结果：`20260310_165516`

## 修改文件

- `GameEngine_Ver_1/MainShell/Platforms/macOS/MainShellViewController_macOS.swift`
- `GameEngine_Ver_1/MotionEditorApp/Engine/MotionEditorEngine.swift`
- `GameEngine_Ver_1/MotionEditorApp/Engine/MotionEditorLayoutState.swift`
- `GameEngine_Ver_1/MainShell/UI/macOS/EditorSplitContainerView_macOS.swift`

## 修改 1：`MainShellViewController_macOS` 从全屏 `MTKView` 改成 shell-owned split

### 修改前

```swift
// 文件路径: GameEngine_Ver_1/MainShell/Platforms/macOS/MainShellViewController_macOS.swift
// 函数: loadView(), bindPlatformBackendsForActiveMode(window:)
// 作用: root 直接铺满 MTKView；editor/game 两个 engine 都绑定到整个 root view；macOS 还没有真正的 editor split
override func loadView() {
    let root = NSView(frame: mtkView.frame)
    root.wantsLayer = true
    root.addSubview(mtkView)
    root.addSubview(modeButton)

    mtkView.translatesAutoresizingMaskIntoConstraints = false
    modeButton.translatesAutoresizingMaskIntoConstraints = false
    NSLayoutConstraint.activate([
        mtkView.leadingAnchor.constraint(equalTo: root.leadingAnchor),
        mtkView.trailingAnchor.constraint(equalTo: root.trailingAnchor),
        mtkView.topAnchor.constraint(equalTo: root.topAnchor),
        mtkView.bottomAnchor.constraint(equalTo: root.bottomAnchor),

        modeButton.topAnchor.constraint(equalTo: root.topAnchor, constant: 10),
        modeButton.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -10),
    ])

    view = root
}

private func bindPlatformBackendsForActiveMode(window: NSWindow) {
    switch coordinator.activeMode {
    case .game:
        guard let eng = ensureGameEngine() else { return }
        mtkView.ingress = eng.inputIngress
        eng.bind(view: view, window: window)
    case .editor:
        guard let eng = ensureEditorEngine() else { return }
        mtkView.ingress = eng.inputIngress
        eng.bind(view: view, window: window)
    }
}
```

### 修改后

```swift
// 文件路径: GameEngine_Ver_1/MainShell/Platforms/macOS/MainShellViewController_macOS.swift
// 函数: loadView(), bindPlatformBackendsForActiveMode(window:)
// 作用: root 改为持有 split 容器；MTKView 挂到 metalHostView；editor/game 都绑定到真实的 mtkView
private let splitView = EditorSplitContainerView_macOS()
private let fbxButton: NSButton = {
    let b = NSButton(title: "FBX", target: nil, action: nil)
    b.bezelStyle = .texturedRounded
    b.font = NSFont.systemFont(ofSize: 12, weight: .semibold)
    b.isHidden = true
    return b
}()

override func loadView() {
    let root = NSView(frame: mtkView.frame)
    root.wantsLayer = true
    root.addSubview(splitView)
    root.addSubview(modeButton)
    root.addSubview(fbxButton)

    splitView.translatesAutoresizingMaskIntoConstraints = false
    mtkView.translatesAutoresizingMaskIntoConstraints = false
    modeButton.translatesAutoresizingMaskIntoConstraints = false
    fbxButton.translatesAutoresizingMaskIntoConstraints = false

    splitView.metalHostView.addSubview(mtkView)
    NSLayoutConstraint.activate([
        mtkView.leadingAnchor.constraint(equalTo: splitView.metalHostView.leadingAnchor),
        mtkView.trailingAnchor.constraint(equalTo: splitView.metalHostView.trailingAnchor),
        mtkView.topAnchor.constraint(equalTo: splitView.metalHostView.topAnchor),
        mtkView.bottomAnchor.constraint(equalTo: splitView.metalHostView.bottomAnchor),

        splitView.leadingAnchor.constraint(equalTo: root.leadingAnchor),
        splitView.trailingAnchor.constraint(equalTo: root.trailingAnchor),
        splitView.topAnchor.constraint(equalTo: root.topAnchor),
        splitView.bottomAnchor.constraint(equalTo: root.bottomAnchor),
    ])
}

private func bindPlatformBackendsForActiveMode(window: NSWindow) {
    switch coordinator.activeMode {
    case .game:
        guard let eng = ensureGameEngine() else { return }
        mtkView.ingress = eng.inputIngress
        hideEditorShell(animated: true)
        eng.bind(view: mtkView, window: window)
    case .editor:
        guard let eng = ensureEditorEngine() else { return }
        mtkView.ingress = eng.inputIngress
        configureEditorShell(for: eng, animated: true)
        eng.bind(view: mtkView, window: window)
    }
}
```

## 修改 2：新增 `MotionEditorLayoutState`，把宿主布局状态从 `ToolState` 旁路出来

### 修改前

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/Engine/MotionEditorEngine.swift
// 函数: N/A（类型属性定义）
// 作用: 修改前 engine 只有 runtime bridge 的 toolState，没有独立的 shell 布局真源；FBX 宽度只能硬编码在视图约束里
private let toolState = MotionEditorToolState()
var tools: MotionEditorToolState { toolState }

private let runtime: MotionEditorRuntime
```

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/Engine/MotionEditorLayoutState.swift（修改前不存在）
// 函数: N/A
// 作用: 修改前没有独立的 editor layout state 文件；宿主布局状态无法作为一等概念复用
```

### 修改后

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/Engine/MotionEditorLayoutState.swift
// 函数: setFbxPanelVisible(_), setFbxPanelWidth(_)
// 作用: 保存 shell 层 FBX 面板的显隐和宽度，把宿主布局状态与 MotionEditorToolState 解耦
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

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/Engine/MotionEditorEngine.swift
// 函数: N/A（类型属性定义）
// 作用: engine 对外暴露 tools + layoutState；runtime 参数和 shell 布局状态分层保存
private let toolState = MotionEditorToolState()
var tools: MotionEditorToolState { toolState }
private let shellLayoutState = MotionEditorLayoutState()
var layoutState: MotionEditorLayoutState { shellLayoutState }

private let runtime: MotionEditorRuntime
```

## 修改 3：新增 `EditorSplitContainerView_macOS`，实现真正的横向 editor split

### 修改前

```swift
// 文件路径: GameEngine_Ver_1/MainShell/UI/macOS/EditorSplitContainerView_macOS.swift（修改前不存在）
// 函数: N/A
// 作用: 修改前 macOS 没有独立的 editor split container，FBX 面板无法通过 shared layout 真正挤压 viewport
```

### 修改后

```swift
// 文件路径: GameEngine_Ver_1/MainShell/UI/macOS/EditorSplitContainerView_macOS.swift
// 函数: setPanelVisible(_:animated:), setPanelWidth(_:animated:), onDividerPan(_:)
// 作用: 提供 metalHostView/panelHostView/dividerView 三段式布局，并在拖拽 divider 时回写 panel 宽度
final class EditorSplitContainerView_macOS: NSView {
    let metalHostView = NSView()
    let panelHostView = NSView()

    var minPanelWidth: CGFloat { get { _minPanelWidth } set { /* clamp + relayout */ } }
    var maxPanelWidthRatio: CGFloat { get { _maxPanelWidthRatio } set { /* clamp + relayout */ } }
    var dividerThickness: CGFloat { get { _dividerThickness } set { /* clamp + relayout */ } }

    var onPanelWidthChanged: ((CGFloat) -> Void)?

    private var isPanelVisible: Bool = false
    private var desiredPanelWidth: CGFloat = 360
    private var isDraggingDivider: Bool = false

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
        if visible {
            applyDesiredPanelWidthIfNeeded()
        }
        needsLayout = true
        layoutSubtreeIfNeeded()
    }

    func setPanelWidth(_ width: CGFloat, animated: Bool = false) {
        _ = animated
        guard width.isFinite else { return }
        desiredPanelWidth = max(1, width)
        if isPanelVisible, !isDraggingDivider {
            applyDesiredPanelWidthIfNeeded()
            needsLayout = true
            layoutSubtreeIfNeeded()
        }
    }

    @objc private func onDividerPan(_ g: NSPanGestureRecognizer) {
        guard isPanelVisible else { return }
        let t = g.translation(in: self)
        g.setTranslation(.zero, in: self)

        let avail = availableWidthForPanel()
        let cur = panelWidthConstraint?.constant ?? clampPanelWidth(desiredPanelWidth, availableWidth: avail)
        let next = clampPanelWidth(cur + t.x, availableWidth: avail)
        panelWidthConstraint?.constant = next
        desiredPanelWidth = next
        onPanelWidthChanged?(next)
    }
}
```

## 修改 4：`FBX` button / panel ownership 从 `MotionEditorEngine` 挪到 shell

### 修改前

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/Engine/MotionEditorEngine.swift
// 函数: bind(view:window:), unbind(), onFbxButtonTapped_macOS(_:)
// 作用: 修改前 macOS engine 同时负责 backends、runtime bridge 和 FBX overlay 宿主装配
private var gizmoPanel: MotionEditorGizmoPanelView_macOS?
private var fbxButton: NSButton?
private var fbxPanel: MotionEditorFbxImportPanelView_macOS?

func bind(view: NSView, window: NSWindow) {
    feedBackend.bind(view: view, window: window)
    controlBackend.bind(window: window, view: view)

    if fbxButton == nil {
        let b = NSButton(title: "FBX", target: self, action: #selector(onFbxButtonTapped_macOS(_:)))
        b.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(b)
    }

    if fbxPanel == nil {
        let p = MotionEditorFbxImportPanelView_macOS(tools: tools)
        p.translatesAutoresizingMaskIntoConstraints = false
        p.isHidden = true
        view.addSubview(p)
        NSLayoutConstraint.activate([
            p.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 12),
            p.topAnchor.constraint(equalTo: view.topAnchor, constant: 56),
            p.widthAnchor.constraint(equalToConstant: 360),
            p.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -12),
        ])
    }
}

@objc private func onFbxButtonTapped_macOS(_ sender: NSButton) {
    _ = sender
    fbxPanel?.isHidden = false
    tools.appendFbxImportLogLine("[UI] tap FBX button")
    tools.enqueue(.fbxImportRunA2_2A)
}
```

### 修改后

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/Engine/MotionEditorEngine.swift
// 函数: bind(view:window:), unbind()
// 作用: engine 的 macOS 职责缩到 runtime bridge + backend bind；FBX shell chrome 不再由 engine 直接创建
private var gizmoPanel: MotionEditorGizmoPanelView_macOS?

func bind(view: NSView, window: NSWindow) {
    feedBackend.bind(view: view, window: window)
    controlBackend.bind(window: window, view: view)

    if gizmoPanel == nil {
        let panel = MotionEditorGizmoPanelView_macOS(tools: tools)
        panel.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(panel)
        NSLayoutConstraint.activate([
            panel.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -12),
            panel.topAnchor.constraint(equalTo: view.topAnchor, constant: 56),
            panel.widthAnchor.constraint(equalToConstant: 280),
        ])
        gizmoPanel = panel
    }
}

func unbind() {
    feedBackend.unbind()
    controlBackend.bind(window: nil, view: nil)
    gizmoPanel?.removeFromSuperview()
    gizmoPanel = nil
}
```

```swift
// 文件路径: GameEngine_Ver_1/MainShell/Platforms/macOS/MainShellViewController_macOS.swift
// 函数: configureEditorShell(for:animated:), ensureFbxPanelContainer(for:), onFbxButtonTapped(_:)
// 作用: shell 负责创建 FBX panel 宿主、同步 layoutState、处理按钮打开和面板关闭逻辑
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

private func ensureFbxPanelContainer(for engine: MotionEditorEngine) -> NSView {
    if let existing = fbxPanelContainer {
        return existing
    }

    let container = NSView()
    let panel = MotionEditorFbxImportPanelView_macOS(tools: engine.tools)
    panel.onRequestClose = { [weak self, weak engine] in
        guard let self, let engine else { return }
        engine.layoutState.setFbxPanelVisible(false)
        self.configureEditorShell(for: engine, animated: false)
    }
    container.addSubview(panel)
    fbxPanelContainer = container
    return container
}

@objc private func onFbxButtonTapped(_ sender: NSButton) {
    _ = sender
    guard coordinator.activeMode == .editor else { return }
    let engine = editorEngine ?? ensureEditorEngine()
    guard let engine else { return }
    engine.layoutState.setFbxPanelVisible(true)
    configureEditorShell(for: engine, animated: false)
    engine.tools.appendFbxImportLogLine("[UI] tap FBX button")
    engine.tools.enqueue(.fbxImportRunA2_2A)
}
```

## 修改 5：保持 `MotionEditorToolState` 不承载布局状态

### 修改前

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/Engine/MotionEditorEngine.swift
// 函数: N/A（类型属性定义）
// 作用: 修改前虽然没有真正把宽度写进 ToolState，但 shell 也没有独立布局真源，FBX 布局状态只能散落在 NSView 约束中
private let toolState = MotionEditorToolState()
var tools: MotionEditorToolState { toolState }
```

### 修改后

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/Engine/MotionEditorEngine.swift
// 函数: N/A（类型属性定义）
// 作用: ToolState 继续只负责 UI/runtime 参数；布局状态统一走 layoutState，不引入新的 ToolEvent 或 ToolState 字段
private let toolState = MotionEditorToolState()
var tools: MotionEditorToolState { toolState }
private let shellLayoutState = MotionEditorLayoutState()
var layoutState: MotionEditorLayoutState { shellLayoutState }
```

## 本次未改动的部分

- `MotionEditorFbxImportPanelView_macOS` 的内部内容布局和业务控件逻辑没有改，仍然只依赖 `MotionEditorToolState`。
- `MotionEditorToolEvents` / `MotionEditorPhase1Runtime` 的 `FBX` 业务事件消费链没有改，仍然通过 `tools.enqueue(...)` 驱动。
- `gizmoPanel` 仍然保留在 `MotionEditorEngine` 的 `macOS` 原生 UI 里，本次只把 `FBX` 侧栏改造成真正的 split。

## 验证

### 命令

```bash
# 文件路径: workspace root
# 函数: xcodebuild
# 作用: 使用工作区内 derivedDataPath 构建 macOS 目标，验证这次 split 改造的 Swift 编译链路
DEVELOPER_DIR="/Applications/Xcode.app/Contents/Developer" \
xcodebuild -project "GameEngine_Ver_1.xcodeproj" \
  -scheme "GameEngine_Ver_1" \
  -sdk macosx \
  -configuration Debug \
  -derivedDataPath "GameEngine_Ver_1/.build/DerivedData" \
  build CODE_SIGNING_ALLOWED=NO
```

### 结果

- IDE 诊断：本次修改涉及的 Swift 文件无 lints 报错。
- `xcodebuild` 已经走到工程实际构建阶段，但失败点不在这次 Swift 修改本身，而是在本机环境缺少 `Metal Toolchain`：
- 错误信息：`cannot execute tool 'metal' due to missing Metal Toolchain; use: xcodebuild -downloadComponent MetalToolchain`
- 为了避免污染工作区，构建生成的 `GameEngine_Ver_1/.build/DerivedData` 已在验证后删除。
