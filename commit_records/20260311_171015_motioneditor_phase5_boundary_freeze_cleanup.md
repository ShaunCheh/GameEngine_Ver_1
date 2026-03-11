# 20260311_171015_motioneditor_phase5_boundary_freeze_cleanup

## 背景

这次记录的是 `方案2 Phase5` 的实现。目标不是再加一条新功能链路，而是把前面 `Phase0 ~ Phase4` 已经落下来的 `GLB/FBX character` 统一运行时边界正式冻结下来，清理还残留的过渡兼容层。

这次修改主要收口了三类问题：

- `MotionEditorToolState` 里已经没有调用方的 preview 兼容 observer / getter / setter 仍然保留着。
- `MotionEditorPhase1Runtime` 里还残留“默认 GLB”命名和 `resolved ?? .glb(name: ...)` 这种旧时代 fallback。
- `AssetManager / Renderer` 虽然还保留 `.glb(name:)` 兼容 alias，但之前注释还没有明确“MotionEditor 不该再依赖它”。

## 时间戳来源

```bash
# 文件路径: system date
# 函数: shell command
# 作用: 生成本次 commit record 文件名使用的时间戳前缀
date +"%Y%m%d_%H%M%S"
```

执行结果：`20260311_171015`

## 涉及文件

- `GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolState.swift`
- `GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift`
- `GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorGlbPanelView_macOS.swift`
- `GameEngine_Ver_1/SharedHost/Assets/AssetManager.swift`
- `GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift`

## 修改 1：清理 `MotionEditorToolState` 中已无调用方的 preview 兼容壳

### 修改前

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolState.swift
// 函数: 类型别名 / observer 定义 / setActivePreviewSource(_:) / clearPreviewLog(source:) / appendPreviewLogLine(_:source:)
// 作用: 修改前 ToolState 同时保留 shared preview 真源，以及一层已经没有调用方的 generic observer / source-specific 兼容壳
struct PreviewMeshListItem: Equatable {
    var index: Int
    var meshResource: RenderMeshResource
    var displayName: String
    var triangleCount: Int
}

typealias GlbPreviewMeshListItem = PreviewMeshListItem
typealias FbxPreviewMeshListItem = PreviewMeshListItem

var onActivePreviewSourceChanged: ((PreviewSource) -> Void)?
var onPreviewLogTextChanged: ((String) -> Void)?
var onPreviewMeshListChanged: (([PreviewMeshListItem]) -> Void)?
var onPreviewSelectedMeshResourceChanged: ((RenderMeshResource?) -> Void)?
var onGlbPreviewLogTextChanged: ((String) -> Void)?
var onFbxImportLogTextChanged: ((String) -> Void)?

func setActivePreviewSource(_ source: PreviewSource) {
    let stateToPublish: PreviewPanelState? = {
        lock.lock(); defer { lock.unlock() }
        if activePreviewSource == source { return nil }
        activePreviewSource = source
        return previewStateUnlocked(for: source)
    }()
    guard let stateToPublish else { return }
    onActivePreviewSourceChanged?(source)
    onPreviewLogTextChanged?(stateToPublish.logTextCache)
    onPreviewMeshListChanged?(stateToPublish.meshList)
    onPreviewSelectedMeshResourceChanged?(stateToPublish.selectedMeshResource)
}

func clearPreviewLog(source: PreviewSource? = nil) {
    let (resolved, changed, activeAfterClear): (PreviewSource, Bool, PreviewSource) = {
        lock.lock(); defer { lock.unlock() }
        let resolved = source ?? activePreviewSource
        var state = previewStateUnlocked(for: resolved)
        if state.logLines.isEmpty, state.logTextCache.isEmpty {
            return (resolved, false, activePreviewSource)
        }
        state.logLines.removeAll(keepingCapacity: true)
        state.logTextCache = ""
        setPreviewStateUnlocked(state, for: resolved)
        return (resolved, true, activePreviewSource)
    }()
    guard changed else { return }
    if activeAfterClear == resolved {
        onPreviewLogTextChanged?("")
    }
    switch resolved {
    case .glb:
        onGlbPreviewLogTextChanged?("")
    case .fbx:
        onFbxImportLogTextChanged?("")
    }
}

