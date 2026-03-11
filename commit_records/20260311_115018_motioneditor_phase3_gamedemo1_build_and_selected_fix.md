# 20260311_115018_motioneditor_phase3_gamedemo1_build_and_selected_fix

## 背景

这次记录覆盖了四组连续修改：

- `GLB 多 mesh 角色化计划` 的 `方案2 Phase3`：把 `MotionEditor` 里的 `FBX/GLB` 预览状态从 source-specific 状态迁移到统一的 active preview 状态。
- 清理已经不再需要的 `GameDemo1` target / scheme / 目录文件。
- 记录一次构建错误排障：`Multiple commands produce ... LogStoreManifest.plist` 的现象、误判、真因与最终修复方式。
- 记录一次编译错误排障：`MotionEditorPhase1Runtime.swift:1107:29 Cannot find 'selected' in scope` 的原因与修改。

其中，`GameDemo1` 是排障过程中的一个“高疑点干扰项”，但不是 `LogStoreManifest.plist` 冲突的最终根因；真正根因是历史构建产物被放进了 `PBXFileSystemSynchronizedRootGroup` 的同步根目录里。

## 时间戳来源

```bash
# 文件路径: system date
# 函数: shell command
# 作用: 生成本次记录文件名使用的时间戳前缀
date +"%Y%m%d_%H%M%S"
```

执行结果：`20260311_115018`

## 涉及文件

- `GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolState.swift`
- `GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolEvents.swift`
- `GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift`
- `GameEngine_Ver_1/MainShell/Platforms/macOS/MainShellViewController_macOS.swift`
- `GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorFbxImportPanelView_macOS.swift`
- `GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorGlbPanelView_macOS.swift`
- `GameEngine_Ver_1/MotionEditorApp/UI/iOS/MotionEditorFbxImportPanelView_iOS.swift`
- `GameEngine_Ver_1.xcodeproj/project.pbxproj`
- `GameEngine_Ver_1.xcodeproj/xcuserdata/shaun.xcuserdatad/xcschemes/xcschememanagement.plist`
- `GameEngine_Ver_1.xcodeproj/xcshareddata/xcschemes/GameDemo1.xcscheme`（删除）
- `GameDemo1/GameDemo1App.swift`（删除）
- `GameDemo1/ContentView.swift`（删除）
- `GameDemo1/Assets.xcassets/Contents.json`（删除）
- `GameDemo1/Assets.xcassets/AccentColor.colorset/Contents.json`（删除）
- `GameDemo1/Assets.xcassets/AppIcon.appiconset/Contents.json`（删除）

## 修改 1：`方案2 Phase3` 把 `ToolState` 从 source-specific preview 真源改成统一 preview 真源

### 修改前

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolState.swift
// 函数: MotionEditorToolState 属性定义 / preview 状态存取
// 作用: 修改前 GLB 与 FBX 分别维护日志、mesh 列表、选中项，状态接口彼此独立
private var glbPreviewLogLines: [String] = []
private var glbPreviewLogTextCache: String = ""
private var glbPreviewLogMaxLines: Int = 2000

private var fbxImportLogLines: [String] = []
private var fbxImportLogTextCache: String = ""
private var fbxImportLogMaxLines: Int = 2000

struct GlbPreviewMeshListItem: Equatable {
    var index: Int
    var meshResource: RenderMeshResource
    var displayName: String
    var triangleCount: Int
}

struct FbxPreviewMeshListItem: Equatable {
    var index: Int
    var resourceName: String
    var displayName: String
    var triangleCount: Int
}

private var fbxPreviewMeshList: [FbxPreviewMeshListItem] = []
private var fbxPreviewSelectedMeshIndex: Int? = nil

private var glbPreviewMeshList: [GlbPreviewMeshListItem] = []
private var glbPreviewSelectedMeshResource: RenderMeshResource? = nil

