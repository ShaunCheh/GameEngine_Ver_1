# 20260310_111815_phase2_glb_runtime_skeletal_asset_registry

## 背景

这次修改对应 `FBX/glb` 在 `MotionEditor` 内运行时归一方案的 `Phase 2`。

本轮目标是把 `glb` 从“分散 loader + 分散 cache”提升为和 imported `FBX` 一样，能够在 `AssetManager` 中被表示成统一的 `RuntimeSkeletalAssetFacts`。

本轮只修改了：

- `GameEngine_Ver_1/SharedHost/Assets/AssetManager.swift`

## 时间戳来源

```bash
# command: date +"%Y%m%d_%H%M%S"
date +"%Y%m%d_%H%M%S"
```

执行结果：`20260310_111815`

## 修改 1：在 `AssetManager` 中新增统一 runtime skeletal asset registry

### 修改前

`AssetManager` 里只有 imported `FBX` 的 skeletal asset registry：

- `importedSkeletonAssets`
- `importedSkeletonAssetHandleByMeshResource`

也就是说，虽然 imported `FBX` 已经能作为“一个 asset”集中查询，但 `glb` 仍然只是通过独立 loader 零散拿：

- `getOrLoadSkeletonDebugData(resourceName:)`
- `getOrLoadSkinningData(resourceName:)`

```swift
// GameEngine_Ver_1/SharedHost/Assets/AssetManager.swift
// scope: stored properties
// 修改前: 只有 imported FBX 的 skeletal asset registry，还没有统一 runtime asset registry
private var importedSkeletonAssets: [ImportedSkeletonAssetHandle: ImportedSkeletonAssetFacts] = [:]
private var importedSkeletonAssetHandleByMeshResource: [RenderMeshResource: ImportedSkeletonAssetHandle] = [:]
```

### 修改后

新增了一组统一 runtime registry：

- `runtimeSkeletalAssets`
- `runtimeSkeletalAssetHandleByMeshResource`

它们的职责是：

- imported `FBX` 注册时同步镜像进 runtime registry
- `glb` 在首次请求时惰性构建成 `RuntimeSkeletalAssetFacts`

```swift
// GameEngine_Ver_1/SharedHost/Assets/AssetManager.swift
// scope: stored properties
// 修改后: 引入 MotionEditor 侧统一 runtime skeletal asset registry
private var importedSkeletonAssets: [ImportedSkeletonAssetHandle: ImportedSkeletonAssetFacts] = [:]
private var importedSkeletonAssetHandleByMeshResource: [RenderMeshResource: ImportedSkeletonAssetHandle] = [:]

// Phase 2 (runtime skeletal assets):
// - Unifies imported FBX and GLB under one MotionEditor-facing skeletal asset model.
// - Imported assets are mirrored into this cache on registration.
// - GLB assets are built lazily from existing glTF loaders and cached by a synthetic handle.
private var runtimeSkeletalAssets: [RuntimeSkeletalAssetHandle: RuntimeSkeletalAssetFacts] = [:]
private var runtimeSkeletalAssetHandleByMeshResource: [RenderMeshResource: RuntimeSkeletalAssetHandle] = [:]
```

## 修改 2：让 imported `FBX` 在注册/删除时同步维护 runtime registry

### 修改前

`setImportedSkeletonAsset(...)` 和 `removeImportedSkeletonAsset(...)` 只维护 imported registry，不会同步到统一 runtime registry。

```swift
// GameEngine_Ver_1/SharedHost/Assets/AssetManager.swift
// 函数: setImportedSkeletonAsset(_:)
// 修改前: imported asset 只写入 imported registry
importedSkeletonAssets[asset.handle] = asset
for entry in asset.meshEntries {
    importedSkeletonAssetHandleByMeshResource[entry.meshResource] = asset.handle
}
for resource in asset.skinningByMeshResource.keys {
    importedSkeletonAssetHandleByMeshResource[resource] = asset.handle
}
```

### 修改后

这次改成 imported 路径在注册/删除时同时维护两套映射：

- 原有 imported registry
- 新增 runtime skeletal asset registry

这样 imported `FBX` 和后面要惰性构建的 `glb`，都能在同一层被查询。

