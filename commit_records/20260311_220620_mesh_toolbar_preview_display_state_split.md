# 20260311_220620_mesh_toolbar_preview_display_state_split

## 背景

这次记录对应的是一组连续调整，目标有两个：

- 在 `macOS MotionEditor` 左侧工具条里，新增一个和 `FBX`、`GLB`、`Gizmo` 同级的 `Mesh` 独立面板入口。
- 把 `Shading`、`Lighting`、`Backface Culling` 这组 mesh 显示控制，从 `FBX` 面板里的 source 专属控件，提升成按 `PreviewSource` 管理的通用显示状态。

这次实现采用的是之前确定的 `方案1 + 方案4`：

1. 新增 `Mesh` 独立 sidebar panel。
2. 把原先 `fbxPreview*` 里的显示参数拆成 `PreviewDisplayState`，按 `glb/fbx` 分别保存。

## 时间戳来源

```bash
# 文件路径: system date
# 函数: shell command
# 作用: 生成本次 commit record 的时间戳前缀
date +"%Y%m%d_%H%M%S"
```

执行结果：`20260311_220620`

## 涉及文件

- `GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolState.swift`
- `GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolEvents.swift`
- `GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift`
- `GameEngine_Ver_1/MotionEditorApp/Engine/MotionEditorLayoutState.swift`
- `GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorToolbarView_macOS.swift`
- `GameEngine_Ver_1/MainShell/Platforms/macOS/MainShellViewController_macOS.swift`
- `GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorFbxImportPanelView_macOS.swift`
- `GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorMeshPanelView_macOS.swift`（新文件）

## 修改前的核心问题

修改前主要有三层耦合：

1. `Shading / Lighting / Backface Culling` 明明是 mesh display 控件，但 UI 上被塞在 `FBX` 面板里。
2. `MotionEditorToolState` 虽然已经有 `activePreviewSource` 和按 source 分开的 mesh/log/selection，但显示状态仍然是 `fbxPreview*` 顶层字段。
3. `Runtime` 并没有真正把 lighting 做成 active-source 语义，组帧时仍然直接使用 `fbxPreviewLightingRig()`。

所以修改前的问题不是“少一个按钮”，而是“显示控制被错误地绑定到了 FBX source 语义”。

## 修改 1：把显示状态从 `FBX-only` 提升成按 source 存储的 `PreviewDisplayState`

### 修改前

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolState.swift
// 函数: MotionEditorToolState 类型定义与成员区
// 作用: 修改前 mesh display 的枚举和状态字段都直接挂在 FBX 顶层，GLB 没有对等状态容器
enum FbxPreviewShadingMode: String, Equatable, CaseIterable {
    case solidSmooth
    case solidFlat
    case unlit
    case matcap
    case normalDebug
}

enum FbxPreviewLightingPreset: String, Equatable, CaseIterable {
    case headlight
    case boostedHeadlight
    case threePointPreview
}

private var activePreviewSource: PreviewSource = .glb
private var glbPreviewState = PreviewPanelState()
private var fbxPreviewState = PreviewPanelState()

private var fbxPreviewScale: Float = 1.0
private var fbxPreviewSkinnedEnabled: Bool = false
private var fbxPreviewSkeletonEditableEnabled: Bool = true
private var fbxPreviewAutoTestPoseEnabled: Bool = false
private var fbxPreviewShadingMode: FbxPreviewShadingMode = .solidSmooth
private var fbxPreviewLightingPreset: FbxPreviewLightingPreset = .boostedHeadlight
private var fbxPreviewBackfaceCullingEnabled: Bool = true
```

### 修改后

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolState.swift
// 函数: MotionEditorToolState 类型定义与成员区
// 作用: 修改后把 scale/skinning/shading/lighting/backface 收敛到按 PreviewSource 保存的 PreviewDisplayState
enum PreviewSource: String, Equatable, CaseIterable {
    case glb
    case fbx
}

enum PreviewShadingMode: String, Equatable, CaseIterable {
    case solidSmooth
    case solidFlat
    case unlit
    case matcap
    case normalDebug
}

enum PreviewLightingPreset: String, Equatable, CaseIterable {
    case headlight
    case boostedHeadlight
    case threePointPreview
}

struct PreviewDisplayState: Equatable {
    var scale: Float
    var skinningEnabled: Bool
    var shadingMode: PreviewShadingMode
    var lightingPreset: PreviewLightingPreset
    var backfaceCullingEnabled: Bool

    static func `default`(for source: PreviewSource) -> PreviewDisplayState {
        switch source {
        case .glb:
            return PreviewDisplayState(
                scale: 1.0,
                skinningEnabled: true,
                shadingMode: .solidSmooth,
                lightingPreset: .boostedHeadlight,
                backfaceCullingEnabled: true
            )
        case .fbx:
            return PreviewDisplayState(
                scale: 1.0,
                skinningEnabled: false,
                shadingMode: .solidSmooth,
                lightingPreset: .boostedHeadlight,
                backfaceCullingEnabled: true
            )
        }
    }
}

typealias FbxPreviewShadingMode = PreviewShadingMode
typealias FbxPreviewLightingPreset = PreviewLightingPreset

private var activePreviewSource: PreviewSource = .glb
private var glbPreviewState = PreviewPanelState()
private var fbxPreviewState = PreviewPanelState()
private var previewDisplayStateBySource: [PreviewSource: PreviewDisplayState] = [
    .glb: PreviewDisplayState.default(for: .glb),
    .fbx: PreviewDisplayState.default(for: .fbx),
]
```