var onGlbPreviewLogTextChanged: ((String) -> Void)?
var onGlbPreviewMeshListChanged: (([GlbPreviewMeshListItem]) -> Void)?
var onGlbPreviewSelectedMeshResourceChanged: ((RenderMeshResource?) -> Void)?
var onFbxImportLogTextChanged: ((String) -> Void)?
var onFbxPreviewMeshListChanged: (([FbxPreviewMeshListItem]) -> Void)?
var onFbxPreviewSelectedMeshIndexChanged: ((Int?) -> Void)?
```

### 修改后

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolState.swift
// 函数: MotionEditorToolState 属性定义 / shared preview API
// 作用: 修改后 GLB 与 FBX 通过 PreviewSource + PreviewPanelState 共用同一套 preview 真源
enum PreviewSource: String, Equatable, CaseIterable {
    case glb
    case fbx
}

struct PreviewMeshListItem: Equatable {
    var index: Int
    var meshResource: RenderMeshResource
    var displayName: String
    var triangleCount: Int
}

typealias GlbPreviewMeshListItem = PreviewMeshListItem
typealias FbxPreviewMeshListItem = PreviewMeshListItem

private struct PreviewPanelState {
    var logLines: [String] = []
    var logTextCache: String = ""
    var logMaxLines: Int = 2000
    var meshList: [PreviewMeshListItem] = []
    var selectedMeshResource: RenderMeshResource? = nil
}

private var activePreviewSource: PreviewSource = .glb
private var glbPreviewState = PreviewPanelState()
private var fbxPreviewState = PreviewPanelState()

var onActivePreviewSourceChanged: ((PreviewSource) -> Void)?
var onPreviewLogTextChanged: ((String) -> Void)?
var onPreviewMeshListChanged: (([PreviewMeshListItem]) -> Void)?
var onPreviewSelectedMeshResourceChanged: ((RenderMeshResource?) -> Void)?
var onGlbPreviewLogTextChanged: ((String) -> Void)?
var onFbxImportLogTextChanged: ((String) -> Void)?
var onFbxPreviewSelectedMeshResourceChanged: ((RenderMeshResource?) -> Void)?

func getPreviewLogText(source: PreviewSource? = nil) -> String { ... }
func clearPreviewLog(source: PreviewSource? = nil) { ... }
func appendPreviewLogLine(_ line: String, source: PreviewSource? = nil) { ... }
func getPreviewMeshList(source: PreviewSource? = nil) -> [PreviewMeshListItem] { ... }
func setPreviewMeshList(_ list: [PreviewMeshListItem], source: PreviewSource? = nil) { ... }
func getPreviewSelectedMeshResource(source: PreviewSource? = nil) -> RenderMeshResource? { ... }
func setPreviewSelectedMeshResource(_ resource: RenderMeshResource?, source: PreviewSource? = nil) { ... }
```

### 说明

- `ToolState` 不再把 `GLB` 和 `FBX` 面板当作两套完全独立的数据源，而是把它们当作 `PreviewSource` 的两个实例。
- `FBX` 的选中项从“按 index 存储”改为“按 `RenderMeshResource` 存储”，这样和 `GLB` 的稳定 mesh identity 模型对齐。
- 旧的 source-specific API 仍保留一层包装，目的是让已有面板回调与宿主缓存策略不需要一次性推翻重写。

## 修改 2：`方案2 Phase3` 把事件、面板、宿主接线改成统一 preview API

### 事件枚举修改前

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolEvents.swift
// 函数: MotionEditorToolEvent
// 作用: 修改前 FBX / GLB 面板事件按 source 分裂，FBX 还依赖 index 选中 mesh
case fbxImportClearLog
case fbxPreviewSelectMesh(index: Int)
case glbPreviewClearLog
case glbPreviewSelectMesh(resource: RenderMeshResource)
```

### 事件枚举修改后

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolEvents.swift
// 函数: MotionEditorToolEvent
// 作用: 修改后面板交互统一为 active preview 语义，source 由 runtime 结合 meshResource 决定
case previewClearLog
case previewSelectMesh(resource: RenderMeshResource)
```

### `FBX` 面板接线修改前

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorFbxImportPanelView_macOS.swift
// 函数: init(tools:) / onClearClicked() / tableViewSelectionDidChange(_:)
// 作用: 修改前 macOS FBX 面板读取 source-specific 状态，并通过 index 驱动 mesh 选择
private var meshList: [MotionEditorToolState.FbxPreviewMeshListItem] = []
private var selectedMeshIndex: Int? = nil

tools.onFbxPreviewSelectedMeshIndexChanged = { [weak self] idx in
    DispatchQueue.main.async {
        self?.selectedMeshIndex = idx
        self?.syncMeshSelectionUI()
    }
}

setLogText(tools.getFbxImportLogText())
meshList = tools.getFbxPreviewMeshList()
selectedMeshIndex = tools.getFbxPreviewSelectedMeshIndex()

@objc private func onClearClicked() {
    tools.appendFbxImportLogLine("[UI] enqueue fbxImportClearLog")
    tools.enqueue(.fbxImportClearLog)
}