```swift
// GameEngine_Ver_1/SharedHost/Assets/AssetManager.swift
// 函数: setImportedSkeletonAsset(_:)
// 修改后: imported asset 注册时同步镜像为 RuntimeSkeletalAssetFacts
if let previousRuntime = runtimeSkeletalAssets[asset.handle] {
    for entry in previousRuntime.meshEntries {
        if runtimeSkeletalAssetHandleByMeshResource[entry.meshResource] == asset.handle {
            runtimeSkeletalAssetHandleByMeshResource.removeValue(forKey: entry.meshResource)
        }
    }
    for resource in previousRuntime.skinningByMeshResource.keys {
        if runtimeSkeletalAssetHandleByMeshResource[resource] == asset.handle {
            runtimeSkeletalAssetHandleByMeshResource.removeValue(forKey: resource)
        }
    }
}

importedSkeletonAssets[asset.handle] = asset
runtimeSkeletalAssets[asset.handle] = RuntimeSkeletalAssetFacts(imported: asset)
for entry in asset.meshEntries {
    importedSkeletonAssetHandleByMeshResource[entry.meshResource] = asset.handle
    runtimeSkeletalAssetHandleByMeshResource[entry.meshResource] = asset.handle
}
for resource in asset.skinningByMeshResource.keys {
    importedSkeletonAssetHandleByMeshResource[resource] = asset.handle
    runtimeSkeletalAssetHandleByMeshResource[resource] = asset.handle
}
```

```swift
// GameEngine_Ver_1/SharedHost/Assets/AssetManager.swift
// 函数: removeImportedSkeletonAsset(handle:)
// 修改后: imported asset 删除时同步清理 runtime registry
if let previousRuntime = runtimeSkeletalAssets.removeValue(forKey: handle) {
    for entry in previousRuntime.meshEntries {
        if runtimeSkeletalAssetHandleByMeshResource[entry.meshResource] == handle {
            runtimeSkeletalAssetHandleByMeshResource.removeValue(forKey: entry.meshResource)
        }
    }
    for resource in previousRuntime.skinningByMeshResource.keys {
        if runtimeSkeletalAssetHandleByMeshResource[resource] == handle {
            runtimeSkeletalAssetHandleByMeshResource.removeValue(forKey: resource)
        }
    }
}
```

## 修改 3：新增 `glb -> RuntimeSkeletalAssetFacts` 惰性构建入口

### 修改前

`glb` 还没有 asset-level runtime 表示，只能零散查询：

- `getOrLoadSkeletonDebugData(resourceName:)`
- `getOrLoadSkinningData(resourceName:)`

`AssetManager` 也没有 `glb` 的 runtime handle 规则。

### 修改后

新增了一套 `glb` 运行时 skeletal asset 构建入口：

- `runtimeSkeletalAssetHandleForGlb(name:)`
- `buildRuntimeSkeletalAssetFactsForGlb(name:)`
- `getRuntimeSkeletalAssetHandle(for:)`
- `getOrLoadRuntimeSkeletalAsset(handle:)`
- `getOrLoadRuntimeSkeletalAsset(for:)`

当前约束是：

- 一个 `glb` 在 `MotionEditor` 里先按“一个 merged mesh resource”建模
- handle 采用合成规则：`glb:<name>`
- `modelGlobal` 先固定为单位矩阵

```swift
// GameEngine_Ver_1/SharedHost/Assets/AssetManager.swift
// 函数: buildRuntimeSkeletalAssetFactsForGlb(name:)
// 修改后: glb 首次被请求时，可被构造成统一 RuntimeSkeletalAssetFacts
private func buildRuntimeSkeletalAssetFactsForGlb(name: String) -> RuntimeSkeletalAssetFacts? {
    guard let skeletonDebug = getOrLoadSkeletonDebugData(resourceName: name),
          let skinning = getOrLoadSkinningData(resourceName: name) else {
        return nil
    }
    let jointCount = skeletonDebug.jointParents.count
    guard jointCount > 0,
          skeletonDebug.jointBindGlobalsModel.count == jointCount,
          skinning.inverseBindMatrices.count == jointCount,
          skinning.jointMatricesRestPose.count == jointCount else {
        return nil
    }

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
```

```swift
// GameEngine_Ver_1/SharedHost/Assets/AssetManager.swift
// 函数: getOrLoadRuntimeSkeletalAsset(for:)
// 修改后: glb / imported FBX 都能通过同一入口拿到 RuntimeSkeletalAssetFacts
func getOrLoadRuntimeSkeletalAsset(for meshResource: RenderMeshResource) -> RuntimeSkeletalAssetFacts? {
    guard let handle = getRuntimeSkeletalAssetHandle(for: meshResource) else { return nil }
    return getOrLoadRuntimeSkeletalAsset(handle: handle)
}
```

