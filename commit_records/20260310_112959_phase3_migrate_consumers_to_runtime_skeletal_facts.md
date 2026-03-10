# 20260310_112959_phase3_migrate_consumers_to_runtime_skeletal_facts

## 背景

这次修改对应 `FBX/glb` 在 `MotionEditor` 内运行时归一方案的 `Phase 3`。

目标是把消费侧主链真正切到统一的 `RuntimeSkeletalAssetFacts` / `RuntimeMeshSkinningFacts`：

- `Renderer`
- `MotionEditorSkeletonGizmoController`
- `MotionEditorPhase1Runtime`

本轮涉及文件：

- `GameEngine_Ver_1/SharedHost/Assets/AssetManager.swift`
- `GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift`
- `GameEngine_Ver_1/MotionEditorApp/Runtime/SkeletonEditing/MotionEditorSkeletonGizmoController.swift`
- `GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift`

## 时间戳来源

```bash
# 文件: system date
# 函数: shell command
# 作用: 生成本次记录文件的时间戳
date +"%Y%m%d_%H%M%S"
```

执行结果：`20260310_112959`

## 修改 1：在 `AssetManager` 新增统一 runtime skeleton debug 入口

### 修改前

虽然 `Phase 2` 已经有了 `RuntimeSkeletalAssetFacts` registry，但消费侧要拿“当前 mesh 可消费的 skeleton debug”时，仍然只能走 imported 专用入口：

```swift
// 文件: GameEngine_Ver_1/SharedHost/Assets/AssetManager.swift
// 函数: getImportedSkeletonDebugFactsAdaptedToMesh(for:)
// 修改前: 只有 imported FBX 的 skeleton debug 适配入口，消费侧还没有统一 runtime 入口
func getImportedSkeletonDebugFactsAdaptedToMesh(for meshResource: RenderMeshResource) -> ImportedSkeletonDebugFacts? {
    guard let handle = importedSkeletonAssetHandleByMeshResource[meshResource],
          let asset = importedSkeletonAssets[handle],
          let skinFacts = asset.skinningFacts(for: meshResource) else { return nil }

    let skeleton = asset.skeletonDebug
    let skin = RuntimeMeshSkinningFacts(importedSkinning: skinFacts.skinning)
    let jointCount = skeleton.jointParents.count
    guard jointCount > 0,
          skeleton.jointBindGlobalsModel.count == jointCount,
          skin.jointParents.count == jointCount,
          skin.inverseBindMatrices.count == jointCount,
          skin.jointMatricesRestPose.count == jointCount else {
        return nil
    }

    let jointBindGlobalsModel: [simd_float4x4] = skeleton.jointBindGlobalsModel.map { bindGlobal in
        skin.assetToMeshBindTransform * bindGlobal
    }
    // ...
}
```

### 修改后

这次把“按 mesh 生成可消费 skeleton debug”的核心逻辑提成了一个统一 helper：

- `makeRuntimeSkeletonDebugFactsAdaptedToMesh(skeleton:skin:)`

然后在此基础上新增了真正的统一入口：

- `getOrLoadRuntimeSkeletonDebugFactsAdaptedToMesh(for:)`

这样后续消费侧不需要再关心“这是 imported 还是 glb”。

```swift
// 文件: GameEngine_Ver_1/SharedHost/Assets/AssetManager.swift
// 函数: makeRuntimeSkeletonDebugFactsAdaptedToMesh(skeleton:skin:)
// 修改后: 将 asset-level skeleton + per-mesh skinning 统一适配成当前 mesh 可消费的 skeleton debug
private func makeRuntimeSkeletonDebugFactsAdaptedToMesh(
    skeleton: RuntimeSkeletonFacts,
    skin: RuntimeMeshSkinningFacts
) -> ImportedSkeletonDebugFacts? {
    let jointCount = skeleton.jointParents.count
    guard jointCount > 0,
          skeleton.jointBindGlobalsModel.count == jointCount,
          skeleton.jointBindPositionsModel.count == jointCount,
          skin.jointParents.count == jointCount,
          skin.inverseBindMatrices.count == jointCount,
          skin.jointMatricesRestPose.count == jointCount else {
        return nil
    }

    let jointBindGlobalsModel: [simd_float4x4] = skeleton.jointBindGlobalsModel.map { bindGlobal in
        skin.assetToMeshBindTransform * bindGlobal
    }
    let jointBindPositionsModel: [SIMD3<Float>] = jointBindGlobalsModel.map { m in
        SIMD3<Float>(m.columns.3.x, m.columns.3.y, m.columns.3.z)
    }
    let jointNodes: [Int] = (skeleton.jointNodes.count == jointCount)
        ? skeleton.jointNodes
        : Array(0..<jointCount)

    return GltfSkeletonDebugLoader.SkeletonDebugData(
        jointNodes: jointNodes,
        jointParents: skeleton.jointParents,
        jointBindPositionsModel: jointBindPositionsModel,
        jointBindGlobalsModel: jointBindGlobalsModel,
        inverseBindMatrices: skin.inverseBindMatrices,
        jointMatricesRestPose: skin.jointMatricesRestPose
    )
}
```

