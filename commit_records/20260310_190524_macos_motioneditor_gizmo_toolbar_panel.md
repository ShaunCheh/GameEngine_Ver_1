# 20260310_190524_macos_motioneditor_gizmo_toolbar_panel

## 背景

这次修改的目标，是把 `macOS MotionEditor` 里原本仍然独立悬挂的 `Gizmo` 面板，迁入左侧固定工具条体系：

- 工具条里新增一个 `G` 按钮表示 `Gizmo`。
- `Gizmo` 面板不再由 `MotionEditorEngine` 直接作为 overlay 挂到宿主 view。
- `Gizmo` 和 `FBX` 一样，统一通过 shell 的左侧 panel 容器切换。
- 进入 `MotionEditor` 时，默认打开 `Gizmo` 面板。

## 时间戳来源

```bash
# 文件路径: system date
# 函数: shell command
# 作用: 生成本次记录文件名使用的时间戳前缀
date +"%Y%m%d_%H%M%S"
```

执行结果：`20260310_190524`

## 修改文件

- `GameEngine_Ver_1/MotionEditorApp/Engine/MotionEditorLayoutState.swift`
- `GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorToolbarView_macOS.swift`
- `GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorGizmoPanelView_macOS.swift`
- `GameEngine_Ver_1/MotionEditorApp/Engine/MotionEditorEngine.swift`
- `GameEngine_Ver_1/MainShell/Platforms/macOS/MainShellViewController_macOS.swift`

## 修改 1：`MotionEditorLayoutState` 把左侧工具类型扩展到 `Gizmo`

### 修改前

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/Engine/MotionEditorLayoutState.swift
// 函数: MotionEditorSidebarTool
// 作用: 修改前左侧工具类型只有 FBX，工具条还不能表达 Gizmo 入口
enum MotionEditorSidebarTool: String, Equatable {
    case fbx
}
```

### 修改后

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/Engine/MotionEditorLayoutState.swift
// 函数: MotionEditorSidebarTool
// 作用: 左侧工具类型新增 gizmo，使 shell 可以用统一的 sidebar state 管理 G / FBX 两类工具入口
enum MotionEditorSidebarTool: String, Equatable {
    case gizmo
    case fbx
}
```

## 修改 2：`MotionEditorToolbarView_macOS` 从单按钮扩展为 `G + FBX` 工具条

### 修改前

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorToolbarView_macOS.swift
// 函数: setActiveTool(_), buildUI(), onFbxClicked(_)
// 作用: 修改前工具条只有 FBX 一个入口，无法切换到 Gizmo 面板
final class MotionEditorToolbarView_macOS: NSView {
    var onSelectTool: ((MotionEditorSidebarTool) -> Void)?

    private let fbxButton: NSButton = {
        MotionEditorToolbarView_macOS.makeToolButton(title: "FBX", toolTip: "FBX")
    }()

    func setActiveTool(_ tool: MotionEditorSidebarTool?) {
        fbxButton.state = (tool == .fbx) ? .on : .off
    }

    private func buildUI() {
        let stack = NSStackView()

        fbxButton.target = self
        fbxButton.action = #selector(onFbxClicked(_:))
        stack.addArrangedSubview(fbxButton)
    }

    @objc private func onFbxClicked(_ sender: NSButton) {
        _ = sender
        onSelectTool?(.fbx)
    }
}
```

### 修改后

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorToolbarView_macOS.swift
// 函数: setActiveTool(_), buildUI(), makeToolButton(title:toolTip:), onGizmoClicked(_), onFbxClicked(_)
// 作用: 工具条现在有 G 和 FBX 两个入口，并统一复用按钮工厂与选中态同步逻辑
final class MotionEditorToolbarView_macOS: NSView {
    var onSelectTool: ((MotionEditorSidebarTool) -> Void)?

    private let gizmoButton = MotionEditorToolbarView_macOS.makeToolButton(
        title: "G",
        toolTip: "Gizmo"
    )

    private let fbxButton: NSButton = {
        MotionEditorToolbarView_macOS.makeToolButton(title: "FBX", toolTip: "FBX")
    }()

    func setActiveTool(_ tool: MotionEditorSidebarTool?) {
        gizmoButton.state = (tool == .gizmo) ? .on : .off
        fbxButton.state = (tool == .fbx) ? .on : .off
    }

    private func buildUI() {
        let stack = NSStackView()

        gizmoButton.target = self
        gizmoButton.action = #selector(onGizmoClicked(_:))
        stack.addArrangedSubview(gizmoButton)

        fbxButton.target = self
        fbxButton.action = #selector(onFbxClicked(_:))
        stack.addArrangedSubview(fbxButton)
    }

    private static func makeToolButton(title: String, toolTip: String) -> NSButton {
        let b = NSButton(title: title, target: nil, action: nil)
        b.setButtonType(.toggle)
        b.bezelStyle = .texturedRounded
        b.font = NSFont.systemFont(ofSize: 11, weight: .semibold)
        b.toolTip = toolTip
        return b
    }

    @objc private func onGizmoClicked(_ sender: NSButton) {
        _ = sender
        onSelectTool?(.gizmo)
    }

    @objc private func onFbxClicked(_ sender: NSButton) {
        _ = sender
        onSelectTool?(.fbx)
    }
}
```

