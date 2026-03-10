# 20260310_203438_macos_motioneditor_glb_toolbar_panel_prephase

## 背景

这次修改实现的是 `GLB 多 mesh 角色化计划` 的前置阶段，目标不是直接进入 `方案2` 的 runtime 真源改造，而是先把 `GLB` 的用户操作入口固定下来：

- 左侧工具条新增 `GLB` 栏目。
- 点击 `GLB` 后，在工具条右侧展开新的 `GLB` 面板。
- `GLB` 面板先具备和 `FBX` 面板一致的基础壳：`mesh` 列表、日志区、上下可拖拽分割线。
- runtime 先只读解析当前默认 `GLB`，把面板所需的 mesh 列表和摘要日志回填出来。

这一阶段有意保持边界克制：

- 还没有把 `GLB` 真正升级为 `RuntimeSkeletalAssetFacts(meshEntries[])`。
- `GLB` 面板里的 mesh 选择，目前只影响 panel 自身状态和日志，不改 3D 主渲染 owner。
- 现有 `Gizmo / FBX` 体系保持原行为不变。

## 时间戳来源

```bash
# 文件路径: system date
# 函数: shell command
# 作用: 生成本次记录文件名使用的时间戳前缀
date +"%Y%m%d_%H%M%S"
```

执行结果：`20260310_203438`

## 修改文件

- `GameEngine_Ver_1/MotionEditorApp/Engine/MotionEditorLayoutState.swift`
- `GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorToolbarView_macOS.swift`
- `GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolEvents.swift`
- `GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolState.swift`
- `GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorGlbPanelView_macOS.swift`
- `GameEngine_Ver_1/MainShell/Platforms/macOS/MainShellViewController_macOS.swift`
- `GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift`

## 修改 1：`MotionEditorLayoutState` 把 sidebar tool 扩展到 `GLB`

### 修改前

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/Engine/MotionEditorLayoutState.swift
// 函数: MotionEditorSidebarTool
// 作用: 修改前 shell 只能表达 gizmo / fbx 两种左侧工具入口，没有 GLB 面板状态
enum MotionEditorSidebarTool: String, Equatable {
    case gizmo
    case fbx
}
```

### 修改后

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/Engine/MotionEditorLayoutState.swift
// 函数: MotionEditorSidebarTool
// 作用: 新增 glb，使左侧工具条可以统一通过 layoutState 管理 G / FBX / GLB 三类 sidebar 工具
enum MotionEditorSidebarTool: String, Equatable {
    case gizmo
    case glb
    case fbx
}
```

## 修改 2：`MotionEditorToolbarView_macOS` 从 `G + FBX` 扩成 `G + FBX + GLB`

### 修改前

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorToolbarView_macOS.swift
// 函数: setActiveTool(_), buildUI(), onGizmoClicked(_), onFbxClicked(_)
// 作用: 修改前工具条只有 G / FBX 两个入口，无法切换到 GLB 面板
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
}
```

### 修改后

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorToolbarView_macOS.swift
// 函数: setActiveTool(_), buildUI(), onGlbClicked(_)
// 作用: 在保持原有 G / FBX 顺序不变的前提下，新增 GLB 按钮，并把高亮状态和点击事件接入统一 sidebar tool 路由
final class MotionEditorToolbarView_macOS: NSView {
    var onSelectTool: ((MotionEditorSidebarTool) -> Void)?

    private let gizmoButton = MotionEditorToolbarView_macOS.makeToolButton(
        title: "G",
        toolTip: "Gizmo"
    )

    private let glbButton: NSButton = {
        MotionEditorToolbarView_macOS.makeToolButton(title: "GLB", toolTip: "GLB")
    }()

    private let fbxButton: NSButton = {
        MotionEditorToolbarView_macOS.makeToolButton(title: "FBX", toolTip: "FBX")
    }()

    func setActiveTool(_ tool: MotionEditorSidebarTool?) {
        gizmoButton.state = (tool == .gizmo) ? .on : .off
        glbButton.state = (tool == .glb) ? .on : .off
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

        glbButton.target = self
        glbButton.action = #selector(onGlbClicked(_:))
        stack.addArrangedSubview(glbButton)
    }

    @objc private func onGlbClicked(_ sender: NSButton) {
        _ = sender
        onSelectTool?(.glb)
    }
}
```