func appendPreviewLogLine(_ line: String, source: PreviewSource? = nil) {
    let (resolved, activeSource, newText): (PreviewSource, PreviewSource, String?) = {
        lock.lock(); defer { lock.unlock() }
        let resolved = source ?? activePreviewSource
        var state = previewStateUnlocked(for: resolved)
        // ... 中间拼接逻辑省略 ...
        let text = state.logTextCache
        setPreviewStateUnlocked(state, for: resolved)
        return (resolved, activePreviewSource, text)
    }()

    guard let newText else { return }
    if activeSource == resolved {
        onPreviewLogTextChanged?(newText)
    }
    switch resolved {
    case .glb:
        onGlbPreviewLogTextChanged?(newText)
    case .fbx:
        onFbxImportLogTextChanged?(newText)
    }
}
```

### 修改后

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolState.swift
// 函数: shared preview state / setActivePreviewSource(_:) / clearPreviewLog(source:) / appendPreviewLogLine(_:source:)
// 作用: 修改后 ToolState 只保留仍在使用的 source-specific UI observer；active source 切换只更新真源，不再广播无人消费的 generic observer
struct PreviewMeshListItem: Equatable {
    var index: Int
    var meshResource: RenderMeshResource
    var displayName: String
    var triangleCount: Int
}

var onGlbPreviewLogTextChanged: ((String) -> Void)?
var onGlbPreviewMeshListChanged: (([PreviewMeshListItem]) -> Void)?
var onGlbPreviewSelectedMeshResourceChanged: ((RenderMeshResource?) -> Void)?
var onFbxImportLogTextChanged: ((String) -> Void)?
var onFbxPreviewMeshListChanged: (([PreviewMeshListItem]) -> Void)?
var onFbxPreviewSelectedMeshResourceChanged: ((RenderMeshResource?) -> Void)?

func setActivePreviewSource(_ source: PreviewSource) {
    lock.lock(); defer { lock.unlock() }
    if activePreviewSource == source { return }
    activePreviewSource = source
}

func clearPreviewLog(source: PreviewSource? = nil) {
    let (resolved, changed): (PreviewSource, Bool) = {
        lock.lock(); defer { lock.unlock() }
        let resolved = source ?? activePreviewSource
        var state = previewStateUnlocked(for: resolved)
        if state.logLines.isEmpty, state.logTextCache.isEmpty {
            return (resolved, false)
        }
        state.logLines.removeAll(keepingCapacity: true)
        state.logTextCache = ""
        setPreviewStateUnlocked(state, for: resolved)
        return (resolved, true)
    }()
    guard changed else { return }
    switch resolved {
    case .glb:
        onGlbPreviewLogTextChanged?("")
    case .fbx:
        onFbxImportLogTextChanged?("")
    }
}

func appendPreviewLogLine(_ line: String, source: PreviewSource? = nil) {
    let (resolved, newText): (PreviewSource, String?) = {
        lock.lock(); defer { lock.unlock() }
        let resolved = source ?? activePreviewSource
        var state = previewStateUnlocked(for: resolved)
        // ... 中间拼接逻辑省略 ...
        let text = state.logTextCache
        setPreviewStateUnlocked(state, for: resolved)
        return (resolved, text)
    }()

    guard let newText else { return }
    switch resolved {
    case .glb:
        onGlbPreviewLogTextChanged?(newText)
    case .fbx:
        onFbxImportLogTextChanged?(newText)
    }
}

func appendGlbPreviewLogLine(_ line: String) {
    appendPreviewLogLine(line, source: .glb)
}

func appendFbxImportLogLine(_ line: String) {
    appendPreviewLogLine(line, source: .fbx)
}
```

### 补充收口：删除未再使用的 source-specific preview 包装接口

#### 修改前

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolState.swift
// 函数: getGlbPreviewLogText() / clearGlbPreviewLog() / getFbxImportLogText() / clearFbxImportLog() / getFbxPreviewMeshList() / setFbxPreviewMeshList() / getGlbPreviewMeshList() ...
// 作用: 修改前还保留了 Phase3 过渡时期的 source-specific 包装接口，但调用方已经全部切到 shared preview API
func getGlbPreviewLogText() -> String {
    getPreviewLogText(source: .glb)
}