func tableViewSelectionDidChange(_ notification: Notification) {
    let row = meshTableView.selectedRow
    if row >= 0, row < meshList.count {
        let idx = row
        if selectedMeshIndex == idx { return }
        tools.setFbxPreviewSelectedMeshIndex(idx)
        tools.enqueue(.fbxPreviewSelectMesh(index: idx))
    }
}
```

### `FBX` 面板接线修改后

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorFbxImportPanelView_macOS.swift
// 函数: init(tools:) / onClearClicked() / tableViewSelectionDidChange(_:)
// 作用: 修改后 macOS FBX 面板改为绑定统一 preview API，并按 RenderMeshResource 选择 mesh
private var meshList: [MotionEditorToolState.PreviewMeshListItem] = []
private var selectedMeshResource: RenderMeshResource? = nil

tools.onFbxPreviewSelectedMeshResourceChanged = { [weak self] resource in
    DispatchQueue.main.async {
        self?.selectedMeshResource = resource
        self?.syncMeshSelectionUI()
    }
}

setLogText(tools.getPreviewLogText(source: .fbx))
meshList = tools.getPreviewMeshList(source: .fbx)
selectedMeshResource = tools.getPreviewSelectedMeshResource(source: .fbx)

@objc private func onClearClicked() {
    tools.enqueue(.previewClearLog)
}

func tableViewSelectionDidChange(_ notification: Notification) {
    let row = meshTableView.selectedRow
    if row >= 0, row < meshList.count {
        let item = meshList[row]
        if selectedMeshResource == item.meshResource { return }
        tools.setPreviewSelectedMeshResource(item.meshResource, source: .fbx)
        tools.enqueue(.previewSelectMesh(resource: item.meshResource))
    }
}
```

### 宿主切换接线修改前

```swift
// 文件路径: GameEngine_Ver_1/MainShell/Platforms/macOS/MainShellViewController_macOS.swift
// 函数: ensureGlbPanelContainer(for:) / ensureFbxPanelContainer(for:) / onToolbarSelectTool(engine:tool:)
// 作用: 修改前宿主只负责展示面板，不负责告诉 runtime 当前 active preview source 是谁
private func ensureGlbPanelContainer(for engine: MotionEditorEngine) -> NSView {
    if let existing = glbPanelContainer {
        return existing
    }
    // ... 其他面板创建与约束代码不变 ...
}

private func ensureFbxPanelContainer(for engine: MotionEditorEngine) -> NSView {
    if let existing = fbxPanelContainer {
        return existing
    }
    // ... 其他面板创建与约束代码不变 ...
}

private func onToolbarSelectTool(engine: MotionEditorEngine, tool: MotionEditorSidebarTool) {
    // ... 工具条显隐与布局切换逻辑不变 ...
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

### 宿主切换接线修改后

```swift
// 文件路径: GameEngine_Ver_1/MainShell/Platforms/macOS/MainShellViewController_macOS.swift
// 函数: ensureGlbPanelContainer(for:) / ensureFbxPanelContainer(for:) / onToolbarSelectTool(engine:tool:)
// 作用: 修改后宿主在面板创建与工具条切换时同步 active preview source，避免 runtime 误用上一次 source
private func ensureGlbPanelContainer(for engine: MotionEditorEngine) -> NSView {
    engine.tools.setActivePreviewSource(.glb)
    if let existing = glbPanelContainer {
        return existing
    }
    // ... 其他面板创建与约束代码不变 ...
}

private func ensureFbxPanelContainer(for engine: MotionEditorEngine) -> NSView {
    engine.tools.setActivePreviewSource(.fbx)
    if let existing = fbxPanelContainer {
        return existing
    }
    // ... 其他面板创建与约束代码不变 ...
}