### 兼容层调整

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolState.swift
// 函数: getFbxPreviewScale() / setFbxPreviewScale(_: ) / getFbxPreviewShadingMode() / setFbxPreviewShadingMode(_: )
// 作用: 保留旧 FBX API，对 iOS 和旧 FBX 面板做兼容转发，内部实际落到 PreviewDisplayState(.fbx)
func getFbxPreviewScale() -> Float {
    getPreviewScale(source: .fbx)
}

func setFbxPreviewScale(_ scale: Float) {
    setPreviewScale(scale, source: .fbx)
}

func getFbxPreviewShadingMode() -> FbxPreviewShadingMode {
    getPreviewShadingMode(source: .fbx)
}

func setFbxPreviewShadingMode(_ mode: FbxPreviewShadingMode) {
    setPreviewShadingMode(mode, source: .fbx)
}

func getPreviewDisplayState(source: PreviewSource? = nil) -> PreviewDisplayState {
    lock.lock(); defer { lock.unlock() }
    let resolved = source ?? activePreviewSource
    return previewDisplayStateUnlocked(for: resolved)
}

func setPreviewDisplayState(_ state: PreviewDisplayState, source: PreviewSource? = nil) {
    let (resolved, oldState, newState, changed): (PreviewSource, PreviewDisplayState, PreviewDisplayState, Bool) = {
        lock.lock(); defer { lock.unlock() }
        let resolved = source ?? activePreviewSource
        let oldState = previewDisplayStateUnlocked(for: resolved)
        let newState = sanitizedPreviewDisplayState(state, fallback: oldState)
        if oldState == newState {
            return (resolved, oldState, oldState, false)
        }
        setPreviewDisplayStateUnlocked(newState, for: resolved)
        return (resolved, oldState, newState, true)
    }()
    guard changed else { return }
    notifyPreviewDisplayStateChanged(source: resolved, oldState: oldState, newState: newState)
}
```

### 说明

- 现在 `display state` 已经是 `source -> state` 的结构，不再只有 `FBX` 有显示参数。
- 旧的 `FbxPreview*` API 仍然保留，所以 `iOS` 现有 `FBX` 面板不需要跟着本次一起改 UI。

## 修改 2：新增通用的 display commit 事件，并把 runtime 切到 active-source display state

### 修改前

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolEvents.swift
// 函数: MotionEditorToolEvent 类型定义
// 作用: 修改前只有 FBX 专属的 shading/lighting/backface commit，没有 source 级 display commit
case fbxPreviewScaleCommit
case fbxPreviewSkinnedEnabledCommit
case fbxPreviewSkeletonEditableEnabledCommit
case fbxPreviewAutoTestPoseEnabledCommit
case fbxPreviewShadingModeCommit
case fbxPreviewLightingPresetCommit
case fbxPreviewBackfaceCullingCommit
```

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: activePreviewUniformScale() / activePreviewShadingMode() / activePreviewBackfaceCullingEnabled() / makeFrame(...)
// 作用: 修改前 shading/backface 只有 GLB 硬编码默认值，lighting 更是直接走 fbxPreviewLightingRig()
private func activePreviewUniformScale() -> Float {
    switch activePreviewSource {
    case .glb:
        return 1.0
    case .fbx:
        return fbxPreviewMeshScale
    }
}

