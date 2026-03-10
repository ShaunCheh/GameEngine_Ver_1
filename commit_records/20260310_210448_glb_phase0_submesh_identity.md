# 20260310_210448_glb_phase0_submesh_identity

## 背景

这次修改对应 `GLB 多 mesh 角色化计划` 的 `方案2 Phase0`，目标是先把 `GLB` 的“资源身份层”冻结下来，而不是直接进入 per-mesh extractor：

- 先让代码库能够稳定表达“同一个 `GLB` asset 下的单个 submesh / primitive”。
- 让 `RenderMeshResource`、`AssetManager`、`MotionEditor` 的 `GLB` panel/runtime 都围绕同一套正式 identity 工作。
- 旧的 `.glb(name:)` 保留为兼容 alias，先不打断当前 merged loader 主链路。
- 真正的 per-mesh 几何提取，留到 `方案2 Phase1` 再做。

这一阶段的重点，是把“UI 看见的 mesh 项”和“engine 承认的 mesh resource identity”对齐。

## 时间戳来源

```bash
# 文件路径: system date
# 函数: shell command
# 作用: 生成本次记录文件名使用的时间戳前缀
date +"%Y%m%d_%H%M%S"
```

执行结果：`20260310_210448`

## 修改文件

- `GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift`
- `GameEngine_Ver_1/SharedHost/Assets/AssetManager.swift`
- `GameEngine_Ver_1/MotionEditorApp/Runtime/SkeletonEditing/MotionEditorSkeletonGizmoController.swift`
- `GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolEvents.swift`
- `GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolState.swift`
- `GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorGlbPanelView_macOS.swift`
- `GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift`

## 修改 1：`Renderer` 里冻结 `GLB submesh` 正式身份模型

### 修改前

```swift
// 文件路径: GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift
// 函数: RenderMeshResource
// 作用: 修改前 GLB 只有 asset 级 identity，无法表达同一个 GLB 下的不同 node / mesh / primitive
enum RenderMeshResource: Hashable {
    case obj(name: String)
    case stl(name: String)
    /// glTF binary container.
    case glb(name: String)
    /// In-memory mesh uploaded via `AssetManager` (used for FBX Phase 1 preview).
    case fbx(name: String)
}
```

### 修改后

```swift
// 文件路径: GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift
// 函数: RenderGlbSubmeshKey, RenderMeshResource.glbAssetName, RenderMeshResource.legacyMergedGlbResource, RenderMeshResource.debugIdentityLabel
// 作用: Phase0 引入正式 GLB submesh identity，并保留旧 `.glb(name:)` 作为过渡 alias
struct RenderGlbSubmeshKey: Hashable, Equatable, CustomStringConvertible {
    var assetName: String
    var nodeIndex: Int
    var meshIndex: Int
    var primitiveIndex: Int

    var debugIdentityLabel: String {
        "\(assetName)#node\(nodeIndex)-mesh\(meshIndex)-prim\(primitiveIndex)"
    }

    var description: String { debugIdentityLabel }
}

enum RenderMeshResource: Hashable {
    case obj(name: String)
    case stl(name: String)
    /// Legacy merged glTF binary container.
    /// Kept as a compatibility alias for the current single-mesh GLB path.
    case glb(name: String)
    /// Stable GLB submesh identity used by the upcoming multi-mesh MotionEditor path.
    case glbSubmesh(RenderGlbSubmeshKey)
    case fbx(name: String)

    var glbAssetName: String? {
        switch self {
        case .glb(let name):
            return name
        case .glbSubmesh(let key):
            return key.assetName
        default:
            return nil
        }
    }

    var legacyMergedGlbResource: RenderMeshResource? {
        guard let assetName = glbAssetName else { return nil }
        return .glb(name: assetName)
    }

    var debugIdentityLabel: String {
        switch self {
        case .obj(let name):
            return "obj:\(name)"
        case .stl(let name):
            return "stl:\(name)"
        case .glb(let name):
            return "glb:\(name)"
        case .glbSubmesh(let key):
            return "glbSubmesh:\(key.debugIdentityLabel)"
        case .fbx(let name):
            return "fbx:\(name)"
        }
    }
}
```