private func onToolbarSelectTool(engine: MotionEditorEngine, tool: MotionEditorSidebarTool) {
    // ... 工具条显隐与布局切换逻辑不变 ...
    switch tool {
    case .gizmo:
        break
    case .glb:
        engine.tools.setActivePreviewSource(.glb)
    case .fbx:
        engine.tools.setActivePreviewSource(.fbx)
        engine.tools.appendFbxImportLogLine("[UI] tap FBX button")
        engine.tools.enqueue(.fbxImportRunA2_2A)
    }
}
```

### 说明

- `macOS FBX panel`、`macOS GLB panel`、`iOS FBX panel` 全部改成以 `RenderMeshResource` 驱动选中项。
- `Host` 在切 panel 的时机同步 `activePreviewSource`，避免 runtime 继续沿用上一个 panel 的 source 上下文。
- `previewClearLog` / `previewSelectMesh(resource:)` 成为 UI -> Runtime 的统一事件桥。

## 修改 3：`方案2 Phase3` 把 runtime 从 `fbxPreview*` 真源迁移为统一 active preview state

### runtime 状态与上下文解析修改前

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: 属性定义 / currentSelectedFbxPreviewContext() / currentFbxPreviewAssetAnchorResource()
// 作用: 修改前 runtime 的 FBX 侧选择状态以 index 为核心，GLB 与 FBX 仍然是两条并行真源
private var fbxPreviewSelectedMeshIndex: Int? = nil
private var glbPreviewSelectedMeshResource: RenderMeshResource? = nil

private func currentSelectedFbxPreviewContext() -> (index: Int, entry: FbxPreviewMeshEntry, resource: RenderMeshResource, modelMatrix: simd_float4x4)? {
    guard let idx = fbxPreviewSelectedMeshIndex, idx >= 0, idx < fbxPreviewMeshes.count else { return nil }
    let entry = fbxPreviewMeshes[idx]
    let resource = fbxPreviewResource(for: entry)
    let modelMatrix = entry.modelGlobal * simd_float4x4.scaleUniform(fbxPreviewMeshScale)
    return (idx, entry, resource, modelMatrix)
}

private func currentFbxPreviewAssetAnchorResource() -> RenderMeshResource? {
    if let selected = currentSelectedFbxPreviewContext() {
        return selected.resource
    }
    guard let first = fbxPreviewMeshes.first else { return nil }
    return fbxPreviewResource(for: first)
}
```

### runtime 状态与上下文解析修改后

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: 属性定义 / importedPreviewEntry(for:) / syncActivePreviewState(tools:) / currentSelectedImportedPreviewContext()
// 作用: 修改后 runtime 正式引入 activePreviewSource / activePreviewMeshResource / activeCharacterAnchorMeshResource
private var fbxPreviewSelectedMeshResource: RenderMeshResource? = nil
private var glbPreviewSelectedMeshResource: RenderMeshResource? = nil
private var activePreviewSource: MotionEditorToolState.PreviewSource = .glb
private var activePreviewMeshResource: RenderMeshResource? = nil
private var activeCharacterAnchorMeshResource: RenderMeshResource? = nil

private func importedPreviewEntry(
    for resource: RenderMeshResource
) -> (index: Int, entry: FbxPreviewMeshEntry)? {
    for (index, entry) in fbxPreviewMeshes.enumerated() {
        if fbxPreviewResource(for: entry) == resource {
            return (index, entry)
        }
    }
    return nil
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
        let preferred = tools.getPreviewSelectedMeshResource(source: .fbx)
        let resolved =
            preferred.flatMap { importedPreviewEntry(for: $0) != nil ? $0 : nil } ??
            fbxPreviewSelectedMeshResource.flatMap { importedPreviewEntry(for: $0) != nil ? $0 : nil } ??
            fbxPreviewMeshes.first.map(fbxPreviewResource(for:))
        fbxPreviewSelectedMeshResource = resolved
        activePreviewMeshResource = resolved
        activeCharacterAnchorMeshResource = resolved
        if tools.getPreviewSelectedMeshResource(source: .fbx) != resolved {
            tools.setPreviewSelectedMeshResource(resolved, source: .fbx)
        }
    }
}

private func currentSelectedImportedPreviewContext() -> (index: Int, entry: FbxPreviewMeshEntry, resource: RenderMeshResource, modelMatrix: simd_float4x4)? {
    guard let resource = fbxPreviewSelectedMeshResource,
          let match = importedPreviewEntry(for: resource) else { return nil }
    let idx = match.index
    let entry = match.entry
    let modelMatrix = entry.modelGlobal * simd_float4x4.scaleUniform(fbxPreviewMeshScale)
    return (idx, entry, resource, modelMatrix)
}

private func currentActiveCharacterAnchorResource() -> RenderMeshResource? {
    activeCharacterAnchorMeshResource ?? activePreviewMeshResource
}
```

### runtime 事件处理修改前

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: tick(ctx:)
// 作用: 修改前 runtime 要分别处理 FBX 和 GLB 面板的清日志与选 mesh 事件
case .fbxImportClearLog:
    ctx.tools.clearFbxImportLog()

case .fbxPreviewSelectMesh(let index):
    if index >= 0, index < fbxPreviewMeshes.count {
        fbxPreviewSelectedMeshIndex = index
        ctx.tools.setFbxPreviewSelectedMeshIndex(index)
    }

case .glbPreviewClearLog:
    ctx.tools.clearGlbPreviewLog()

case .glbPreviewSelectMesh(let resource):
    let selected = glbPreviewEntry(for: resource)?.meshResource
    glbPreviewSelectedMeshResource = selected
    ctx.tools.setGlbPreviewSelectedMeshResource(selected)
```