```swift
// 文件: GameEngine_Ver_1/SharedHost/Assets/AssetManager.swift
// 函数: getOrLoadRuntimeSkeletonDebugFactsAdaptedToMesh(for:)
// 修改后: imported FBX 与 glb 都可通过统一 runtime asset 入口拿到可消费 skeleton debug
func getOrLoadRuntimeSkeletonDebugFactsAdaptedToMesh(for meshResource: RenderMeshResource) -> ImportedSkeletonDebugFacts? {
    guard let asset = getOrLoadRuntimeSkeletalAsset(for: meshResource),
          let skin = asset.skinningFacts(for: meshResource) else {
        return nil
    }
    return makeRuntimeSkeletonDebugFactsAdaptedToMesh(
        skeleton: asset.skeleton,
        skin: skin
    )
}
```

## 修改 2：`Renderer` 改为只吃统一 runtime skeleton facts

### 修改前

`Renderer` 的 skeleton debug 入口仍然保留 imported / glb 双路：

```swift
// 文件: GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift
// 函数: getOrLoadSkeletonDebugData(_:)
// 修改前: Renderer 仍自己区分 imported 与 glb 两套 skeleton debug 取数方式
private func getOrLoadSkeletonDebugData(_ resource: RenderMeshResource) -> GltfSkeletonDebugLoader.SkeletonDebugData? {
    if let imported = assets.getImportedSkeletonDebugFactsAdaptedToMesh(for: resource) { return imported }
    guard case .glb(let name) = resource else { return nil }
    return assets.getOrLoadSkeletonDebugData(resourceName: name)
}
```

### 修改后

现在 `Renderer` 不再判断 imported / glb，直接走统一 runtime skeleton debug 入口：

```swift
// 文件: GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift
// 函数: getOrLoadSkeletonDebugData(_:)
// 修改后: Renderer skeleton debug 主链只依赖统一 runtime facts 入口
private func getOrLoadSkeletonDebugData(_ resource: RenderMeshResource) -> GltfSkeletonDebugLoader.SkeletonDebugData? {
    assets.getOrLoadRuntimeSkeletonDebugFactsAdaptedToMesh(for: resource)
}
```

## 修改 3：`GizmoController` 去掉 string-based glb 装载主路径

### 修改前

`MotionEditorSkeletonGizmoController` 里还保留了两条旧入口：

- `ensureSkeletonLoadedIfNeeded(assets:resourceName:)`
- `ensureSkeletonLinesLoadedIfNeeded(assets:resourceName:)`

而 `RenderMeshResource` 入口里也还保留 imported 专用判断和 `fallbackResourceName` 兼容参数。

```swift
// 文件: GameEngine_Ver_1/MotionEditorApp/Runtime/SkeletonEditing/MotionEditorSkeletonGizmoController.swift
// 函数: ensureSkeletonLoadedIfNeeded(assets:resourceName:)
// 修改前: controller 仍有 glb string-based skeleton 装载主路径
func ensureSkeletonLoadedIfNeeded(assets: AssetManager, resourceName: String) -> GltfSkeletonDebugLoader.SkeletonDebugData? {
    updateSkeletonSourceIfNeeded(.glb(resourceName))
    if cachedSkeleton == nil {
        cachedSkeleton = assets.getOrLoadSkeletonDebugData(resourceName: resourceName)
    }
    return cachedSkeleton
}
```