func clearGlbPreviewLog() {
    clearPreviewLog(source: .glb)
}

func getFbxImportLogText() -> String {
    getPreviewLogText(source: .fbx)
}

func clearFbxImportLog() {
    clearPreviewLog(source: .fbx)
}

func getFbxPreviewMeshList() -> [FbxPreviewMeshListItem] {
    getPreviewMeshList(source: .fbx)
}

func setFbxPreviewMeshList(_ list: [FbxPreviewMeshListItem]) {
    setPreviewMeshList(list, source: .fbx)
}

func getGlbPreviewMeshList() -> [GlbPreviewMeshListItem] {
    getPreviewMeshList(source: .glb)
}

func setGlbPreviewMeshList(_ list: [GlbPreviewMeshListItem]) {
    setPreviewMeshList(list, source: .glb)
}
```

#### 修改后

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolState.swift
// 函数: getPreviewLogText(source:) / clearPreviewLog(source:) / getPreviewMeshList(source:) / setPreviewMeshList(_:source:) / getPreviewSelectedMeshResource(source:) / setPreviewSelectedMeshResource(_:source:)
// 作用: 修改后 ToolState 在 preview 维度上只保留 shared API，FBX / GLB 面板都直接带 source 访问同一套真源
func getPreviewLogText(source: PreviewSource? = nil) -> String {
    lock.lock(); defer { lock.unlock() }
    let resolved = source ?? activePreviewSource
    return previewStateUnlocked(for: resolved).logTextCache
}

func clearPreviewLog(source: PreviewSource? = nil) {
    // ... 省略内部实现 ...
}

func getPreviewMeshList(source: PreviewSource? = nil) -> [PreviewMeshListItem] {
    lock.lock(); defer { lock.unlock() }
    let resolved = source ?? activePreviewSource
    return previewStateUnlocked(for: resolved).meshList
}

func setPreviewMeshList(_ list: [PreviewMeshListItem], source: PreviewSource? = nil) {
    // ... 省略内部实现 ...
}

func getPreviewSelectedMeshResource(source: PreviewSource? = nil) -> RenderMeshResource? {
    lock.lock(); defer { lock.unlock() }
    let resolved = source ?? activePreviewSource
    return previewStateUnlocked(for: resolved).selectedMeshResource
}

func setPreviewSelectedMeshResource(_ resource: RenderMeshResource?, source: PreviewSource? = nil) {
    // ... 省略内部实现 ...
}
```

### 说明

- 这一步没有改变 panel 行为，只是把已经失效的过渡层彻底删掉。
- 结果是：`ToolState` 的 preview 边界变成“shared preview 真源 + source-specific UI callback + FBX 专用控制参数”，不再保留 Phase3 过渡时的双层接口。

## 修改 2：冻结 `MotionEditorPhase1Runtime` 中的 GLB character 边界

### 修改前

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: 属性定义 / ensureGlbPreviewSnapshotLoaded(...) / loadGlbPreviewSnapshot(resourceName:assets:) / syncActivePreviewState(tools:)
// 作用: 修改前 runtime 里还保留 defaultCharacterGlbName、glbPreviewSnapshotLoadedForResourceName，以及 activeCharacterAnchorMeshResource 的 legacy .glb(name:) fallback
private let defaultCharacterGlbName = "fbx-nier"

private var fbxPreviewMeshName: String? = nil
private var fbxPreviewMeshCenter: SIMD3<Float> = .zero

private var glbPreviewSelectedMeshResource: RenderMeshResource? = nil
private var glbPreviewSnapshotLoadedForResourceName: String? = nil