### runtime 事件处理修改后

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: tick(ctx:)
// 作用: 修改后 runtime 统一消费 preview 事件，并根据 meshResource 反推 source
case .previewClearLog:
    ctx.tools.clearPreviewLog()

case .previewSelectMesh(let resource):
    let source: MotionEditorToolState.PreviewSource = {
        if case .fbx = resource {
            return .fbx
        }
        return .glb
    }()
    ctx.tools.setActivePreviewSource(source)
    activePreviewSource = source

    switch source {
    case .fbx:
        let selected = importedPreviewEntry(for: resource).map { _ in resource }
        fbxPreviewSelectedMeshResource = selected
        ctx.tools.setPreviewSelectedMeshResource(selected, source: .fbx)
        // ... 省略只影响日志输出的 FBX 诊断代码 ...

    case .glb:
        let selected = glbPreviewEntry(for: resource)?.meshResource
        glbPreviewSelectedMeshResource = selected
        ctx.tools.setPreviewSelectedMeshResource(selected, source: .glb)
        // ... 省略只影响日志输出的 GLB 选择日志 ...
    }
```

### 说明

- `runtime` 现在会在每帧开头调用 `syncActivePreviewState(tools:)`，主动把 `ToolState` 的 active source / selected resource 对齐到内部缓存。
- `currentRuntimeSkeletalAsset(assets:)` 改成依赖 `currentActiveCharacterAnchorResource()`，这样 `GLB` 与 `FBX` 都能按“当前角色锚点”来找 runtime skeletal asset。
- `FBX` 专属 gizmo / test pose / skeleton overlay 现在都被 `activePreviewSource == .fbx` 门控，避免切回 `GLB` 后仍然沿用旧的 FBX preview 状态。

## 修改 4：删除不再需要的 `GameDemo1` target / scheme / 文件

### 工程结构修改前

```c
/* 文件路径: GameEngine_Ver_1.xcodeproj/project.pbxproj */
/* 函数: PBXBuildFile / PBXNativeTarget / PBXProject / PBXResourcesBuildPhase */
/* 作用: 修改前工程里仍然存在 GameDemo1 target，并且带有把 GameEngine_Ver_1.app 放进 Resources 的异常结构 */
/* Begin PBXBuildFile section */
		286D23622F41BC3700862F59 /* GameEngine_Ver_1.app in Resources */ = {isa = PBXBuildFile; fileRef = 281D26282F0E0B9E000E0BBB /* GameEngine_Ver_1.app */; };
/* End PBXBuildFile section */

		286D23552F41B89A00862F59 /* GameDemo1 */ = {
			isa = PBXNativeTarget;
			buildPhases = (
				286D23522F41B89A00862F59 /* Sources */,
				286D23532F41B89A00862F59 /* Frameworks */,
				286D23542F41B89A00862F59 /* Resources */,
			);
			dependencies = (
				286D23642F41BC3700862F59 /* PBXTargetDependency */,
				286D23662F41BC4700862F59 /* PBXTargetDependency */,
			);
			fileSystemSynchronizedGroups = (
				286D23572F41B89A00862F59 /* GameDemo1 */,
			);
			name = GameDemo1;
			productReference = 286D23562F41B89A00862F59 /* GameDemo1.app */;
		};

		targets = (
			281D26272F0E0B9E000E0BBB /* GameEngine_Ver_1 */,
			286D23552F41B89A00862F59 /* GameDemo1 */,
		);

		286D23542F41B89A00862F59 /* Resources */ = {
			isa = PBXResourcesBuildPhase;
			files = (
				286D23622F41BC3700862F59 /* GameEngine_Ver_1.app in Resources */,
			);
		};
```

### 工程结构修改后

```c
/* 文件路径: GameEngine_Ver_1.xcodeproj/project.pbxproj */
/* 函数: PBXFileReference / PBXGroup / PBXNativeTarget / PBXProject */
/* 作用: 修改后工程只保留主目标 GameEngine_Ver_1，移除了 GameDemo1 target、产品、资源相位和依赖 */
/* Begin PBXFileReference section */
		281D26282F0E0B9E000E0BBB /* GameEngine_Ver_1.app */ = {isa = PBXFileReference; explicitFileType = wrapper.application; includeInIndex = 0; path = GameEngine_Ver_1.app; sourceTree = BUILT_PRODUCTS_DIR; };
/* End PBXFileReference section */

