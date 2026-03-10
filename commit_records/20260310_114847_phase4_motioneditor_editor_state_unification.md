# 20260310_114847_phase4_motioneditor_editor_state_unification

## 背景

这次修改对应 `FBX/glb` 在 `MotionEditor` 内运行时归一方案的 `Phase 4`。

目标不是继续加一层适配，而是继续压缩 `MotionEditor` 内残留的 `FBX` 专用运行时私有状态，把编辑器状态收敛成两类：

- 统一 runtime facts 真源，仍由 `AssetManager` 提供
- 编辑器 UI / 交互状态，只在 `MotionEditorPhase1Runtime` 内保存

本轮实际修改文件：

- `GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift`

## 时间戳来源

```bash
# 文件: system date
# 函数: shell command
# 作用: 生成本次记录文件名使用的时间戳
date +"%Y%m%d_%H%M%S"
```

执行结果：`20260310_114847`

## 修改 1：删除编辑器 runtime 私有 asset handle 与 selected palette 缓存

### 修改前

`MotionEditorPhase1Runtime` 里仍然保留了一组 `FBX` 专用私有状态：

- `fbxImportedAssetHandle`
- `fbxSelectedTestPosePaletteModel`
- 三组按 `tempName: String` 建索引的缓存

这意味着编辑器 runtime 自己还在保存一部分“资产身份”和“当前 mesh 派生 palette”。

```swift
// 文件: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: MotionEditorPhase1Runtime 存储属性
// 修改前: runtime 私有状态中仍保存 imported asset handle、selected mesh palette，以及按 tempName 组织的诊断缓存
private var fbxGlobalSkeletonRestGlobalsModel: [simd_float4x4] = []
private var fbxGlobalTestPoseGlobals: [simd_float4x4]? = nil
private var fbxSelectedTestPosePaletteModel: [simd_float4x4]? = nil

private var fbxPreviewSkinSourceDiagByTempName: [String: [String]] = [:]
private var fbxImportedAssetHandle: RuntimeSkeletalAssetHandle? = nil
private var fbxRotationArmSamplesByTempName: [String: [FbxArmSample]] = [:]
private var fbxPreviewModelXformExtrasByTempName: [String: String] = [:]
```

### 修改后

这次把 asset 真源从 `MotionEditorPhase1Runtime` 拿掉，只保留：

- asset-level 的 `fbxGlobalTestPoseGlobals`
- 按 `RenderMeshResource` 建索引的导入期 / 诊断期缓存

```swift
// 文件: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: MotionEditorPhase1Runtime 存储属性
// 修改后: runtime 只保留 asset-level pose 状态；mesh 级诊断缓存统一按 RenderMeshResource 组织
private var fbxGlobalSkeletonRestGlobalsModel: [simd_float4x4] = []

// Asset-level animated globals shared by all imported preview meshes.
// Per-mesh palettes must be derived from this using the active mesh resource.
private var fbxGlobalTestPoseGlobals: [simd_float4x4]? = nil

// Phase 4:
// - asset truth stays in AssetManager and is addressed by RenderMeshResource
// - editor runtime only keeps UI state + asset-level pose state here
// - per-mesh diagnostic caches are keyed by mesh resource, not temp-name strings
private var fbxPreviewSkinSourceDiagByMeshResource: [RenderMeshResource: [String]] = [:]
private var fbxRotationArmSamplesByMeshResource: [RenderMeshResource: [FbxArmSample]] = [:]
private var fbxPreviewModelXformExtrasByMeshResource: [RenderMeshResource: String] = [:]
```

## 修改 2：当前 skeletal asset 改为通过当前 mesh resource 反查

### 修改前

`currentRuntimeSkeletalAsset` 仍依赖 `fbxImportedAssetHandle`。

这说明虽然统一 runtime registry 已经建立，但编辑器 runtime 还保留了一份额外 asset identity。

```swift
// 文件: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: currentSelectedFbxPreviewContext(), currentRuntimeSkeletalAsset(assets:)
// 修改前: 当前 mesh resource 只在局部临时拼接；当前 skeletal asset 仍依赖 runtime 私有 handle
private func currentSelectedFbxPreviewContext() -> (index: Int, entry: FbxPreviewMeshEntry, resource: RenderMeshResource, modelMatrix: simd_float4x4)? {
    guard let idx = fbxPreviewSelectedMeshIndex, idx >= 0, idx < fbxPreviewMeshes.count else { return nil }
    let entry = fbxPreviewMeshes[idx]
    let resource: RenderMeshResource = .fbxTemp(name: entry.name)
    let modelMatrix = entry.modelGlobal * simd_float4x4.scaleUniform(fbxPreviewMeshScale)
    return (idx, entry, resource, modelMatrix)
}

private func currentRuntimeSkeletalAsset(assets: AssetManager) -> RuntimeSkeletalAssetFacts? {
    guard let handle = fbxImportedAssetHandle else { return nil }
    return assets.getOrLoadRuntimeSkeletalAsset(handle: handle)
}
```