## 修改 2：`AssetManager` 从只认 `.glb(name:)` 扩展为“新 identity + 旧 alias”兼容桥

### 修改前

```swift
// 文件路径: GameEngine_Ver_1/SharedHost/Assets/AssetManager.swift
// 函数: buildRuntimeSkeletalAssetFactsForGlb(name:), getRuntimeSkeletalAssetHandle(for:), loadMeshGPU(resource:variant:)
// 作用: 修改前 GLB runtime facts、handle 反查、GPU mesh 加载都只认 `.glb(name:)`
private func buildRuntimeSkeletalAssetFactsForGlb(name: String) -> RuntimeSkeletalAssetFacts? {
    let resource: RenderMeshResource = .glb(name: name)
    let handle = runtimeSkeletalAssetHandleForGlb(name: name)
    return RuntimeSkeletalAssetFacts(
        handle: handle,
        skeleton: RuntimeSkeletonFacts(debugFacts: skeletonDebug),
        // Current MotionEditor GLB path consumes one merged mesh resource per GLB.
        meshEntries: [
            RuntimeSkeletalAssetMeshEntry(
                meshName: name,
                meshResource: resource,
                modelGlobal: matrix_identity_float4x4
            )
        ],
        skinningByMeshResource: [
            resource: RuntimeMeshSkinningFacts(
                gltfSkinning: skinning,
                skeletonDebug: skeletonDebug
            )
        ]
    )
}

func getRuntimeSkeletalAssetHandle(for meshResource: RenderMeshResource) -> RuntimeSkeletalAssetHandle? {
    if let handle = runtimeSkeletalAssetHandleByMeshResource[meshResource] {
        return handle
    }
    guard case .glb(let name) = meshResource else { return nil }
    let handle = runtimeSkeletalAssetHandleForGlb(name: name)
    runtimeSkeletalAssetHandleByMeshResource[meshResource] = handle
    return handle
}

private func loadMeshGPU(resource: RenderMeshResource, variant: MeshGPUVariant) -> MeshGPU? {
    switch resource {
    case .glb(let name):
        guard let data = getOrLoadBlob(name: name, ext: "glb") else { return nil }
        switch variant {
        case .rigid:
            return /* merged rigid loader */
        case .skinned:
            return /* merged skinned loader */
        }
    default:
        break
    }
}
```

### 修改后