/* Begin PBXGroup section */
		281D261F2F0E0B9E000E0BBB = {
			isa = PBXGroup;
			children = (
				281D262A2F0E0B9E000E0BBB /* GameEngine_Ver_1 */,
				286D23612F41BC3700862F59 /* Frameworks */,
				281D26292F0E0B9E000E0BBB /* Products */,
			);
		};

		281D26292F0E0B9E000E0BBB /* Products */ = {
			isa = PBXGroup;
			children = (
				281D26282F0E0B9E000E0BBB /* GameEngine_Ver_1.app */,
			);
		};
/* End PBXGroup section */

/* Begin PBXProject section */
		targets = (
			281D26272F0E0B9E000E0BBB /* GameEngine_Ver_1 */,
		);
/* End PBXProject section */
```

### scheme 状态修改前

```xml
<!-- 文件路径: GameEngine_Ver_1.xcodeproj/xcuserdata/shaun.xcuserdatad/xcschemes/xcschememanagement.plist -->
<!-- 函数: SchemeUserState -->
<!-- 作用: 修改前用户 scheme 状态里同时保留了 GameDemo1 与 GameEngine_Ver_1 -->
<dict>
	<key>SchemeUserState</key>
	<dict>
		<key>GameDemo1.xcscheme_^#shared#^_</key>
		<dict>
			<key>orderHint</key>
			<integer>0</integer>
		</dict>
		<key>GameEngine_Ver_1.xcscheme_^#shared#^_</key>
		<dict>
			<key>orderHint</key>
			<integer>1</integer>
		</dict>
	</dict>
</dict>
```

### scheme 状态修改后

```xml
<!-- 文件路径: GameEngine_Ver_1.xcodeproj/xcuserdata/shaun.xcuserdatad/xcschemes/xcschememanagement.plist -->
<!-- 函数: SchemeUserState / SuppressBuildableAutocreation -->
<!-- 作用: 修改后只保留 GameEngine_Ver_1 的 scheme 状态，并显式标记主 target 为 primary -->
<dict>
	<key>SchemeUserState</key>
	<dict>
		<key>GameEngine_Ver_1.xcscheme_^#shared#^_</key>
		<dict>
			<key>orderHint</key>
			<integer>1</integer>
		</dict>
	</dict>
	<key>SuppressBuildableAutocreation</key>
	<dict>
		<key>281D26272F0E0B9E000E0BBB</key>
		<dict>
			<key>primary</key>
			<true/>
		</dict>
	</dict>
</dict>
```

### 删除的文件

```bash
# 文件路径: GameEngine_Ver_1.xcodeproj/xcshareddata/xcschemes / GameDemo1/
# 函数: filesystem cleanup
# 作用: 删除无用 Demo target 的 shared scheme、源文件与资源文件
GameEngine_Ver_1.xcodeproj/xcshareddata/xcschemes/GameDemo1.xcscheme
GameDemo1/GameDemo1App.swift
GameDemo1/ContentView.swift
GameDemo1/Assets.xcassets/Contents.json
GameDemo1/Assets.xcassets/AccentColor.colorset/Contents.json
GameDemo1/Assets.xcassets/AppIcon.appiconset/Contents.json
```

### 删除后验证

```bash
# 文件路径: xcodebuild terminal output
# 函数: xcodebuild -list -project "GameEngine_Ver_1.xcodeproj"
# 作用: 验证删掉 GameDemo1 后，工程里只剩一个 target 和一个 scheme
Information about project "GameEngine_Ver_1":
    Targets:
        GameEngine_Ver_1

    Build Configurations:
        Debug
        Release

    Schemes:
        GameEngine_Ver_1