### 修改后

这次新增了一组小 helper，把 “preview mesh entry -> `RenderMeshResource` -> 当前 skeletal asset” 串起来：

- `fbxPreviewResource(named:)`
- `fbxPreviewResource(for:)`
- `currentFbxPreviewAssetAnchorResource()`
- `currentFbxPreviewImportedAssetHandles(assets:)`

然后 `currentRuntimeSkeletalAsset` 直接按当前 resource 反查统一 registry。

```swift
// 文件: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: fbxPreviewResource(named:), fbxPreviewResource(for:), currentFbxPreviewAssetAnchorResource(), currentRuntimeSkeletalAsset(assets:)
// 修改后: 当前 skeletal asset 不再依赖 runtime 私有 handle，而是通过当前 mesh resource 反查 AssetManager
private func fbxPreviewResource(named name: String) -> RenderMeshResource {
    .fbxTemp(name: name)
}

private func fbxPreviewResource(for entry: FbxPreviewMeshEntry) -> RenderMeshResource {
    fbxPreviewResource(named: entry.name)
}

private func currentFbxPreviewAssetAnchorResource() -> RenderMeshResource? {
    if let selected = currentSelectedFbxPreviewContext() {
        return selected.resource
    }
    guard let first = fbxPreviewMeshes.first else { return nil }
    return fbxPreviewResource(for: first)
}

private func currentRuntimeSkeletalAsset(assets: AssetManager) -> RuntimeSkeletalAssetFacts? {
    guard let resource = currentFbxPreviewAssetAnchorResource() else { return nil }
    return assets.getOrLoadRuntimeSkeletalAsset(for: resource)
}
```

## 修改 3：当前选中 mesh 的 test pose palette 改成派生值，不再长期缓存

### 修改前

在 `makeFrame(...)` 里，`fbxSelectedTestPosePaletteModel` 会在每帧被写回，并被后续诊断和 debug skeleton 直接消费。

这本质上是一份“当前选中 mesh 对应的派生结果”，但之前被保存成了 runtime 状态。

```swift
// 文件: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: makeFrame(ctx:)
// 修改前: 当前选中 mesh 的 palette 被保存为 runtime 状态，和 asset-level globals 并存
fbxGlobalTestPoseGlobals = nil
fbxSelectedTestPosePaletteModel = nil

if let paletteGlobal = fbxGlobalPoseController.paletteJointMatricesModel,
   paletteGlobal.count == globalDbg.inverseBindMatrices.count,
   !paletteGlobal.isEmpty {
    importedAnimatedGlobals = zip(paletteGlobal, globalDbg.inverseBindMatrices).map { palette, invBind in
        palette * simd_inverse(invBind)
    }
    fbxGlobalTestPoseGlobals = importedAnimatedGlobals
    fbxSelectedTestPosePaletteModel = importedPaletteForMesh(
        resource: selected.resource,
        assets: ctx.assets,
        globalsAnimated: importedAnimatedGlobals
    )
}

if let palette = fbxSelectedTestPosePaletteModel,
   palette.count == skin.inverseBindMatrices.count,
   palette.count == skin.jointParents.count,
   !palette.isEmpty {
    // ...
}
```

### 修改后

这次把它改成“当前帧局部派生值”：

- 真状态只保留 `fbxGlobalTestPoseGlobals`
- 当前选中 mesh 的 palette 改由 `currentSelectedFbxPreviewPaletteModel(assets:)` 即时计算

```swift
// 文件: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: currentSelectedFbxPreviewPaletteModel(assets:), makeFrame(ctx:)
// 修改后: 当前选中 mesh 的 palette 不再落入长期状态，而是由 asset-level globals + selected resource 即时派生
private func currentSelectedFbxPreviewPaletteModel(assets: AssetManager) -> [simd_float4x4]? {
    guard let selected = currentSelectedFbxPreviewContext(),
          let globalsAnimated = fbxGlobalTestPoseGlobals else { return nil }
    return importedPaletteForMesh(
        resource: selected.resource,
        assets: assets,
        globalsAnimated: globalsAnimated
    )
}

fbxGlobalTestPoseGlobals = nil

if let paletteGlobal = fbxGlobalPoseController.paletteJointMatricesModel,
   paletteGlobal.count == globalDbg.inverseBindMatrices.count,
   !paletteGlobal.isEmpty {
    importedAnimatedGlobals = zip(paletteGlobal, globalDbg.inverseBindMatrices).map { palette, invBind in
        palette * simd_inverse(invBind)
    }
    fbxGlobalTestPoseGlobals = importedAnimatedGlobals
}
let selectedTestPosePaletteModel = currentSelectedFbxPreviewPaletteModel(assets: ctx.assets)

if let palette = selectedTestPosePaletteModel,
   palette.count == skin.inverseBindMatrices.count,
   palette.count == skin.jointParents.count,
   !palette.isEmpty {
    // ...
}
```