```swift
// 文件路径: GameEngine_Ver_1/SharedHost/Assets/AssetManager.swift
// 函数: buildRuntimeSkeletalAssetFactsForGlb(name:), runtimeGlbSkinningFacts(in:for:), getRuntimeSkeletalAssetHandle(for:), loadMeshGPU(resource:variant:), loadMergedGlbMeshGPU(resourceName:variant:debugName:labelStem:)
// 作用: 在不提前拆 per-mesh extractor 的前提下，让新的 `.glbSubmesh(...)` 能共享 asset handle / skinning / GPU fallback 通路
private func buildRuntimeSkeletalAssetFactsForGlb(name: String) -> RuntimeSkeletalAssetFacts? {
    let resource: RenderMeshResource = .glb(name: name)
    let handle = runtimeSkeletalAssetHandleForGlb(name: name)
    return RuntimeSkeletalAssetFacts(
        handle: handle,
        skeleton: RuntimeSkeletonFacts(debugFacts: skeletonDebug),
        // Phase 0 compatibility:
        // - current MotionEditor GLB path still consumes one merged mesh resource per GLB
        // - stable `.glbSubmesh(...)` identities are introduced first and are wired to real
        //   multi-entry facts in Phase 2
        meshEntries: [
            RuntimeSkeletalAssetMeshEntry(
                meshName: name,
                meshResource: resource,
                modelGlobal: matrix_identity_float4x4
            )
        ],
        skinningByMeshResource: [
            resource: RuntimeMeshSkinningFacts(
                gltfSkinning: skinning,
                skeletonDebug: skeletonDebug
            )
        ]
    )
}

private func runtimeGlbSkinningFacts(
    in asset: RuntimeSkeletalAssetFacts,
    for meshResource: RenderMeshResource
) -> RuntimeMeshSkinningFacts? {
    if let exact = asset.skinningFacts(for: meshResource) {
        return exact
    }
    guard let legacy = meshResource.legacyMergedGlbResource,
          legacy != meshResource else {
        return nil
    }
    return asset.skinningFacts(for: legacy)
}

func getRuntimeSkeletalAssetHandle(for meshResource: RenderMeshResource) -> RuntimeSkeletalAssetHandle? {
    if let handle = runtimeSkeletalAssetHandleByMeshResource[meshResource] {
        return handle
    }
    guard let name = meshResource.glbAssetName else { return nil }
    let handle = runtimeSkeletalAssetHandleForGlb(name: name)
    runtimeSkeletalAssetHandleByMeshResource[meshResource] = handle
    if let legacy = meshResource.legacyMergedGlbResource {
        runtimeSkeletalAssetHandleByMeshResource[legacy] = handle
    }
    return handle
}

private func loadMeshGPU(resource: RenderMeshResource, variant: MeshGPUVariant) -> MeshGPU? {
    switch resource {
    case .glb(let name):
        return loadMergedGlbMeshGPU(
            resourceName: name,
            variant: variant,
            debugName: "\(name).glb",
            labelStem: "Mesh.GLB"
        )

    case .glbSubmesh(let key):
        // Phase 0 only freezes the resource identity layer. Real per-mesh extraction lands in Phase 1,
        // so submesh identities still reuse the legacy merged loader as a compatibility bridge.
        return loadMergedGlbMeshGPU(
            resourceName: key.assetName,
            variant: variant,
            debugName: "\(key.debugIdentityLabel).glb [phase0 merged fallback]",
            labelStem: "Mesh.GLB.Submesh"
        )

    default:
        break
    }
}
```

## 修改 3：`GLB` 面板与 `ToolState` 从“按列表下标选 mesh”切到“按正式 mesh identity 选 mesh”

### 修改前

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolEvents.swift
// 函数: MotionEditorToolEvent
// 作用: 修改前 GLB 面板选择事件按 index 传递，列表顺序就是事实来源
enum MotionEditorToolEvent: Equatable {
    case glbPreviewClearLog
    /// Select a mesh entry in the GLB preview list by index.
    case glbPreviewSelectMesh(index: Int)
}
```

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolState.swift
// 函数: GlbPreviewMeshListItem, getGlbPreviewSelectedMeshIndex(), setGlbPreviewSelectedMeshIndex(_)
// 作用: 修改前 ToolState 对 GLB mesh 的持有方式仍是 UI 字符串 resourceName + selected index
struct GlbPreviewMeshListItem: Equatable {
    var index: Int
    /// UI-only mesh identity for the pre-phase GLB panel.
    var resourceName: String
    var displayName: String
    var triangleCount: Int
}

private var glbPreviewMeshList: [GlbPreviewMeshListItem] = []
private var glbPreviewSelectedMeshIndex: Int? = nil

var onGlbPreviewSelectedMeshIndexChanged: ((Int?) -> Void)?

func getGlbPreviewSelectedMeshIndex() -> Int? { /* ... */ }
func setGlbPreviewSelectedMeshIndex(_ idx: Int?) { /* ... */ }
```

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorGlbPanelView_macOS.swift
// 函数: init(tools:), tableViewSelectionDidChange(_), syncMeshSelectionUI()
// 作用: 修改前 panel 通过 selectedRow/index 跟 runtime 同步，选中态绑定在列表顺序上
private var meshList: [MotionEditorToolState.GlbPreviewMeshListItem] = []
private var selectedMeshIndex: Int? = nil