## 修改 3：新增 `MotionEditorGlbPanelView_macOS`，提供 `GLB` 面板壳

### 修改前

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorGlbPanelView_macOS.swift
// 函数: 新文件
// 作用: 修改前无，该文件不存在，GLB 在 macOS MotionEditor 里没有独立 panel 壳
// file did not exist
```

### 修改后

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorGlbPanelView_macOS.swift
// 函数: init(tools:), buildUI(), tableViewSelectionDidChange(_), onClearClicked()
// 作用: 新增 GLB 面板，复用 VerticalSplitContainerView_macOS，提供 mesh 列表、日志区、清空/复制/关闭，以及 mesh 选择事件回传
final class MotionEditorGlbPanelView_macOS: NSView, NSTableViewDataSource, NSTableViewDelegate {
    private let tools: MotionEditorToolState

    var onRequestClose: (() -> Void)?

    private let statusLabel = NSTextField(labelWithString: "")
    private let textView = NSTextView()
    private let scrollView = NSScrollView()
    private let meshTableView = NSTableView()
    private let meshScrollView = NSScrollView()

    init(tools: MotionEditorToolState) {
        self.tools = tools
        super.init(frame: .zero)
        wantsLayer = true
        buildUI()

        tools.onGlbPreviewLogTextChanged = { [weak self] text in
            DispatchQueue.main.async { self?.setLogText(text) }
        }
        tools.onGlbPreviewMeshListChanged = { [weak self] list in
            DispatchQueue.main.async {
                self?.meshList = list
                self?.meshTableView.reloadData()
                self?.syncMeshSelectionUI()
            }
        }
    }

    private func buildUI() {
        // ... 头部按钮与日志控件初始化保持一致

        let split = VerticalSplitContainerView_macOS()
        split.minTopSizePt = 120
        split.minBottomSizePt = 200
        split.topRatio = 0.40
        split.setTopContentView(meshScrollView)
        split.setBottomContentView(scrollView)
    }

    @objc private func onClearClicked() {
        tools.enqueue(.glbPreviewClearLog)
        statusLabel.stringValue = "Cleared."
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        let row = meshTableView.selectedRow
        if row >= 0, row < meshList.count {
            let idx = row
            if selectedMeshIndex == idx { return }
            tools.setGlbPreviewSelectedMeshIndex(idx)
            tools.enqueue(.glbPreviewSelectMesh(index: idx))
            statusLabel.stringValue = "Selected mesh #\(idx)"
        }
    }
}
```

## 修改 4：`MotionEditorToolEvents` / `MotionEditorToolState` 增加 `GLB` 面板最小桥接

### 修改前

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolEvents.swift
// 函数: MotionEditorToolEvent
// 作用: 修改前 ToolEvent 只有 gizmo / FBX 相关事件，没有 GLB 面板自己的 clear / select 通道
enum MotionEditorToolEvent: Equatable {
    case gizmoSliderBegan(axis: MotionEditorGizmoAxis)
    case gizmoSliderChanged(axis: MotionEditorGizmoAxis, valueDeg: Float)
    case gizmoSliderEnded(axis: MotionEditorGizmoAxis)

    case fbxImportRunA2_2A
    case fbxImportClearLog
    case fbxPreviewScaleCommit
    case fbxPreviewSkinnedEnabledCommit
    case fbxPreviewAutoTestPoseEnabledCommit
    case fbxPreviewShadingModeCommit
    case fbxPreviewLightingPresetCommit
    case fbxPreviewBackfaceCullingCommit
    case fbxPreviewSelectMesh(index: Int)
}
```

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolState.swift
// 函数: glb 相关字段不存在
// 作用: 修改前 ToolState 只有 FBX import log、FBX preview mesh list、FBX selected mesh，没有 GLB panel 自己的日志和 mesh 观察者
final class MotionEditorToolState {
    private var fbxImportLogLines: [String] = []
    private var fbxImportLogTextCache: String = ""

    struct FbxPreviewMeshListItem: Equatable {
        var index: Int
        var resourceName: String
        var displayName: String
        var triangleCount: Int
    }

    private var fbxPreviewMeshList: [FbxPreviewMeshListItem] = []
    private var fbxPreviewSelectedMeshIndex: Int? = nil

    var onFbxImportLogTextChanged: ((String) -> Void)?
    var onFbxPreviewMeshListChanged: (([FbxPreviewMeshListItem]) -> Void)?
    var onFbxPreviewSelectedMeshIndexChanged: ((Int?) -> Void)?
}
```