private func activePreviewShadingMode() -> MeshShadingMode {
    switch activePreviewSource {
    case .glb:
        return .litLambert
    case .fbx:
        return fbxPreviewMeshShadingMode()
    }
}

private func activePreviewBackfaceCullingEnabled() -> Bool {
    switch activePreviewSource {
    case .glb:
        return true
    case .fbx:
        return fbxPreviewBackfaceCullingEnabled
    }
}

let lighting = fbxPreviewLightingRig()
```

### 修改后

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolEvents.swift
// 函数: MotionEditorToolEvent 类型定义
// 作用: 修改后新增 previewDisplayStateCommit(source)，让 Mesh 面板和旧 FBX 面板都能把 source 级显示状态提交到 runtime
case fbxPreviewScaleCommit
case fbxPreviewSkinnedEnabledCommit
case fbxPreviewSkeletonEditableEnabledCommit
case fbxPreviewAutoTestPoseEnabledCommit
case previewDisplayStateCommit(source: MotionEditorToolState.PreviewSource)
case fbxPreviewShadingModeCommit
case fbxPreviewLightingPresetCommit
case fbxPreviewBackfaceCullingCommit
```

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: previewDisplayState(for:) / activePreviewDisplayState() / activePreviewLightingRig()
// 作用: 修改后 runtime 从 source -> PreviewDisplayState 读取统一的 scale/shading/lighting/backface/skinning
private func previewDisplayState(
    for source: MotionEditorToolState.PreviewSource
) -> MotionEditorToolState.PreviewDisplayState {
    previewDisplayStateBySource[source] ?? MotionEditorToolState.PreviewDisplayState.default(for: source)
}

private func activePreviewDisplayState() -> MotionEditorToolState.PreviewDisplayState {
    previewDisplayState(for: activePreviewSource)
}

private func activePreviewUniformScale() -> Float {
    activePreviewDisplayState().scale
}

private func activePreviewShadingMode() -> MeshShadingMode {
    switch activePreviewDisplayState().shadingMode {
    case .solidSmooth:
        return .litLambert
    case .solidFlat:
        return .flatLambert
    case .unlit:
        return .unlitVertexColor
    case .matcap:
        return .matcap
    case .normalDebug:
        return .normalDebug
    }
}

private func activePreviewLightingRig() -> RenderLightingRig {
    switch activePreviewDisplayState().lightingPreset {
    case .headlight:
        return RenderLightingRig.headlightPoint()
    case .boostedHeadlight:
        return RenderLightingRig.boostedPreviewHeadlight()
    case .threePointPreview:
        return RenderLightingRig.threePointPreview()
    }
}

private func activePreviewBackfaceCullingEnabled() -> Bool {
    activePreviewDisplayState().backfaceCullingEnabled
}

private func activePreviewMeshSkinningEnabled() -> Bool {
    activePreviewDisplayState().skinningEnabled
}
```

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: tick(ctx:)
// 作用: 修改后优先处理通用 previewDisplayStateCommit，并在组帧时用 activePreviewLightingRig()，不再硬绑 FBX lighting
case .previewDisplayStateCommit(let source):
    let result = refreshPreviewDisplayStateCache(tools: ctx.tools, source: source)
    guard result.changed else { break }
    if result.old.shadingMode != result.new.shadingMode {
        appendPreviewDiagLine(
            "[PreviewDisplay] shading=\(result.new.shadingMode.rawValue)",
            source: source,
            tools: ctx.tools
        )
    }
    if result.old.lightingPreset != result.new.lightingPreset {
        appendPreviewDiagLine(
            "[PreviewDisplay] lighting=\(result.new.lightingPreset.rawValue)",
            source: source,
            tools: ctx.tools
        )
    }

let lighting = activePreviewLightingRig()
```

### 说明

- 这一段是本次“从根因上拆耦合”的核心。
- 修完后，`GLB` 和 `FBX` 的显示状态都可以独立保存，不再共享 `FBX lighting` 的隐式默认行为。

## 修改 3：macOS shell 新增 `Mesh` sidebar tool，与 `FBX/GLB/Gizmo` 同级