tools.onGlbPreviewSelectedMeshIndexChanged = { [weak self] idx in
    DispatchQueue.main.async {
        self?.selectedMeshIndex = idx
        self?.syncMeshSelectionUI()
    }
}

func tableViewSelectionDidChange(_ notification: Notification) {
    let row = meshTableView.selectedRow
    if row >= 0, row < meshList.count {
        let idx = row
        if selectedMeshIndex == idx { return }
        tools.setGlbPreviewSelectedMeshIndex(idx)
        tools.enqueue(.glbPreviewSelectMesh(index: idx))
    }
}
```

### 修改后

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolEvents.swift
// 函数: MotionEditorToolEvent
// 作用: GLB 面板选择事件改为直接传递稳定 mesh identity，而不是 UI 列表下标
enum MotionEditorToolEvent: Equatable {
    case glbPreviewClearLog
    /// Select a mesh entry in the GLB preview list by stable mesh identity.
    case glbPreviewSelectMesh(resource: RenderMeshResource)
}
```

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolState.swift
// 函数: GlbPreviewMeshListItem, getGlbPreviewSelectedMeshResource(), setGlbPreviewSelectedMeshResource(_)
// 作用: ToolState 的 GLB mesh 列表项改为持有正式 `RenderMeshResource`，选中态也改为存 meshResource
struct GlbPreviewMeshListItem: Equatable {
    var index: Int
    /// Stable runtime mesh identity for one GLB submesh.
    var meshResource: RenderMeshResource
    var displayName: String
    var triangleCount: Int
}

private var glbPreviewMeshList: [GlbPreviewMeshListItem] = []
private var glbPreviewSelectedMeshResource: RenderMeshResource? = nil

var onGlbPreviewSelectedMeshResourceChanged: ((RenderMeshResource?) -> Void)?

func getGlbPreviewSelectedMeshResource() -> RenderMeshResource? { /* ... */ }
func setGlbPreviewSelectedMeshResource(_ resource: RenderMeshResource?) { /* ... */ }
```

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorGlbPanelView_macOS.swift
// 函数: init(tools:), tableViewSelectionDidChange(_), syncMeshSelectionUI()
// 作用: panel 选中态改为跟 `meshResource` 对齐，避免列表重排后 index 漂移
private var meshList: [MotionEditorToolState.GlbPreviewMeshListItem] = []
private var selectedMeshResource: RenderMeshResource? = nil

tools.onGlbPreviewSelectedMeshResourceChanged = { [weak self] resource in
    DispatchQueue.main.async {
        self?.selectedMeshResource = resource
        self?.syncMeshSelectionUI()
    }
}

func tableViewSelectionDidChange(_ notification: Notification) {
    let row = meshTableView.selectedRow
    if row >= 0, row < meshList.count {
        let item = meshList[row]
        if selectedMeshResource == item.meshResource { return }
        tools.setGlbPreviewSelectedMeshResource(item.meshResource)
        tools.enqueue(.glbPreviewSelectMesh(resource: item.meshResource))
        statusLabel.stringValue = "Selected mesh #\(item.index)"
    }
}

private func syncMeshSelectionUI() {
    guard let selectedMeshResource,
          let idx = meshList.firstIndex(where: { $0.meshResource == selectedMeshResource }) else {
        meshTableView.deselectAll(nil)
        return
    }
    meshTableView.selectRowIndexes(IndexSet(integer: idx), byExtendingSelection: false)
}
```

## 修改 4：`MotionEditorPhase1Runtime` 让 `GLB` panel snapshot 产出正式 `.glbSubmesh(...)`