```

### 说明

- `GameDemo1` 不是后续 `LogStoreManifest.plist` 重复产物报错的最终根因。
- 但它在工程里确实包含“把 `GameEngine_Ver_1.app` 当资源拷贝”的异常结构，因此是排障过程中必须先清除的高疑点干扰项。

## 修改 5：构建错误排障：`Multiple commands produce ... LogStoreManifest.plist`

### 报错现象

```bash
# 文件路径: xcodebuild terminal output
# 函数: xcodebuild build
# 作用: 报错时可以看到 Xcode 正在把同步根里的历史 DerivedData/Logs 当成资源复制进 app
error: Multiple commands produce '/Users/shaun/Library/Mobile Documents/com~apple~CloudDocs/Develop/GameEngine_Ver_1/.build/DerivedData/Build/Products/Debug/GameEngine_Ver_1.app/Contents/Resources/LogStoreManifest.plist'
    note: Target 'GameEngine_Ver_1' (project 'GameEngine_Ver_1') has copy command from '/Users/shaun/Library/Mobile Documents/com~apple~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/.build/DerivedData/Logs/Build/LogStoreManifest.plist' to '/Users/shaun/Library/Mobile Documents/com~apple~CloudDocs/Develop/GameEngine_Ver_1/.build/DerivedData/Build/Products/Debug/GameEngine_Ver_1.app/Contents/Resources/LogStoreManifest.plist'
    note: Target 'GameEngine_Ver_1' (project 'GameEngine_Ver_1') has copy command from '/Users/shaun/Library/Mobile Documents/com~apple~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/.build/DerivedData/Logs/Launch/LogStoreManifest.plist' to '/Users/shaun/Library/Mobile Documents/com~apple~CloudDocs/Develop/GameEngine_Ver_1/.build/DerivedData/Build/Products/Debug/GameEngine_Ver_1.app/Contents/Resources/LogStoreManifest.plist'
    note: Target 'GameEngine_Ver_1' (project 'GameEngine_Ver_1') has copy command from '/Users/shaun/Library/Mobile Documents/com~apple~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/.build/DerivedData/Logs/Localization/LogStoreManifest.plist' to '/Users/shaun/Library/Mobile Documents/com~apple~CloudDocs/Develop/GameEngine_Ver_1/.build/DerivedData/Build/Products/Debug/GameEngine_Ver_1.app/Contents/Resources/LogStoreManifest.plist'
    note: Target 'GameEngine_Ver_1' (project 'GameEngine_Ver_1') has copy command from '/Users/shaun/Library/Mobile Documents/com~apple~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/.build/DerivedData/Logs/Package/LogStoreManifest.plist' to '/Users/shaun/Library/Mobile Documents/com~apple~CloudDocs/Develop/GameEngine_Ver_1/.build/DerivedData/Build/Products/Debug/GameEngine_Ver_1.app/Contents/Resources/LogStoreManifest.plist'
    note: Target 'GameEngine_Ver_1' (project 'GameEngine_Ver_1') has copy command from '/Users/shaun/Library/Mobile Documents/com~apple~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/.build/DerivedData/Logs/Test/LogStoreManifest.plist' to '/Users/shaun/Library/Mobile Documents/com~apple~CloudDocs/Develop/GameEngine_Ver_1/.build/DerivedData/Build/Products/Debug/GameEngine_Ver_1.app/Contents/Resources/LogStoreManifest.plist'
```

### 原因判断

- 第一层怀疑：`GameDemo1` target 结构异常，包含 `GameEngine_Ver_1.app in Resources` 与重复 target dependency，因此先做工程清理。
- 删除 `GameDemo1` 后，`Multiple commands produce` 仍然存在，说明 `GameDemo1` 不是最终根因。
- 真正根因：历史构建产物被放进了同步根 `GameEngine_Ver_1/.build/DerivedData`；由于 `GameEngine_Ver_1` 是 `PBXFileSystemSynchronizedRootGroup`，这些历史日志和中间产物被当成资源重新扫描并拷进 app。

### 实际修改

```bash
# 文件路径: shell build command
# 函数: rm -rf / xcodebuild
# 作用: 删除同步根里的历史构建产物，并把新的 DerivedData 固定放到仓库根 .build/DerivedData
rm -rf ".build" "GameEngine_Ver_1/.build"

DEVELOPER_DIR="/Applications/Xcode.app/Contents/Developer" \
xcodebuild -project "GameEngine_Ver_1.xcodeproj" \
  -scheme "GameEngine_Ver_1" \
  -configuration Debug \
  -destination 'platform=macOS' \
  -derivedDataPath ".build/DerivedData" \
  build
```

### 修改后验证

```bash
# 文件路径: xcodebuild terminal output
# 函数: xcodebuild build
# 作用: 冷启动构建后，重复产物错误消失，只剩 Metal Toolchain 环境问题
CompileMetalFile /Users/shaun/Library/Mobile Documents/com~apple~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/SharedHost/Rendering/Shaders.metal (in target 'GameEngine_Ver_1' from project 'GameEngine_Ver_1')
# ... 中间资源复制与其他构建输出省略 ...
error: error: cannot execute tool 'metal' due to missing Metal Toolchain; use: xcodebuild -downloadComponent MetalToolchain