## 修改 4：重新导入时按当前 preview meshes 反查旧 imported handles 再清理

### 修改前

重新导入逻辑依赖 `fbxImportedAssetHandle` 单字段来清理旧 asset，并清空按 `tempName` 组织的缓存。

```swift
// 文件: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: runFbxImportA2_2A(tools:assets:)
// 修改前: 旧 imported skeletal asset 的清理仍依赖 runtime 私有 handle
tools.setFbxPreviewMeshList([])
tools.setFbxPreviewSelectedMeshIndex(nil)
fbxPreviewSelectedMeshIndex = nil

if let handle = fbxImportedAssetHandle {
    assets.removeImportedSkeletonAsset(handle: handle)
    fbxImportedAssetHandle = nil
}

fbxPreviewSkinSourceDiagByTempName.removeAll(keepingCapacity: true)
fbxRotationArmSamplesByTempName.removeAll(keepingCapacity: true)
fbxPreviewModelXformExtrasByTempName.removeAll(keepingCapacity: true)
fbxGlobalSkeletonRestGlobalsModel.removeAll(keepingCapacity: true)
```

### 修改后

现在改成：

- 先通过当前 preview meshes 反查所有旧 imported handles
- 再循环清理 `AssetManager`
- 同时清空 resource-keyed 诊断缓存，并显式重置 `fbxGlobalTestPoseGlobals`

```swift
// 文件: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: currentFbxPreviewImportedAssetHandles(assets:), runFbxImportA2_2A(tools:assets:)
// 修改后: 导入重置逻辑不再依赖 fbxImportedAssetHandle，而是通过当前 preview meshes 反查旧 imported handles
private func currentFbxPreviewImportedAssetHandles(assets: AssetManager) -> [ImportedSkeletonAssetHandle] {
    var ordered: [ImportedSkeletonAssetHandle] = []
    var seen: Set<ImportedSkeletonAssetHandle> = []
    for entry in fbxPreviewMeshes {
        let resource = fbxPreviewResource(for: entry)
        guard let handle = assets.getImportedSkeletonAssetHandle(for: resource),
              seen.insert(handle).inserted else { continue }
        ordered.append(handle)
    }
    return ordered
}

let previousImportedAssetHandles = currentFbxPreviewImportedAssetHandles(assets: assets)

tools.setFbxPreviewMeshList([])
tools.setFbxPreviewSelectedMeshIndex(nil)
fbxPreviewSelectedMeshIndex = nil

for handle in previousImportedAssetHandles {
    assets.removeImportedSkeletonAsset(handle: handle)
}

fbxPreviewSkinSourceDiagByMeshResource.removeAll(keepingCapacity: true)
fbxRotationArmSamplesByMeshResource.removeAll(keepingCapacity: true)
fbxPreviewModelXformExtrasByMeshResource.removeAll(keepingCapacity: true)
fbxGlobalSkeletonRestGlobalsModel.removeAll(keepingCapacity: true)
fbxGlobalTestPoseGlobals = nil
```

## 修改 5：导入期 / 诊断期缓存改成围绕 `RenderMeshResource` 组织

### 修改前

导入环节里同一个 `tempName` 被重复用于：

- GPU 查询
- skinning facts 注册
- 诊断缓存
- rotation arm 采样缓存
- model extras 缓存

也就是 `tempName: String` 仍在承担 mesh identity。

```swift
// 文件: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: runFbxImportA2_2A(tools:assets:)
// 修改前: 导入期多个缓存和注册入口都直接依赖 tempName 字符串
assets.setFbxTempMesh(name: tempName, mesh: one.mesh)

let gpuOk = assets.getOrLoadMeshGPU(resource: .fbxTemp(name: tempName), variant: .rigid) != nil

fbxPreviewSkinSourceDiagByTempName[tempName] = FBXSkinningExtractor.makeBindingDiagnostics(
    doc: doc,
    geometryId: sum.geometryId,
    skeleton: skel
)

importedSkinningByMeshResource[.fbxTemp(name: tempName)] = ImportedMeshSkinningFacts(
    meshResource: .fbxTemp(name: tempName),
    geometryId: sum.geometryId,
    skinning: skin
)

if !samples.isEmpty {
    fbxRotationArmSamplesByTempName[tempName] = samples
}

if let mid = modelId, let extra = fbxModelXformExtrasSummary(doc: doc, modelId: mid) {
    fbxPreviewModelXformExtrasByTempName[tempName] = extra
}
```