### 修改前

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: GlbPreviewMeshEntry, ensureGlbPreviewSnapshotLoaded(tools:assets:), loadGlbPreviewSnapshot(resourceName:assets:), appendGlbPreviewSelectionLog(entry:tools:prefix:)
// 作用: 修改前 GLB 面板快照只生成字符串 resourceName，并通过 selected index 在 panel/runtime 间流转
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
private var glbPreviewMeshes: [GlbPreviewMeshEntry] = []
private var glbPreviewSelectedMeshIndex: Int? = nil

let selected: Int? = {
    if let preferred = tools.getGlbPreviewSelectedMeshIndex(),
       preferred >= 0,
       preferred < snapshot.entries.count {
        return preferred
    }
    return snapshot.entries.isEmpty ? nil : 0
}()

entries.append(GlbPreviewMeshEntry(
    index: itemIndex,
    resourceName: "\(resourceName)#node\(nodeIndex)-mesh\(meshIndex)-prim\(primitiveIndex)",
    displayName: displayName,
    triangleCount: triangleCount,
    nodeName: nodeName,
    meshName: meshName,
    meshIndex: meshIndex,
    primitiveIndex: primitiveIndex,
    vertexCount: positionCount,
    indexCount: indexCount
))

case .glbPreviewSelectMesh(let idx):
    let clamped: Int? = {
        if idx < 0 { return nil }
        if idx >= glbPreviewMeshes.count { return nil }
        return idx
    }()
    glbPreviewSelectedMeshIndex = clamped
    ctx.tools.setGlbPreviewSelectedMeshIndex(clamped)
```

### 修改后

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: GlbPreviewMeshEntry, ensureGlbPreviewSnapshotLoaded(tools:assets:), loadGlbPreviewSnapshot(resourceName:assets:), glbPreviewEntry(for:), appendGlbPreviewSelectionLog(entry:tools:prefix:)
// 作用: runtime 在 GLB panel 快照阶段就生成正式 `.glbSubmesh(RenderGlbSubmeshKey(...))`，并按稳定 mesh identity 选择和记录日志
private struct GlbPreviewMeshEntry {
    var index: Int
    var meshResource: RenderMeshResource
    var displayName: String
    var triangleCount: Int
    var nodeName: String
    var meshName: String
    var meshIndex: Int
    var primitiveIndex: Int
    var vertexCount: Int
    var indexCount: Int
}
private var glbPreviewMeshes: [GlbPreviewMeshEntry] = []
private var glbPreviewSelectedMeshResource: RenderMeshResource? = nil

let selected: RenderMeshResource? = {
    if let preferred = tools.getGlbPreviewSelectedMeshResource(),
       snapshot.entries.contains(where: { $0.meshResource == preferred }) {
        return preferred
    }
    return snapshot.entries.first?.meshResource
}()

let meshResource: RenderMeshResource = .glbSubmesh(
    RenderGlbSubmeshKey(
        assetName: resourceName,
        nodeIndex: nodeIndex,
        meshIndex: meshIndex,
        primitiveIndex: primitiveIndex
    )
)
entries.append(GlbPreviewMeshEntry(
    index: itemIndex,
    meshResource: meshResource,
    displayName: displayName,
    triangleCount: triangleCount,
    nodeName: nodeName,
    meshName: meshName,
    meshIndex: meshIndex,
    primitiveIndex: primitiveIndex,
    vertexCount: positionCount,
    indexCount: indexCount
))

let meshList = entries.map { entry in
    MotionEditorToolState.GlbPreviewMeshListItem(
        index: entry.index,
        meshResource: entry.meshResource,
        displayName: entry.displayName,
        triangleCount: entry.triangleCount
    )
}

private func glbPreviewEntry(for resource: RenderMeshResource) -> GlbPreviewMeshEntry? {
    glbPreviewMeshes.first { $0.meshResource == resource }
}

private func appendGlbPreviewSelectionLog(
    entry: GlbPreviewMeshEntry,
    tools: MotionEditorToolState,
    prefix: String = "[GLBPanel] select"
) {
    tools.appendGlbPreviewLogLine(
        "\(prefix) index=\(entry.index) res=\(entry.meshResource.debugIdentityLabel) node=\(entry.nodeName) mesh=\(entry.meshName) prim=\(entry.primitiveIndex) verts=\(entry.vertexCount) indices=\(entry.indexCount) tris=\(entry.triangleCount)"
    )
}

case .glbPreviewSelectMesh(let resource):
    let selected = glbPreviewEntry(for: resource)?.meshResource
    glbPreviewSelectedMeshResource = selected
    ctx.tools.setGlbPreviewSelectedMeshResource(selected)
```