## 修改 3：`MotionEditorGizmoPanelView_macOS` 增加关闭回调，适配侧栏宿主

### 修改前

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorGizmoPanelView_macOS.swift
// 函数: buildUI()
// 作用: 修改前 Gizmo 面板没有关闭回调，也没有 Close 按钮；它默认是被 engine 作为独立 overlay 挂载
final class MotionEditorGizmoPanelView_macOS: NSView {
    private let tools: MotionEditorToolState

    private func buildUI() {
        let title = NSTextField(labelWithString: "Gizmo")
        title.font = NSFont.systemFont(ofSize: 12, weight: .semibold)

        let stack = NSStackView()
        stack.addArrangedSubview(title)
        stack.addArrangedSubview(selectedLabel)
        stack.addArrangedSubview(pickingControl)
        stack.addArrangedSubview(facingControl)
        stack.addArrangedSubview(skeletonStyleControl)
    }
}
```

### 修改后

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorGizmoPanelView_macOS.swift
// 函数: buildUI(), makeButton(title:action:), onCloseClicked(_)
// 作用: 面板新增 onRequestClose 和 Close 按钮，进入侧栏后可以像 FBX 面板一样由 shell 关闭
final class MotionEditorGizmoPanelView_macOS: NSView {
    private let tools: MotionEditorToolState

    var onRequestClose: (() -> Void)?

    private func buildUI() {
        let title = NSTextField(labelWithString: "Gizmo")
        title.font = NSFont.systemFont(ofSize: 12, weight: .semibold)

        let closeButton = makeButton(title: "Close", action: #selector(onCloseClicked(_:)))
        let headerSpacer = NSView()
        let header = NSStackView(views: [title, headerSpacer, closeButton])
        header.orientation = .horizontal
        header.spacing = 8
        header.alignment = .centerY
        header.distribution = .fill

        let stack = NSStackView()
        stack.addArrangedSubview(header)
        stack.addArrangedSubview(selectedLabel)
        stack.addArrangedSubview(pickingControl)
        stack.addArrangedSubview(facingControl)
        stack.addArrangedSubview(skeletonStyleControl)
    }

    private func makeButton(title: String, action: Selector) -> NSButton {
        let button = NSButton(title: title, target: self, action: action)
        button.bezelStyle = .rounded
        button.controlSize = .small
        return button
    }

    @objc private func onCloseClicked(_ sender: NSButton) {
        _ = sender
        onRequestClose?()
    }
}
```

## 修改 4：`MotionEditorEngine` 去掉 macOS 下对 Gizmo overlay 的直接持有

### 修改前

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/Engine/MotionEditorEngine.swift
// 函数: bind(view:window:), unbind()
// 作用: 修改前 macOS 的 Gizmo 面板由 engine 直接创建并挂到宿主 view 右上角，属于 overlay 方式
final class MotionEditorEngine: ShellEngine {
#if os(macOS)
    private let feedBackend: MacPresentationFeedBackend
    private let controlBackend: MacPresentationControlBackend
    private var gizmoPanel: MotionEditorGizmoPanelView_macOS?
#endif

#if os(macOS)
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
#endif
}
```

### 修改后

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/Engine/MotionEditorEngine.swift
// 函数: bind(view:window:), unbind()
// 作用: engine 不再负责 macOS Gizmo 面板 UI，UI ownership 回收到 shell 的左侧 panel 体系
final class MotionEditorEngine: ShellEngine {
#if os(macOS)
    private let feedBackend: MacPresentationFeedBackend
    private let controlBackend: MacPresentationControlBackend
#endif

#if os(macOS)
    func bind(view: NSView, window: NSWindow) {
        feedBackend.bind(view: view, window: window)
        controlBackend.bind(window: window, view: view)
    }

    func unbind() {
        feedBackend.unbind()
        controlBackend.bind(window: nil, view: nil)
    }
#endif
}
```