### 修改后

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolEvents.swift
// 函数: MotionEditorToolEvent
// 作用: 为 GLB 面板补最小事件桥，只负责清空日志和选择 mesh，不提前侵入方案2的 render / asset contract
enum MotionEditorToolEvent: Equatable {
    case gizmoSliderBegan(axis: MotionEditorGizmoAxis)
    case gizmoSliderChanged(axis: MotionEditorGizmoAxis, valueDeg: Float)
    case gizmoSliderEnded(axis: MotionEditorGizmoAxis)

    case fbxImportRunA2_2A
    case fbxImportClearLog
    case fbxPreviewScaleCommit
    case fbxPreviewSkinnedEnabledCommit
    case fbxPreviewAutoTestPoseEnabledCommit
    case fbxPreviewShadingModeCommit
    case fbxPreviewLightingPresetCommit
    case fbxPreviewBackfaceCullingCommit
    case fbxPreviewSelectMesh(index: Int)

    case glbPreviewClearLog
    case glbPreviewSelectMesh(index: Int)
}
```

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolState.swift
// 函数: getGlbPreviewLogText(), clearGlbPreviewLog(), appendGlbPreviewLogLine(), setGlbPreviewMeshList(_), setGlbPreviewSelectedMeshIndex(_)
// 作用: 为 GLB panel 增加独立日志 ring buffer、mesh 列表、选中 mesh，以及 UI observer 钩子
final class MotionEditorToolState {
    private var glbPreviewLogLines: [String] = []
    private var glbPreviewLogTextCache: String = ""
    private var glbPreviewLogMaxLines: Int = 2000

    struct GlbPreviewMeshListItem: Equatable {
        var index: Int
        var resourceName: String
        var displayName: String
        var triangleCount: Int
    }

    private var glbPreviewMeshList: [GlbPreviewMeshListItem] = []
    private var glbPreviewSelectedMeshIndex: Int? = nil

    var onGlbPreviewLogTextChanged: ((String) -> Void)?
    var onGlbPreviewMeshListChanged: (([GlbPreviewMeshListItem]) -> Void)?
    var onGlbPreviewSelectedMeshIndexChanged: ((Int?) -> Void)?

    func getGlbPreviewLogText() -> String { /* ... */ }
    func clearGlbPreviewLog() { /* ... */ }
    func appendGlbPreviewLogLine(_ line: String) { /* ... */ }
    func getGlbPreviewMeshList() -> [GlbPreviewMeshListItem] { /* ... */ }
    func setGlbPreviewMeshList(_ list: [GlbPreviewMeshListItem]) { /* ... */ }
    func getGlbPreviewSelectedMeshIndex() -> Int? { /* ... */ }
    func setGlbPreviewSelectedMeshIndex(_ idx: Int?) { /* ... */ }
}
```

## 修改 5：`MainShellViewController_macOS` 把 `GLB` 面板接入左侧 sidebar 装配

### 修改前

```swift
// 文件路径: GameEngine_Ver_1/MainShell/Platforms/macOS/MainShellViewController_macOS.swift
// 函数: currentSidebarPanelContainer(for:), onToolbarSelectTool(engine:tool:)
// 作用: 修改前 shell 只会在 gizmo / fbx 两种 panel 之间切换，没有 GLB 容器，也没有 GLB 的 sidebar 路由
private var toolbarView: MotionEditorToolbarView_macOS?
private var gizmoPanelContainer: NSView?
private var fbxPanelContainer: NSView?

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

private func onToolbarSelectTool(engine: MotionEditorEngine, tool: MotionEditorSidebarTool) {
    // ... 切换 activeSidebarTool
    switch tool {
    case .gizmo:
        break
    case .fbx:
        engine.tools.appendFbxImportLogLine("[UI] tap FBX button")
        engine.tools.enqueue(.fbxImportRunA2_2A)
    }
}
```

### 修改后