```swift
// 文件: GameEngine_Ver_1/MotionEditorApp/Runtime/SkeletonEditing/MotionEditorSkeletonGizmoController.swift
// 函数: ensureSkeletonLoadedIfNeeded(assets:resource:fallbackResourceName:)
// 修改前: RenderMeshResource 入口仍有 imported 专用分支和 fallback 参数
func ensureSkeletonLoadedIfNeeded(
    assets: AssetManager,
    resource: RenderMeshResource,
    fallbackResourceName: String? = nil
) -> GltfSkeletonDebugLoader.SkeletonDebugData? {
    if assets.getImportedSkeletonAssetHandle(for: resource) != nil,
       let imported = assets.getImportedSkeletonDebugFactsAdaptedToMesh(for: resource) {
        updateSkeletonSourceIfNeeded(.imported(resource))
        // ...
        return cachedSkeleton
    }
    // fallback ...
}
```

### 修改后

这次做了两件事：

1. 删除 string-based glb 主路径
2. 删除 `fallbackResourceName`

保留的唯一正式入口现在是：

- `ensureSkeletonLoadedIfNeeded(assets:resource:)`
- `ensureSkeletonLinesLoadedIfNeeded(assets:resource:)`

它们统一从 `AssetManager.getOrLoadRuntimeSkeletonDebugFactsAdaptedToMesh(for:)` 取数。

```swift
// 文件: GameEngine_Ver_1/MotionEditorApp/Runtime/SkeletonEditing/MotionEditorSkeletonGizmoController.swift
// 函数: ensureSkeletonLoadedIfNeeded(assets:resource:)
// 修改后: gizmo controller 只保留 RenderMeshResource 入口，并统一走 runtime skeleton facts
func ensureSkeletonLoadedIfNeeded(
    assets: AssetManager,
    resource: RenderMeshResource
) -> GltfSkeletonDebugLoader.SkeletonDebugData? {
    guard let skeleton = assets.getOrLoadRuntimeSkeletonDebugFactsAdaptedToMesh(for: resource) else {
        clearLoadedSkeletonCache()
        return nil
    }
    updateSkeletonSourceIfNeeded(skeletonSourceKey(for: resource))
    if cachedSkeleton == nil {
        cachedSkeleton = skeleton
    }
    if cachedSkeletonLines == nil {
        cachedSkeletonLines = skeletonLines(from: skeleton)
    }
    return cachedSkeleton
}
```

```swift
// 文件: GameEngine_Ver_1/MotionEditorApp/Runtime/SkeletonEditing/MotionEditorSkeletonGizmoController.swift
// 函数: ensureSkeletonLinesLoadedIfNeeded(assets:resource:)
// 修改后: skeleton lines 装载也完全复用统一 runtime facts 入口
func ensureSkeletonLinesLoadedIfNeeded(
    assets: AssetManager,
    resource: RenderMeshResource
) -> GltfSkeletonLoader.SkeletonLines? {
    guard let skeleton = assets.getOrLoadRuntimeSkeletonDebugFactsAdaptedToMesh(for: resource) else {
        clearLoadedSkeletonCache()
        return nil
    }
    updateSkeletonSourceIfNeeded(skeletonSourceKey(for: resource))
    if cachedSkeleton == nil {
        cachedSkeleton = skeleton
    }
    if cachedSkeletonLines == nil {
        cachedSkeletonLines = skeletonLines(from: skeleton)
    }
    return cachedSkeletonLines
}
```

## 修改 4：`MotionEditorPhase1Runtime` 的 imported skeleton helper 切到 runtime skeletal asset

### 修改前

`MotionEditorPhase1Runtime` 里仍然有一套 imported 私有 helper：

- `currentImportedSkeletonAsset(...)`
- `importedSkeletonDebug(...)`
- `importedSkeletonLines(...)`
- `importedSkeletonRestGlobals(...)`

同时 `fbxImportedAssetHandle` 仍然是 `ImportedSkeletonAssetHandle?`。

```swift
// 文件: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: currentImportedSkeletonAsset(assets:)
// 修改前: MotionEditor 仍直接读取 imported FBX 私有 asset 结构
private func currentImportedSkeletonAsset(assets: AssetManager) -> ImportedSkeletonAssetFacts? {
    guard let handle = fbxImportedAssetHandle else { return nil }
    return assets.getImportedSkeletonAsset(handle: handle)
}
```

```swift
// 文件: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: importedSkeletonLines(assets:)
// 修改前: asset-level skeleton lines 仍从 imported FBX 私有 skeletonDebug 派生
private func importedSkeletonLines(assets: AssetManager) -> GltfSkeletonLoader.SkeletonLines? {
    guard let skel = importedSkeletonDebug(assets: assets),
          !skel.jointParents.isEmpty,
          skel.jointParents.count == skel.jointBindPositionsModel.count else { return nil }
    return GltfSkeletonLoader.SkeletonLines(
        jointParents: skel.jointParents,
        jointPositionsModel: skel.jointBindPositionsModel
    )
}
```