### 修改后

这次先在导入循环里统一生成 `resource`，之后所有导入期缓存和注册都围绕 `RenderMeshResource` 走。

```swift
// 文件: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: runFbxImportA2_2A(tools:assets:)
// 修改后: 导入期多个缓存和注册入口统一围绕 RenderMeshResource 组织，tempName 只保留为 fbxTemp 资源名输入
assets.setFbxTempMesh(name: tempName, mesh: one.mesh)
let resource = fbxPreviewResource(named: tempName)

let gpuOk = assets.getOrLoadMeshGPU(resource: resource, variant: .rigid) != nil

fbxPreviewSkinSourceDiagByMeshResource[resource] = FBXSkinningExtractor.makeBindingDiagnostics(
    doc: doc,
    geometryId: sum.geometryId,
    skeleton: skel
)

importedSkinningByMeshResource[resource] = ImportedMeshSkinningFacts(
    meshResource: resource,
    geometryId: sum.geometryId,
    skinning: skin
)

if !samples.isEmpty {
    fbxRotationArmSamplesByMeshResource[resource] = samples
}

if let mid = modelId, let extra = fbxModelXformExtrasSummary(doc: doc, modelId: mid) {
    fbxPreviewModelXformExtrasByMeshResource[resource] = extra
}
```

## 修改 6：mesh entry 注册、选中诊断与后续消费统一走 resource helper

### 修改前

虽然导入时已经有 `ImportedSkeletonAssetFacts`，但 mesh entry 注册和后续诊断消费仍然反复手写 `.fbxTemp(name: ...)`。

```swift
// 文件: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: runFbxImportA2_2A(tools:assets:)
// 修改前: mesh entry 注册和后续诊断消费仍直接拼接 .fbxTemp(name: ...)
ImportedSkeletonAssetMeshEntry(
    meshName: e.name,
    meshResource: .fbxTemp(name: e.name),
    geometryId: e.geometryId,
    modelId: e.modelId,
    modelName: e.modelName,
    modelGlobal: e.modelGlobal
)

if let selectedSkin = importedDiagnosticSkinning(for: .fbxTemp(name: selectedEntry.name), assets: assets) {
    fbxLogImportedSkinDiagnostics(
        tools: tools,
        entry: selectedEntry,
        skin: selectedSkin,
        palette: nil,
        tag: "importAutoSelect"
    )
}
```

### 修改后

现在这几处也统一复用 `fbxPreviewResource(...)` helper，避免再出现“同一个 mesh identity 在不同地方手写不同拼接方式”的问题。

```swift
// 文件: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: runFbxImportA2_2A(tools:assets:)
// 修改后: mesh entry 注册、选中诊断、Model extras 查询统一走 resource helper
ImportedSkeletonAssetMeshEntry(
    meshName: e.name,
    meshResource: fbxPreviewResource(for: e),
    geometryId: e.geometryId,
    modelId: e.modelId,
    modelName: e.modelName,
    modelGlobal: e.modelGlobal
)

if let selectedSkin = importedDiagnosticSkinning(for: fbxPreviewResource(for: selectedEntry), assets: assets) {
    fbxLogImportedSkinDiagnostics(
        tools: tools,
        entry: selectedEntry,
        skin: selectedSkin,
        palette: nil,
        tag: "importAutoSelect"
    )
}

if let extra = fbxPreviewModelXformExtrasByMeshResource[fbxPreviewResource(for: e)] {
    tools.appendFbxImportLogLine("[FBXModelXform] res=\(e.name) geoId=\(e.geometryId) modelId=\(mid) \(extra)")
}
```

## 结果

这次 `Phase 4` 实际收掉的是 `MotionEditor` 内几类最容易重新形成“双真源”的状态：

- `fbxImportedAssetHandle`
- `fbxSelectedTestPosePaletteModel`
- 三组按 `tempName` 组织的诊断缓存

收口后的状态关系更清晰：

- asset 真源：`AssetManager` 内的统一 skeletal asset registry
- asset-level pose 真状态：`fbxGlobalTestPoseGlobals`
- mesh 级派生结果：按当前 `RenderMeshResource` 即时计算
- 导入期 / 诊断期缓存：按 `RenderMeshResource` 索引，而不是按字符串 temp name 索引

## 当前验证情况

- 已基于本次实际落地代码整理前后对照
- 本轮没有提交 git commit
- 运行时完整构建仍受当前环境里的 `Metal Toolchain` 问题影响，尚未在这里完成最终 build 验证