## 修改 5：`Gizmo` 的骨架缓存源从“.glb case 判断”收敛到 `glbAssetName`

### 修改前

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/Runtime/SkeletonEditing/MotionEditorSkeletonGizmoController.swift
// 函数: skeletonSourceKey(for:)
// 作用: 修改前只有 `.glb(name:)` 会被当作 GLB skeleton source，未来 `.glbSubmesh(...)` 会被误判到 imported 分支
private func skeletonSourceKey(for resource: RenderMeshResource) -> SkeletonSourceKey {
    switch resource {
    case .glb(let name):
        return .glb(name)
    default:
        return .imported(resource)
    }
}
```

### 修改后

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/Runtime/SkeletonEditing/MotionEditorSkeletonGizmoController.swift
// 函数: skeletonSourceKey(for:)
// 作用: 所有 GLB 资源（包括 `.glbSubmesh(...)`）都按 asset 维度共用同一个 skeleton source key
private func skeletonSourceKey(for resource: RenderMeshResource) -> SkeletonSourceKey {
    if let assetName = resource.glbAssetName {
        return .glb(assetName)
    }
    return .imported(resource)
}
```

## 验证

### 构建命令

```bash
# 文件路径: /Users/shaun/Library/Mobile Documents/com~apple~CloudDocs/Develop/GameEngine_Ver_1
# 函数: xcodebuild build
# 作用: 验证 Phase0 identity 改动是否引入新的 Swift 编译阻断
DEVELOPER_DIR="/Applications/Xcode.app/Contents/Developer" xcodebuild -project "GameEngine_Ver_1.xcodeproj" -scheme "GameEngine_Ver_1" -configuration Debug -derivedDataPath "./.build/DerivedData" build
```

### 构建结果

- `xcodebuild` 仍然能进入正常编译流程。
- 本次没有暴露新的 Swift 编译阻断。
- 最终失败点仍然是已有环境问题，而不是这次代码改动：
  - `cannot execute tool 'metal' due to missing Metal Toolchain`

### IDE 诊断说明

- `ReadLints` 在 `MotionEditorPhase1Runtime.swift` 上返回了大量 `SourceKit` 未解析符号错误。
- 但这些诊断与本地 `xcodebuild` 实际结果不一致，属于当前索引/诊断状态噪音；实际构建仍然走到了 `Metal` 阶段才失败。

## 当前边界说明

这次 `Phase0` 已经完成的是：

- 代码库里已经有正式的 `GLB submesh identity`：`.glbSubmesh(RenderGlbSubmeshKey(...))`
- `GLB` 面板、`ToolState`、runtime 日志与选择状态，都围绕正式 identity 工作
- `AssetManager` 能把新的 submesh identity 反查回同一个 `GLB asset handle`

这次 `Phase0` 还没有完成的是：

- 还没有把 `GltfMeshLoader` / `GltfSkinnedMeshLoader` 拆成真正的 per-mesh extractor
- `.glbSubmesh(...)` 目前仍通过 merged loader fallback 到旧 `.glb(name:)` 几何结果
- `RuntimeSkeletalAssetFacts(meshEntries[])` 还没有变成真正的一 asset 对多 meshEntries；这部分留给 `方案2 Phase1 / Phase2`