### 修改前

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/Engine/MotionEditorLayoutState.swift
// 函数: MotionEditorSidebarTool 类型定义
// 作用: 修改前 sidebar tool 只有三种，没有 Mesh 独立入口
enum MotionEditorSidebarTool: String, Equatable {
    case gizmo
    case glb
    case fbx
}
```

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorToolbarView_macOS.swift
// 函数: setActiveTool(_:) / buildUI()
// 作用: 修改前工具条只有 G / FBX / GLB 三个按钮，没有 Mesh button
func setActiveTool(_ tool: MotionEditorSidebarTool?) {
    gizmoButton.state = (tool == .gizmo) ? .on : .off
    glbButton.state = (tool == .glb) ? .on : .off
    fbxButton.state = (tool == .fbx) ? .on : .off
}

fbxButton.target = self
fbxButton.action = #selector(onFbxClicked(_:))
stack.addArrangedSubview(fbxButton)

glbButton.target = self
glbButton.action = #selector(onGlbClicked(_:))
stack.addArrangedSubview(glbButton)
```

### 修改后

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/Engine/MotionEditorLayoutState.swift
// 函数: MotionEditorSidebarTool 类型定义
// 作用: 修改后把 Mesh 纳入和 FBX/GLB/Gizmo 同一条 sidebar panel 路由
enum MotionEditorSidebarTool: String, Equatable {
    case gizmo
    case glb
    case fbx
    case mesh
}
```

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorToolbarView_macOS.swift
// 函数: setActiveTool(_:) / buildUI() / onMeshClicked(_:)
// 作用: 修改后工具条新增 Mesh 按钮，并且 active 状态同步支持 .mesh
private let meshButton: NSButton = {
    MotionEditorToolbarView_macOS.makeToolButton(title: "Mesh", toolTip: "Mesh Display")
}()

func setActiveTool(_ tool: MotionEditorSidebarTool?) {
    gizmoButton.state = (tool == .gizmo) ? .on : .off
    glbButton.state = (tool == .glb) ? .on : .off
    fbxButton.state = (tool == .fbx) ? .on : .off
    meshButton.state = (tool == .mesh) ? .on : .off
}

meshButton.target = self
meshButton.action = #selector(onMeshClicked(_:))
stack.addArrangedSubview(meshButton)

@objc private func onMeshClicked(_ sender: NSButton) {
    _ = sender
    onSelectTool?(.mesh)
}
```

### 说明

- 到这一步，`Mesh` 已经是一个真正的 toolbar tool，而不是临时弹出的 action。
- 工具条职责仍然保持不变：只做 panel 路由，不直接做复杂显示逻辑。

## 修改 4：`MainShellViewController_macOS` 新增 `Mesh` 面板容器与路由

### 修改前

```swift
// 文件路径: GameEngine_Ver_1/MainShell/Platforms/macOS/MainShellViewController_macOS.swift
// 函数: currentSidebarPanelContainer(for:) / onToolbarSelectTool(engine:tool:)
// 作用: 修改前 panel host 只能在 gizmo/glb/fbx 三者之间切换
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
```

### 修改后

```swift
// 文件路径: GameEngine_Ver_1/MainShell/Platforms/macOS/MainShellViewController_macOS.swift
// 函数: ensureMeshPanelContainer(for:) / currentSidebarPanelContainer(for:) / onToolbarSelectTool(engine:tool:)
// 作用: 修改后 MainShell 懒加载并缓存 Mesh panel，点击 Mesh 工具条按钮时只切 panel，不改变 active preview source
private var meshPanelContainer: NSView?

private func currentSidebarPanelContainer(for engine: MotionEditorEngine) -> NSView? {
    switch engine.layoutState.activeSidebarTool {
    case .gizmo:
        return ensureGizmoPanelContainer(for: engine)
    case .glb:
        return ensureGlbPanelContainer(for: engine)
    case .fbx:
        return ensureFbxPanelContainer(for: engine)
    case .mesh:
        return ensureMeshPanelContainer(for: engine)
    case nil:
        return nil
    }
}

private func ensureMeshPanelContainer(for engine: MotionEditorEngine) -> NSView {
    if let existing = meshPanelContainer {
        return existing
    }

    let container = NSView()
    container.translatesAutoresizingMaskIntoConstraints = false

    let panel = MotionEditorMeshPanelView_macOS(tools: engine.tools)
    panel.translatesAutoresizingMaskIntoConstraints = false
    panel.onRequestClose = { [weak self, weak engine] in
        guard let self, let engine else { return }
        engine.layoutState.closeSidebarPanel()
        self.configureEditorShell(for: engine, animated: false)
    }
    container.addSubview(panel)
    meshPanelContainer = container
    return container
}

case .mesh:
    engine.tools.appendPreviewLogLine(
        "[UIToolbarDiag] select=Mesh sourceBefore=\(previewSourceBefore.rawValue) selectedMeshBefore=\(selectedMeshBefore) selectedJointBefore=\(selectedJointBefore) action=inspectDisplay",
        source: previewSourceBefore
    )
```