```swift
// 文件路径: GameEngine_Ver_1/MainShell/Platforms/macOS/MainShellViewController_macOS.swift
// 函数: terminateEditorEngine(), currentSidebarPanelContainer(for:), ensureGlbPanelContainer(for:), onToolbarSelectTool(engine:tool:)
// 作用: shell 新增 GLB panel 容器，并把它纳入与 Gizmo / FBX 相同的 sidebar 组装流程
private var toolbarView: MotionEditorToolbarView_macOS?
private var gizmoPanelContainer: NSView?
private var glbPanelContainer: NSView?
private var fbxPanelContainer: NSView?

private func terminateEditorEngine() {
    // ... 其他清理保持不变
    gizmoPanelContainer = nil
    glbPanelContainer = nil
    fbxPanelContainer = nil
}

private func currentSidebarPanelContainer(for engine: MotionEditorEngine) -> NSView? {
    switch engine.layoutState.activeSidebarTool {
    case .gizmo:
        return ensureGizmoPanelContainer(for: engine)
    case .glb:
        return ensureGlbPanelContainer(for: engine)
    case .fbx:
        return ensureFbxPanelContainer(for: engine)
    case nil:
        return nil
    }
}

private func ensureGlbPanelContainer(for engine: MotionEditorEngine) -> NSView {
    if let existing = glbPanelContainer {
        return existing
    }

    let container = NSView()
    let panel = MotionEditorGlbPanelView_macOS(tools: engine.tools)
    panel.onRequestClose = { [weak self, weak engine] in
        guard let self, let engine else { return }
        engine.layoutState.closeSidebarPanel()
        self.configureEditorShell(for: engine, animated: false)
    }

    glbPanelContainer = container
    return container
}

private func onToolbarSelectTool(engine: MotionEditorEngine, tool: MotionEditorSidebarTool) {
    // ... 统一切换 activeSidebarTool
    switch tool {
    case .gizmo:
        break
    case .glb:
        break
    case .fbx:
        engine.tools.appendFbxImportLogLine("[UI] tap FBX button")
        engine.tools.enqueue(.fbxImportRunA2_2A)
    }
}
```

## 修改 6：`MotionEditorPhase1Runtime` 只读解析默认 `GLB`，把 mesh 列表和日志回填给新 panel

### 修改前

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: tick(ctx:), makeFrame(...)
// 作用: 修改前 runtime 会使用默认 GLB 做 gizmo / render，但没有把任何 GLB mesh 元信息回填给 panel，也仍然直接写死字符串 "fbx-nier"
final class MotionEditorPhase1Runtime: MotionEditorRuntime {
    func tick(ctx: MotionEditorHostFrameContext) -> RenderFrame {
        let toolEvents = ctx.tools.drainEvents()

        _ = gizmoController.ensureSkeletonLoadedIfNeeded(
            assets: ctx.assets,
            resource: .glb(name: "fbx-nier")
        )
        _ = gizmoController.ensureSkeletonLinesLoadedIfNeeded(
            assets: ctx.assets,
            resource: .glb(name: "fbx-nier")
        )

        for e in toolEvents {
            switch e {
            case .fbxImportRunA2_2A:
                runFbxImportA2_2A(tools: ctx.tools, assets: ctx.assets)
            case .fbxPreviewSelectMesh:
                break
            case .gizmoSliderBegan, .gizmoSliderChanged, .gizmoSliderEnded:
                break
            }
        }
    }