## 修改 5：`MainShellViewController_macOS` 统一承载 `Gizmo` / `FBX` 两种左侧面板

### 修改前

```swift
// 文件路径: GameEngine_Ver_1/MainShell/Platforms/macOS/MainShellViewController_macOS.swift
// 函数: currentSidebarPanelContainer(for:), onToolbarSelectFbx(engine:)
// 作用: 修改前 shell 只知道 FBX 面板，Gizmo 仍然不在左侧工具条/侧栏切换链路里
private var toolbarView: MotionEditorToolbarView_macOS?
private var fbxPanelContainer: NSView?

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

### 修改后

```swift
// 文件路径: GameEngine_Ver_1/MainShell/Platforms/macOS/MainShellViewController_macOS.swift
// 函数: ensureEditorEngine(), currentSidebarPanelContainer(for:), ensureGizmoPanelContainer(for:), onToolbarSelectTool(engine:tool:)
// 作用: shell 现在统一承载 Gizmo / FBX 两种侧栏内容；进入 editor 时默认打开 Gizmo，并支持点击当前工具收起 panel
private var toolbarView: MotionEditorToolbarView_macOS?
private var gizmoPanelContainer: NSView?
private var fbxPanelContainer: NSView?

private func ensureEditorEngine() -> MotionEditorEngine? {
    if let existing = editorEngine { return existing }
    let eng = MotionEditorEngine(
        mtkView: mtkView,
        viewportPolicy: .singleFullScreen(.fitNoCrop),
        runtime: MotionEditorPhase1Runtime()
    )
    eng.layoutState.activateSidebarTool(.gizmo)
    editorEngine = eng
    return eng
}

private func currentSidebarPanelContainer(for engine: MotionEditorEngine) -> NSView? {
    switch engine.layoutState.activeSidebarTool {
    case .gizmo:
        return ensureGizmoPanelContainer(for: engine)
    case .fbx:
        return ensureFbxPanelContainer(for: engine)
    case nil:
        return nil
    }
}

private func ensureGizmoPanelContainer(for engine: MotionEditorEngine) -> NSView {
    if let existing = gizmoPanelContainer {
        return existing
    }

    let container = NSView()
    let panel = MotionEditorGizmoPanelView_macOS(tools: engine.tools)
    panel.onRequestClose = { [weak self, weak engine] in
        guard let self, let engine else { return }
        engine.layoutState.closeSidebarPanel()
        self.configureEditorShell(for: engine, animated: false)
    }
    container.addSubview(panel)
    gizmoPanelContainer = container
    return container
}

private func onToolbarSelectTool(engine: MotionEditorEngine, tool: MotionEditorSidebarTool) {
    if engine.layoutState.activeSidebarTool == tool, engine.layoutState.isSidebarPanelVisible {
        engine.layoutState.closeSidebarPanel()
        configureEditorShell(for: engine, animated: false)
        return
    }

    engine.layoutState.activateSidebarTool(tool)
    configureEditorShell(for: engine, animated: false)

    switch tool {
    case .gizmo:
        break
    case .fbx:
        engine.tools.appendFbxImportLogLine("[UI] tap FBX button")
        engine.tools.enqueue(.fbxImportRunA2_2A)
    }
}
```

## 验证

### Lints

本次改动后，针对以下文件执行了 IDE lints 检查，未发现新增问题：

- `GameEngine_Ver_1/MotionEditorApp/Engine/MotionEditorLayoutState.swift`
- `GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorToolbarView_macOS.swift`
- `GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorGizmoPanelView_macOS.swift`
- `GameEngine_Ver_1/MotionEditorApp/Engine/MotionEditorEngine.swift`
- `GameEngine_Ver_1/MainShell/Platforms/macOS/MainShellViewController_macOS.swift`

### 构建

```bash
# 文件路径: GameEngine_Ver_1.xcodeproj
# 函数: xcodebuild build
# 作用: 验证这次 Gizmo 面板迁入工具条和左侧 panel 后，没有引入新的明显 Swift 编译问题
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

这次修改完成后，`MotionEditor` 左侧工具条已经同时承载：

- `G`：切换 `Gizmo` 面板。
- `FBX`：切换 `FBX` 导入面板。

并且 `Gizmo` 面板已经从 engine-owned overlay 迁移为 shell-owned 左侧 panel，和 `FBX` 共用同一套左侧工具条/侧栏切换结构。