### 说明

- `Mesh` 不是新的 `PreviewSource`，只是新的 `sidebar tool`。
- 因此点击 `Mesh` 时不会把 source 从 `glb/fbx` 改掉，而是始终查看“当前 source 的显示状态”。

## 修改 5：新增独立的 `MotionEditorMeshPanelView_macOS`

### 修改前

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorMeshPanelView_macOS.swift
// 函数: 文件不存在
// 作用: 修改前没有独立 Mesh panel，用户只能去 FBX 面板里调 mesh display
// 不存在独立文件
```

### 修改后

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorMeshPanelView_macOS.swift
// 函数: init(tools:) / buildUI() / updateDisplayState(status:mutate:)
// 作用: 修改后 Mesh panel 成为当前 active preview source 的统一显示控制面板
final class MotionEditorMeshPanelView_macOS: NSView {
    private let tools: MotionEditorToolState

    private let sourceLabel = NSTextField(labelWithString: "")
    private let shadingPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let lightingPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let cullingCheck = NSButton(checkboxWithTitle: "Backface Culling", target: nil, action: nil)

    init(tools: MotionEditorToolState) {
        self.tools = tools
        super.init(frame: .zero)
        wantsLayer = true
        buildUI()

        tools.onActivePreviewSourceChanged = { [weak self] source in
            DispatchQueue.main.async {
                guard let self else { return }
                self.setSourceUI(source)
                self.setDisplayUI(self.tools.getPreviewDisplayState(source: source))
            }
        }
        tools.onPreviewDisplayStateChanged = { [weak self] source, state in
            DispatchQueue.main.async {
                guard let self else { return }
                if self.tools.getActivePreviewSource() == source {
                    self.setSourceUI(source)
                    self.setDisplayUI(state)
                }
            }
        }
    }

    private func updateDisplayState(
        status: String,
        mutate: (inout MotionEditorToolState.PreviewDisplayState) -> Void
    ) {
        let source = tools.getActivePreviewSource()
        var state = tools.getPreviewDisplayState(source: source)
        mutate(&state)
        tools.setPreviewDisplayState(state, source: source)
        tools.enqueue(.previewDisplayStateCommit(source: source))
        statusLabel.stringValue = status
    }
}
```

### 说明

- 这个文件是本次新增的核心 UI。
- 第一版只承载 `Shading`、`Lighting`、`Backface Culling`，刻意不把 `Scale / Skeleton Editable / Test Pose` 一起搬过来，避免本轮 scope 膨胀。

## 修改 6：`FBX` 面板移除显示控件，回归 source/import 面板职责

### 修改前

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorFbxImportPanelView_macOS.swift
// 函数: 成员区 / buildUI() / onShadingChanged() / onLightingChanged() / onBackfaceCullingToggled()
// 作用: 修改前 FBX 面板同时承载 import、preview behavior、mesh display 三种不同职责
private let cullingCheck = NSButton(checkboxWithTitle: "Backface Culling", target: nil, action: nil)
private let shadingLabel = NSTextField(labelWithString: "Shading")
private let shadingPopup = NSPopUpButton(frame: .zero, pullsDown: false)
private let lightingLabel = NSTextField(labelWithString: "Lighting")
private let lightingPopup = NSPopUpButton(frame: .zero, pullsDown: false)

let behaviorToggleRow = NSStackView(views: [testPoseCheck, cullingCheck])

stack.addArrangedSubview(shadingRow)
stack.addArrangedSubview(lightingRow)