** BUILD FAILED **
```

### 结论

- 修复 `LogStoreManifest.plist` / `manifest.json` / `target-graph.txt` / `task-store.msgpack` 等重复产物冲突的关键，不是改业务代码，而是清理掉同步根里的历史 `DerivedData`。
- 后续不能再使用 `-derivedDataPath "GameEngine_Ver_1/.build/DerivedData"`。
- 正确做法是使用仓库根的 `-derivedDataPath ".build/DerivedData"`，或者直接让 Xcode 使用默认 `DerivedData`。

## 修改 6：编译错误排障：`Cannot find 'selected' in scope`

### 编译器现象

```bash
# 文件路径: Swift 编译器诊断
# 函数: MotionEditorPhase1Runtime.tick(ctx:)
# 作用: Phase3 重构收尾时，诊断分支里残留了旧变量名 selected
/Users/shaun/Library/Mobile Documents/com~apple~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift:1107:29 Cannot find 'selected' in scope
```

### 原因

`Phase3` 把这段逻辑从旧的 `selectedFbxPreviewContext` 迁移成了 `selectedImportedPreviewContext` / `selectedImportedContext`，但在 test pose 诊断和 animated skeleton line 生成分支里还残留了 `selected.entry`、`selected.index` 这类旧变量名，导致局部作用域里已经没有 `selected` 可以解析。

### 修改前

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: tick(ctx:)
// 作用: 修改前外层已经改名为 selectedImportedContext，但内层日志与 debug line 仍然错误引用 selected
if activePreviewSource == .fbx,
   fbxPreviewSkinnedEnabled,
   fbxPreviewAutoTestPoseEnabled,
   let selectedImportedContext = selectedImportedPreviewContext,
   let skin = selectedImportedSkin,
   let runtimeAsset = currentRuntimeSkeletalAsset(assets: ctx.assets),
   let globalDbg = runtimeSkeletonDebugFacts(assets: ctx.assets),
   let _ = fbxGlobalPoseController.ensureSkeletonLoadedIfNeeded(
        assetHandle: runtimeAsset.handle,
        skeleton: globalDbg
   ) {
    // ... 其他全局 pose 重建逻辑不变 ...
    let selectedTestPosePaletteModel = currentSelectedImportedPreviewPaletteModel(assets: ctx.assets)
    // ... 其他 joint #1 诊断前置条件不变 ...
    let e = selected.entry
    let selectedIdx = selected.index
    // ... 其他 joint #1 world/local 诊断计算不变 ...
    let e = selected.entry
    let modelMatrix = e.modelGlobal * simd_float4x4.scaleUniform(fbxPreviewMeshScale)
}
```

### 修改后

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: tick(ctx:)
// 作用: 修改后统一使用外层已解包的 selectedImportedContext，避免作用域漂移和残留旧变量名
if activePreviewSource == .fbx,
   fbxPreviewSkinnedEnabled,
   fbxPreviewAutoTestPoseEnabled,
   let selectedImportedContext = selectedImportedPreviewContext,
   let skin = selectedImportedSkin,
   let runtimeAsset = currentRuntimeSkeletalAsset(assets: ctx.assets),
   let globalDbg = runtimeSkeletonDebugFacts(assets: ctx.assets),
   let _ = fbxGlobalPoseController.ensureSkeletonLoadedIfNeeded(
        assetHandle: runtimeAsset.handle,
        skeleton: globalDbg
   ) {
    // ... 其他全局 pose 重建逻辑不变 ...
    let selectedTestPosePaletteModel = currentSelectedImportedPreviewPaletteModel(assets: ctx.assets)
    // ... 其他 joint #1 诊断前置条件不变 ...
    let e = selectedImportedContext.entry
    let selectedIdx = selectedImportedContext.index
    // ... 其他 joint #1 world/local 诊断计算不变 ...
    let e = selectedImportedContext.entry
    let modelMatrix = e.modelGlobal * simd_float4x4.scaleUniform(fbxPreviewMeshScale)
}
```

### 说明

- 这个错误不是新的架构问题，而是变量重命名后的残留引用没有收干净。
- 修正方式不是回退 `Phase3`，而是让这段分支正式依赖统一后的 `selectedImportedContext`。

## 最终结果

- `方案2 Phase3` 已经把 `ToolState`、UI 面板、宿主、runtime 的 preview 状态统一到 `PreviewSource + RenderMeshResource` 语义下。
- `GameDemo1` target、scheme、目录文件已从工程中移除。
- `Multiple commands produce ... LogStoreManifest.plist` 的真正根因已经定位并排除：不能把 `DerivedData` 放进同步根 `GameEngine_Ver_1/.build/DerivedData`。
- 当前构建剩余阻塞项只剩环境问题：`Metal Toolchain` 缺失。
- `MotionEditorPhase1Runtime.swift:1107:29 Cannot find 'selected' in scope` 已修复，相关代码改为统一使用 `selectedImportedContext`。