### 修改后

这次把这组 helper 改成了 runtime skeletal asset 版本：

- `fbxImportedAssetHandle` -> `RuntimeSkeletalAssetHandle?`
- `currentRuntimeSkeletalAsset(...)`
- `runtimeSkeletonFacts(...)`
- `runtimeSkeletonLines(...)`
- `runtimeSkeletonRestGlobals(...)`

这样 `MotionEditor` 里 asset-level skeleton 辅助链不再直接耦合 imported 私有结构。

```swift
// 文件: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: currentRuntimeSkeletalAsset(assets:)
// 修改后: MotionEditor 的 asset-level skeleton helper 改从统一 runtime skeletal asset 读取
private func currentRuntimeSkeletalAsset(assets: AssetManager) -> RuntimeSkeletalAssetFacts? {
    guard let handle = fbxImportedAssetHandle else { return nil }
    return assets.getOrLoadRuntimeSkeletalAsset(handle: handle)
}

private func runtimeSkeletonFacts(assets: AssetManager) -> RuntimeSkeletonFacts? {
    currentRuntimeSkeletalAsset(assets: assets)?.skeleton
}
```

```swift
// 文件: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: runtimeSkeletonLines(assets:) / runtimeSkeletonRestGlobals(assets:)
// 修改后: asset-level skeleton lines / rest globals 改由统一 runtime skeletal asset 提供
private func runtimeSkeletonLines(assets: AssetManager) -> GltfSkeletonLoader.SkeletonLines? {
    guard let skel = runtimeSkeletonFacts(assets: assets),
          !skel.jointParents.isEmpty,
          skel.jointParents.count == skel.jointBindPositionsModel.count else { return nil }
    return GltfSkeletonLoader.SkeletonLines(
        jointParents: skel.jointParents,
        jointPositionsModel: skel.jointBindPositionsModel
    )
}

private func runtimeSkeletonRestGlobals(assets: AssetManager) -> [simd_float4x4] {
    runtimeSkeletonFacts(assets: assets)?.jointBindGlobalsModel ?? []
}
```

并且 `fbx-nier.glb` 的 gizmo 主路径也去掉了旧 fallback 形状：

```swift
// 文件: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: tick(ctx:)
// 修改后: glb gizmo 装载直接走 RenderMeshResource 统一入口，不再传 fallbackResourceName
_ = gizmoController.ensureSkeletonLoadedIfNeeded(
    assets: ctx.assets,
    resource: .glb(name: "fbx-nier")
)
_ = gizmoController.ensureSkeletonLinesLoadedIfNeeded(
    assets: ctx.assets,
    resource: .glb(name: "fbx-nier")
)
```

## 结果

这次 `Phase 3` 完成后，`MotionEditor` 侧的 skeleton 消费主链已经切到统一 runtime facts：

- `AssetManager` 负责从统一 runtime asset + per-mesh skinning 生成当前 mesh 可消费的 skeleton debug
- `Renderer` 不再区分 imported / glb 两套 skeleton debug 入口
- `GizmoController` 不再保留 string-based glb skeleton 装载主路径
- `MotionEditorPhase1Runtime` 的 asset-level skeleton 辅助逻辑不再直接依赖 imported 私有 asset

保留下来的 imported 专用链现在只剩诊断用途：

- `importedDiagnosticSkinning(...)`
- `getImportedMeshSkinningFacts(...)`
- `getImportedSkeletonDebugFactsAdaptedToMesh(...)`

这些不再承担正式消费主链职责。

## 验证

本轮已完成：

- 读取实际 `git diff` 对齐修改内容
- 对以下文件执行 `ReadLints`
  - `GameEngine_Ver_1/SharedHost/Assets/AssetManager.swift`
  - `GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift`
  - `GameEngine_Ver_1/MotionEditorApp/Runtime/SkeletonEditing/MotionEditorSkeletonGizmoController.swift`
  - `GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift`
- 搜索确认：
  - 已无 `resourceName: String` 的 skeleton 装载主路径
  - 已无 `fallbackResourceName`
  - `Renderer` / `GizmoController` 主链已不再调用 imported/glb 双路 skeleton 入口

结果：

- 无新增 lint 错误

本轮未完成：

- 实际运行时行为验收
- `MotionEditor` 编辑器状态模型进一步收敛

原因：

- 这些属于后续 `Phase 4` 范围，不属于本次 `Phase 3`