private func ensureGlbPreviewSnapshotLoaded(
    tools: MotionEditorToolState,
    assets: AssetManager
) {
    let resourceName = defaultCharacterGlbName
    if glbPreviewSnapshotLoadedForResourceName == resourceName {
        return
    }

    glbPreviewSnapshotLoadedForResourceName = resourceName
    // ... 省略清空逻辑 ...

    guard let snapshot = loadGlbPreviewSnapshot(resourceName: resourceName, assets: assets) else {
        tools.appendGlbPreviewLogLine("[GLBPanel] failed to inspect \(resourceName).glb")
        return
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
    guard let catalog = GltfSubmeshCatalog.load(
        glb: glb,
        assetName: resourceName,
        debugName: "\(resourceName).glb"
    ) else {
        return nil
    }

    let meshList = entries.map { entry in
        MotionEditorToolState.GlbPreviewMeshListItem(
            index: entry.index,
            meshResource: entry.meshResource,
            displayName: entry.displayName,
            triangleCount: entry.triangleCount
        )
    }

    var logLines: [String] = [
        "[GLBPanel] source=\(resourceName).glb",
        "[GLBPanel] roots=\(catalog.rootCount) visitedNodes=\(catalog.visitedNodeCount) trianglePrimitives=\(catalog.entries.count)",
    ]
}

private func syncActivePreviewState(tools: MotionEditorToolState) {
    let source = tools.getActivePreviewSource()
    activePreviewSource = source

    switch source {
    case .glb:
        let preferred = tools.getPreviewSelectedMeshResource(source: .glb)
        let resolved =
            preferred.flatMap { glbPreviewEntry(for: $0)?.meshResource } ??
            glbPreviewSelectedMeshResource.flatMap { glbPreviewEntry(for: $0)?.meshResource } ??
            glbPreviewMeshes.first?.meshResource
        glbPreviewSelectedMeshResource = resolved
        activePreviewMeshResource = resolved
        activeCharacterAnchorMeshResource = resolved ?? .glb(name: defaultCharacterGlbName)
        if tools.getPreviewSelectedMeshResource(source: .glb) != resolved {
            tools.setPreviewSelectedMeshResource(resolved, source: .glb)
        }
    case .fbx:
        // ... 省略 ...
    }
}
```

### 修改后

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: 属性定义 / ensureGlbPreviewSnapshotLoaded(...) / loadGlbPreviewSnapshot(assetName:assets:) / syncActivePreviewState(tools:)
// 作用: 修改后 MotionEditor 里的 GLB 预览正式以 assetName + glbSubmesh 选中链路组织，不再回退到 legacy .glb(name:) 作为 active character 锚点
private let defaultPreviewGlbAssetName = "fbx-nier"

private var glbPreviewSelectedMeshResource: RenderMeshResource? = nil
private var glbPreviewSnapshotLoadedForAssetName: String? = nil

private func ensureGlbPreviewSnapshotLoaded(
    tools: MotionEditorToolState,
    assets: AssetManager
) {
    let assetName = defaultPreviewGlbAssetName
    if glbPreviewSnapshotLoadedForAssetName == assetName {
        return
    }

    glbPreviewSnapshotLoadedForAssetName = assetName
    // ... 省略清空逻辑 ...

    guard let snapshot = loadGlbPreviewSnapshot(assetName: assetName, assets: assets) else {
        tools.appendGlbPreviewLogLine("[GLBPanel] failed to inspect \(assetName).glb")
        return
    }
}

private func loadGlbPreviewSnapshot(
    assetName: String,
    assets: AssetManager
) -> (
    entries: [GlbPreviewMeshEntry],
    meshList: [MotionEditorToolState.PreviewMeshListItem],
    logLines: [String]
)? {
    guard let glb = assets.getOrLoadGlbChunks(resourceName: assetName) else {
        return nil
    }
    guard let catalog = GltfSubmeshCatalog.load(
        glb: glb,
        assetName: assetName,
        debugName: "\(assetName).glb"
    ) else {
        return nil
    }

    let meshList = entries.map { entry in
        MotionEditorToolState.PreviewMeshListItem(
            index: entry.index,
            meshResource: entry.meshResource,
            displayName: entry.displayName,
            triangleCount: entry.triangleCount
        )
    }

    var logLines: [String] = [
        "[GLBPanel] source=\(assetName).glb",
        "[GLBPanel] roots=\(catalog.rootCount) visitedNodes=\(catalog.visitedNodeCount) trianglePrimitives=\(catalog.entries.count)",
    ]
}

private func syncActivePreviewState(tools: MotionEditorToolState) {
    let source = tools.getActivePreviewSource()
    activePreviewSource = source

    switch source {
    case .glb:
        let preferred = tools.getPreviewSelectedMeshResource(source: .glb)
        let resolved =
            preferred.flatMap { glbPreviewEntry(for: $0)?.meshResource } ??
            glbPreviewSelectedMeshResource.flatMap { glbPreviewEntry(for: $0)?.meshResource } ??
            glbPreviewMeshes.first?.meshResource
        glbPreviewSelectedMeshResource = resolved
        activePreviewMeshResource = resolved
        activeCharacterAnchorMeshResource = resolved
        if tools.getPreviewSelectedMeshResource(source: .glb) != resolved {
            tools.setPreviewSelectedMeshResource(resolved, source: .glb)
        }
    case .fbx:
        // ... 省略 ...
    }
}
```

### 说明

- 这里最关键的改动不是改命名，而是删掉了 `resolved ?? .glb(name: defaultCharacterGlbName)` 这条 fallback。
- 从这一步开始，`MotionEditor` 里的 `GLB active character` 必须来自真正的 `glbSubmesh` 选中链路；`legacy .glb(name:)` 不再是 MotionEditor 运行时的兜底真源。

## 修改 3：清理 FBX 导入链路里已经不再承担事实职责的旧字段

### 修改前

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: runFbxImportA2_2A(...)
// 作用: 修改前 FBX 导入链路在已经用 shared preview meshList 的同时，还保留着 fbxPreviewMeshName 这类单 mesh 时代遗留字段
// ... 省略前文 ...

// Clear previous preview list; keep the last single-mesh fields for compatibility.
fbxPreviewMeshes.removeAll(keepingCapacity: true)
fbxPreviewMeshName = nil

// Publish mesh list to panel UI.
let listItems: [MotionEditorToolState.FbxPreviewMeshListItem] = fbxPreviewMeshes.enumerated().map { (i, e) in
    let dn = e.modelName ?? "geoId=\(e.geometryId)"
    return MotionEditorToolState.FbxPreviewMeshListItem(
        index: i,
        meshResource: fbxPreviewResource(for: e),
        displayName: dn,
        triangleCount: e.triangleCount
    )
}

// ... 省略注册 imported skeletal asset 逻辑 ...

if let selectedResource,
   let selectedMatch = importedPreviewEntry(for: selectedResource) {
    let s = selectedMatch.index
    let selectedEntry = selectedMatch.entry
    fbxPreviewMeshName = selectedEntry.name
    tools.appendFbxImportLogLine("[FBXMesh] selectedPreviewIndex=\(s) resource=\(selectedResource.debugIdentityLabel)")
} else {
    fbxPreviewMeshName = nil
    tools.appendFbxImportLogLine("[FBXMesh] selectedPreviewIndex=none (no visible meshes)")
}
```

### 修改后

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: runFbxImportA2_2A(...)
// 作用: 修改后 FBX 导入链路彻底以 PreviewMeshListItem + selected mesh resource 作为 UI 侧真源，不再维护无意义的单 mesh 兼容字段
// ... 省略前文 ...

// Clear previous preview list before rebuilding the imported character snapshot.
fbxPreviewMeshes.removeAll(keepingCapacity: true)

// Publish mesh list to panel UI.
let listItems: [MotionEditorToolState.PreviewMeshListItem] = fbxPreviewMeshes.enumerated().map { (i, e) in
    let dn = e.modelName ?? "geoId=\(e.geometryId)"
    return MotionEditorToolState.PreviewMeshListItem(
        index: i,
        meshResource: fbxPreviewResource(for: e),
        displayName: dn,
        triangleCount: e.triangleCount
    )
}

// ... 省略注册 imported skeletal asset 逻辑 ...

if let selectedResource,
   let selectedMatch = importedPreviewEntry(for: selectedResource) {
    let s = selectedMatch.index
    let selectedEntry = selectedMatch.entry
    tools.appendFbxImportLogLine("[FBXMesh] selectedPreviewIndex=\(s) resource=\(selectedResource.debugIdentityLabel)")
    if let selectedSkin = importedDiagnosticSkinning(for: fbxPreviewResource(for: selectedEntry), assets: assets) {
        fbxLogImportedSkinDiagnostics(
            tools: tools,
            entry: selectedEntry,
            skin: selectedSkin,
            palette: nil,
            tag: "importAutoSelect"
        )
    }
} else {
    tools.appendFbxImportLogLine("[FBXMesh] selectedPreviewIndex=none (no visible meshes)")
}
```

### 说明

- 这一步的重点是把 `FBX` UI 侧残留的“单 mesh 时代字段”去掉。
- `FBX` 现在和 `GLB` 一样，UI 上只认 `meshList + selectedMeshResource`，而不是再并行维护一个 `fbxPreviewMeshName`。

## 修改 4：补清 `AssetManager / Renderer` 的 legacy `.glb(name:)` 边界说明

### 修改前

```swift
// 文件路径: GameEngine_Ver_1/SharedHost/Assets/AssetManager.swift
// 函数: buildRuntimeSkeletalAssetFactsForGlb(name:)
// 作用: 修改前注释只说 legacy merged GLB alias 还活着，但没有明确点名 MotionEditor Phase5 后不应再依赖它
var skinningByMeshResource: [RenderMeshResource: RuntimeMeshSkinningFacts] = [:]
skinningByMeshResource.reserveCapacity(catalog.entries.count + 1)

// Keep the legacy merged GLB alias alive until MotionEditor Phase 4 removes the old path.
skinningByMeshResource[legacyMergedResource] = RuntimeMeshSkinningFacts(
    gltfSkinning: skinning,
    skeletonDebug: skeletonDebug
)

return RuntimeSkeletalAssetFacts(
    handle: handle,
    skeleton: RuntimeSkeletonFacts(debugFacts: skeletonDebug),
    // Phase 2:
    // - asset-level skeleton truth stays singular
    // - each GLB submesh gets its own runtime mesh entry + mesh-space skinning facts
    // - the old `.glb(name:)` identity remains as a compatibility alias in `skinningByMeshResource`
    meshEntries: meshEntries,
    skinningByMeshResource: skinningByMeshResource
)
```

```swift
// 文件路径: GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift
// 函数: RenderMeshResource.legacyMergedGlbResource
// 作用: 修改前 Renderer 只说明这是 legacy merged GLB alias，没有注明 MotionEditor 边界
/// Returns the legacy merged `.glb(name:)` alias for this GLB resource.
/// Non-GLB resources return `nil`.
var legacyMergedGlbResource: RenderMeshResource? {
    guard let assetName = glbAssetName else { return nil }
    return .glb(name: assetName)
}
```

### 修改后

```swift
// 文件路径: GameEngine_Ver_1/SharedHost/Assets/AssetManager.swift
// 函数: buildRuntimeSkeletalAssetFactsForGlb(name:)
// 作用: 修改后注释明确了 legacy `.glb(name:)` 只是兼容入口，MotionEditor Phase5 必须走 `.glbSubmesh(...)`
var skinningByMeshResource: [RenderMeshResource: RuntimeMeshSkinningFacts] = [:]
skinningByMeshResource.reserveCapacity(catalog.entries.count + 1)

// Freeze the legacy merged GLB alias as a compatibility entry for older renderer/game-scene
// callers that still address the asset as `.glb(name:)`. MotionEditor Phase 5 should stay on
// the explicit `.glbSubmesh(...)` character->meshEntries[] path instead of relying on this alias.
skinningByMeshResource[legacyMergedResource] = RuntimeMeshSkinningFacts(
    gltfSkinning: skinning,
    skeletonDebug: skeletonDebug
)

return RuntimeSkeletalAssetFacts(
    handle: handle,
    skeleton: RuntimeSkeletonFacts(debugFacts: skeletonDebug),
    // Phase 2:
    // - asset-level skeleton truth stays singular
    // - each GLB submesh gets its own runtime mesh entry + mesh-space skinning facts
    // - the old `.glb(name:)` identity remains only as a compatibility alias in `skinningByMeshResource`
    meshEntries: meshEntries,
    skinningByMeshResource: skinningByMeshResource
)
```

```swift
// 文件路径: GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift
// 函数: RenderMeshResource.legacyMergedGlbResource
// 作用: 修改后注释明确该 alias 仅供旧调用方使用，MotionEditor 应优先使用 `.glbSubmesh(...)`
/// Returns the legacy merged `.glb(name:)` alias for this GLB resource.
/// MotionEditor should prefer `.glbSubmesh(...)`; this exists for older compatibility callers.
/// Non-GLB resources return `nil`.
var legacyMergedGlbResource: RenderMeshResource? {
    guard let assetName = glbAssetName else { return nil }
    return .glb(name: assetName)
}
```

### 说明

- 这一步没有改算法，只是把系统边界写清楚。
- 目的就是避免后续又有人把 `MotionEditor` 逻辑重新绕回 `.glb(name:)` 旧入口。

## 修改 5：同步 `GLB` 面板文案，避免继续暗示“默认 GLB”

### 修改前

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorGlbPanelView_macOS.swift
// 函数: init(tools:)
// 作用: 修改前 GLB 面板默认状态文案还是“Default GLB overview.”，仍然带有旧主链路时代的语义
setLogText(tools.getPreviewLogText(source: .glb))
meshList = tools.getPreviewMeshList(source: .glb)
selectedMeshResource = tools.getPreviewSelectedMeshResource(source: .glb)
meshTableView.reloadData()
syncMeshSelectionUI()
statusLabel.stringValue = "Default GLB overview."
```

### 修改后

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorGlbPanelView_macOS.swift
// 函数: init(tools:)
// 作用: 修改后面板文案改成 character 语义，和当前 runtime contract 一致
setLogText(tools.getPreviewLogText(source: .glb))
meshList = tools.getPreviewMeshList(source: .glb)
selectedMeshResource = tools.getPreviewSelectedMeshResource(source: .glb)
meshTableView.reloadData()
syncMeshSelectionUI()
statusLabel.stringValue = "GLB character overview."
```

## 验证结果

### `ReadLints`

```bash
# 文件路径: IDE diagnostics / 本次修改文件
# 函数: ReadLints
# 作用: 验证本次 Phase5 修改未引入新的静态诊断错误
No linter errors found.
```

### `xcodebuild`

```bash
# 文件路径: 工作区根目录
# 函数: xcodebuild build
# 作用: 验证本次 Phase5 修改未引入新的 Swift 编译错误
DEVELOPER_DIR="/Applications/Xcode.app/Contents/Developer" xcodebuild -project "GameEngine_Ver_1.xcodeproj" -scheme "GameEngine_Ver_1" -derivedDataPath ".build/DerivedData" build
```

```bash
# 文件路径: Xcode 构建输出
# 函数: GameEngine_Ver_1 scheme build
# 作用: 本次构建没有新增 Swift 编译错误，最终仍然停在既有的 Metal Toolchain 环境问题
CompileMetalFile /Users/shaun/Library/Mobile Documents/com~apple~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/SharedHost/Rendering/Shaders.metal (in target 'GameEngine_Ver_1' from project 'GameEngine_Ver_1')
error: error: cannot execute tool 'metal' due to missing Metal Toolchain; use: xcodebuild -downloadComponent MetalToolchain

** BUILD FAILED **
```

## 最终结果

- `MotionEditorToolState` 的 preview 边界被收紧为一套 shared preview state，不再保留已经无调用方的兼容 observer 和包装 API。
- `MotionEditorPhase1Runtime` 里的 `GLB` active character 不再 fallback 到 `.glb(name:)`，而是明确绑定到真正的 `glbSubmesh` 选中链路。
- `FBX` 导入 UI 侧也不再维护 `fbxPreviewMeshName` 这类单 mesh 遗留字段，继续统一到 `meshList + selectedMeshResource`。
- `AssetManager / Renderer` 对 legacy `.glb(name:)` 的定位被正式写清：它只是兼容入口，不再是 `MotionEditor` 的运行时事实真源。