## 修改 4：把统一 runtime skinning facts 入口收口到 runtime asset

### 修改前

`getOrLoadRuntimeMeshSkinningFacts(for:)` 仍然是独立逻辑：

- imported 直接读 imported skinning
- `glb` 再现拼一遍 `RuntimeMeshSkinningFacts`

也就是说，虽然 `Phase 1` 已经建立了统一 skinning facts 合同，但它还没有挂靠到统一 runtime skeletal asset 上。

```swift
// GameEngine_Ver_1/SharedHost/Assets/AssetManager.swift
// 函数: getOrLoadRuntimeMeshSkinningFacts(for:)
// 修改前: runtime skinning facts 仍独立于 runtime skeletal asset registry
func getOrLoadRuntimeMeshSkinningFacts(for meshResource: RenderMeshResource) -> RuntimeMeshSkinningFacts? {
    if let imported = getImportedMeshSkinningFacts(for: meshResource) {
        return RuntimeMeshSkinningFacts(importedSkinning: imported.skinning)
    }
    // glb fallback ...
}
```

### 修改后

现在改成直接从统一 runtime skeletal asset 里取：

```swift
// GameEngine_Ver_1/SharedHost/Assets/AssetManager.swift
// 函数: getOrLoadRuntimeMeshSkinningFacts(for:)
// 修改后: runtime skinning facts 收口到 RuntimeSkeletalAssetFacts
func getOrLoadRuntimeMeshSkinningFacts(for meshResource: RenderMeshResource) -> RuntimeMeshSkinningFacts? {
    getOrLoadRuntimeSkeletalAsset(for: meshResource)?.skinningFacts(for: meshResource)
}
```

这意味着：

- `Phase 2` 建好的 runtime asset registry，已经不是“只存不用”的结构
- `Phase 1` 的统一 skinning facts，已经开始真正挂在统一 runtime skeletal asset 上

## 修改 5：`resetAllCaches()` 同步清理 runtime registry

### 修改前

`resetAllCaches()` 只清 imported registry 和各类 `glb` derived cache，不会清统一 runtime skeletal asset registry。

### 修改后

把新的 runtime registry 也纳入统一清理：

```swift
// GameEngine_Ver_1/SharedHost/Assets/AssetManager.swift
// 函数: resetAllCaches()
// 修改后: reset 时同步清理 runtime skeletal asset registry
func resetAllCaches() {
    meshGpuCache.removeAll(keepingCapacity: true)
    meshGpuFailed.removeAll(keepingCapacity: true)
    importedSkeletonAssets.removeAll(keepingCapacity: true)
    importedSkeletonAssetHandleByMeshResource.removeAll(keepingCapacity: true)
    runtimeSkeletalAssets.removeAll(keepingCapacity: true)
    runtimeSkeletalAssetHandleByMeshResource.removeAll(keepingCapacity: true)
    // ...
}
```

## 结果

这次 `Phase 2` 完成后，`AssetManager` 层已经具备真正意义上的统一 skeletal asset registry：

- imported `FBX` 会被同步镜像成 `RuntimeSkeletalAssetFacts`
- `glb` 也能被惰性构造成同一类型的 `RuntimeSkeletalAssetFacts`
- 统一 runtime skinning facts 入口已经依附到 runtime skeletal asset 上

也就是说，当前 `AssetManager` 已经能回答：

- 这个 `meshResource` 属于哪个 runtime skeletal asset
- 这个 runtime skeletal asset 的 handle 是什么
- 这个 asset 有哪些 mesh entries
- 这个 asset 对当前 mesh 的 skinning facts 是什么

## 验证

本轮已完成：

- 读取实际 `git diff` 对齐修改内容
- 对 `GameEngine_Ver_1/SharedHost/Assets/AssetManager.swift` 单文件执行 `ReadLints`

结果：

- 无新增 lint 错误

本轮未做：

- `Renderer / MotionEditor / Gizmo` 改消费统一 runtime skeletal asset
- 运行时行为验收

原因：

- 这些属于后续 `Phase 3` 范围，不属于本次 `Phase 2`