@objc private func onShadingChanged() {
    let mode: MotionEditorToolState.FbxPreviewShadingMode = {
        switch shadingPopup.indexOfSelectedItem {
        case 1: return .solidFlat
        case 2: return .unlit
        case 3: return .matcap
        case 4: return .normalDebug
        default: return .solidSmooth
        }
    }()
    tools.setFbxPreviewShadingMode(mode)
    tools.enqueue(.fbxPreviewShadingModeCommit)
}
```

### 修改后

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorFbxImportPanelView_macOS.swift
// 函数: buildUI()
// 作用: 修改后 FBX 面板只保留 import/preview/source 专属控件，并显式提示用户去 Mesh 面板调显示参数
let previewToggleRow = NSStackView(views: [skinnedCheck, skeletonEditableCheck])
let behaviorToggleRow = NSStackView(views: [testPoseCheck])
let togglesStack = NSStackView(views: [previewToggleRow, behaviorToggleRow])

let displayHintLabel = NSTextField(labelWithString: "Display controls moved to the Mesh panel.")
displayHintLabel.font = NSFont.systemFont(ofSize: 11, weight: .regular)
displayHintLabel.textColor = .secondaryLabelColor
displayHintLabel.lineBreakMode = .byWordWrapping
displayHintLabel.maximumNumberOfLines = 2

stack.addArrangedSubview(title)
stack.addArrangedSubview(row)
stack.addArrangedSubview(scaleRow)
stack.addArrangedSubview(togglesStack)
stack.addArrangedSubview(displayHintLabel)
stack.addArrangedSubview(statusLabel)
stack.addArrangedSubview(split)
```

### 说明

- `FBX` 面板里不再出现 `Shading / Lighting / Backface Culling`。
- `FBX` 面板的职责被重新收敛成：
  - 资源导入入口
  - `FBX` source 专属参数
  - mesh 列表
  - log

## 结果总结

这次改动完成之后，结构上已经变成：

1. `Mesh` 负责显示控制。
2. `FBX` 负责导入与 `FBX` source 专属参数。
3. `MotionEditorToolState` 用 `PreviewDisplayState` 承载 `glb/fbx` 两套独立的显示状态。
4. `MotionEditorPhase1Runtime` 用 active-source 方式读取 `scale / shading / lighting / backface / skinning`。

这意味着：

- `Mesh` 面板已经不再是“把 FBX 里的几个控件挪位置”，而是一个真正的独立 display 面板。
- `GLB` 和 `FBX` 的显示状态可以各自保存，不再共享 `FBX lighting` 的隐式运行时行为。

## 验证情况

### 1. 时间戳命令

```bash
# 文件路径: system date
# 函数: shell command
# 作用: 生成 commit record 文件名前缀
date +"%Y%m%d_%H%M%S"
```

结果：`20260311_220620`

### 2. 已编辑文件的 lints

- `ReadLints` 针对本次修改过的 `Swift` 文件检查后，没有新增 linter 报错。

### 3. 全量 Swift 静态检查

```bash
# 文件路径: workspace root
# 函数: shell command
# 作用: 用 swiftc 做全量 typecheck，确认本次改动没有引入新的语法或类型错误
SDK=$(xcrun --show-sdk-path --sdk macosx) && \
python3 -c 'import glob, subprocess, sys; files=glob.glob("GameEngine_Ver_1/**/*.swift", recursive=True); cmd=["xcrun","swiftc","-typecheck","-sdk",sys.argv[1],"-target","arm64-apple-macos14.0","-module-name","GameEngine_Ver_1",*files]; raise SystemExit(subprocess.call(cmd))' "$SDK"
```

结果说明：

- 这次改动本身没有再暴露出新的 `ToolState / Runtime / macOS panel` 编译错误。
- 全量 typecheck 仍然被仓库里已有的 `Renderer.swift` 问题阻断，报错集中在：
  - `pipelineMask`
  - `pipelineOutline`
  - `pipelineOutline1x`
  - `samplerOutline`
  - `outlineMaskTexture`
  - `outlineMaskTexWidth`
  - `outlineMaskTexHeight`

### 4. `xcodebuild`

```bash
# 文件路径: workspace root
# 函数: shell command
# 作用: 尝试直接构建 macOS scheme
xcodebuild -project "GameEngine_Ver_1.xcodeproj" -scheme "GameEngine_Ver_1" -configuration Debug -sdk macosx build
```

结果说明：

- 当前机器的 `xcode-select` 指向的是 `CommandLineTools`，不是完整 `Xcode`，所以这个命令无法继续执行。