    private func makeFrame(...) -> RenderFrame {
        let item = RenderItem(
            mesh: .glb(name: "fbx-nier"),
            shading: .litLambert,
            modelMatrix: matrix_identity_float4x4
        )
    }
}
```

### 修改后

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: ensureGlbPreviewSnapshotLoaded(tools:assets:), loadGlbPreviewSnapshot(resourceName:assets:), tick(ctx:), appendGlbPreviewSelectionLog(entry:tools:prefix:)
// 作用: 前置阶段先复用 AssetManager 已有的 GLB chunk 解析能力，只读提取 scene / node / mesh / primitive / accessor 信息，回填给 GLB panel 使用
final class MotionEditorPhase1Runtime: MotionEditorRuntime {
    private let defaultCharacterGlbName = "fbx-nier"

    private struct GlbPreviewMeshEntry {
        var index: Int
        var resourceName: String
        var displayName: String
        var triangleCount: Int
        var nodeName: String
        var meshName: String
        var meshIndex: Int
        var primitiveIndex: Int
        var vertexCount: Int
        var indexCount: Int
    }

    private func ensureGlbPreviewSnapshotLoaded(
        tools: MotionEditorToolState,
        assets: AssetManager
    ) {
        let resourceName = defaultCharacterGlbName
        if glbPreviewSnapshotLoadedForResourceName == resourceName {
            return
        }

        guard let snapshot = loadGlbPreviewSnapshot(resourceName: resourceName, assets: assets) else {
            tools.appendGlbPreviewLogLine("[GLBPanel] failed to inspect \(resourceName).glb")
            return
        }

        glbPreviewMeshes = snapshot.entries
        tools.setGlbPreviewMeshList(snapshot.meshList)
        tools.setGlbPreviewSelectedMeshIndex(snapshot.entries.isEmpty ? nil : 0)

        for line in snapshot.logLines {
            tools.appendGlbPreviewLogLine(line)
        }
    }

    private func loadGlbPreviewSnapshot(
        resourceName: String,
        assets: AssetManager
    ) -> (
        entries: [GlbPreviewMeshEntry],
        meshList: [MotionEditorToolState.GlbPreviewMeshListItem],
        logLines: [String]
    )? {
        guard let glb = assets.getOrLoadGlbChunks(resourceName: resourceName) else {
            return nil
        }
        guard let root = try? JSONDecoder().decode(GlbPanelRoot.self, from: glb.json) else {
            return nil
        }

        // ... 遍历 scene -> node -> mesh -> primitive，过滤 triangle primitive，
        //     再从 accessor.count 计算 vertex / index / triangle 信息
        return (entries: entries, meshList: meshList, logLines: logLines)
    }

    func tick(ctx: MotionEditorHostFrameContext) -> RenderFrame {
        let toolEvents = ctx.tools.drainEvents()
        ensureGlbPreviewSnapshotLoaded(tools: ctx.tools, assets: ctx.assets)

        _ = gizmoController.ensureSkeletonLoadedIfNeeded(
            assets: ctx.assets,
            resource: .glb(name: defaultCharacterGlbName)
        )
        _ = gizmoController.ensureSkeletonLinesLoadedIfNeeded(
            assets: ctx.assets,
            resource: .glb(name: defaultCharacterGlbName)
        )

        for e in toolEvents {
            switch e {
            case .glbPreviewClearLog:
                ctx.tools.clearGlbPreviewLog()
            case .glbPreviewSelectMesh(let idx):
                glbPreviewSelectedMeshIndex = idx
                ctx.tools.setGlbPreviewSelectedMeshIndex(idx)
                if idx >= 0, idx < glbPreviewMeshes.count {
                    appendGlbPreviewSelectionLog(entry: glbPreviewMeshes[idx], tools: ctx.tools)
                }
            default:
                break
            }
        }
    }

    private func makeFrame(...) -> RenderFrame {
        let item = RenderItem(
            mesh: .glb(name: defaultCharacterGlbName),
            shading: .litLambert,
            modelMatrix: matrix_identity_float4x4
        )
    }
}
```

## 验证

### Lints

- 对本次改动文件执行 `ReadLints`，结果为：`No linter errors found.`

### 构建命令

```bash
# 文件路径: /Users/shaun/Library/Mobile Documents/com~apple~CloudDocs/Develop/GameEngine_Ver_1
# 函数: xcodebuild build
# 作用: 验证本次 GLB 前置阶段改动是否引入新的编译问题
DEVELOPER_DIR="/Applications/Xcode.app/Contents/Developer" xcodebuild -project "GameEngine_Ver_1.xcodeproj" -scheme "GameEngine_Ver_1" -configuration Debug -derivedDataPath "./.build/DerivedData" build
```

### 构建结果

- `xcodebuild` 已进入正常编译流程，并复制了 `fbx-nier.glb`、`2A.fbx` 等资源。
- 本次没有暴露新的 Swift 编译错误。
- 最终失败点仍然是现有环境问题，而不是这次代码修改：
  - `cannot execute tool 'metal' due to missing Metal Toolchain`

## 当前边界说明

这次记录对应的是“前置阶段”，因此当前行为边界如下：

- `GLB` 面板展示的是对默认 `GLB` 资源的只读检查结果，不是最终的 character/document 真源。
- `GLB` 面板里的 mesh 选择，目前只更新 panel 选中态和日志，不驱动 `Renderer` 切换子 mesh。
- `RenderMeshResource`、`AssetManager cache key`、`RuntimeSkeletalAssetFacts(meshEntries[])` 等真正的多 mesh 合同，留给后续 `方案2 phase0/phase1/phase2` 继续推进。
