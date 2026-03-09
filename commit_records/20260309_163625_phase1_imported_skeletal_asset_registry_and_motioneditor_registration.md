# 20260309_163625_phase1_imported_skeletal_asset_registry_and_motioneditor_registration

## 概要

本次记录覆盖 `Phase 1` 的两部分修改：

- 在 `AssetManager` 中增加 imported skeletal asset 的最小注册/查询能力
- 在 `MotionEditorPhase1Runtime` 的 FBX 导入流程结束后，把当前导入结果注册到统一 facts

本次修改的目标是：

- 让 imported FBX 的 `mesh + skeleton + skinning` 不再只存在于 runtime 私有 `ByTempName` 缓存中
- 为后续 `Renderer` / `Gizmo` 接统一 facts 做准备

本次**没有**进入以下范围：

- `Renderer` 的骨架入口改造
- `GizmoController` 的统一 facts 消费
- 动画、node graph、ragdoll、collision proxy

## 修改文件

- `GameEngine_Ver_1/SharedHost/Assets/AssetManager.swift`
- `GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift`

## 变更一：在 `AssetManager` 中增加 imported skeletal asset 注册层

### 修改前

修改前，`AssetManager` 只管理两类与 FBX 预览相关的数据：

- `fbxTempMeshes`
- `fbxTempSkinnedMeshes`

它们只负责 GPU mesh 缓存来源，不承载“资产级 skeleton facts / mesh entry 列表 / per-mesh skinning facts”的集中注册。

```swift
// File: GameEngine_Ver_1/SharedHost/Assets/AssetManager.swift
// Function area: stored properties + temp mesh registration
// 功能说明：修改前只集中管理 fbxTemp 网格数据，没有 imported skeletal asset 注册层
private var fbxTempMeshes: [String: FBXMeshExtractor.MeshData] = [:]
private var fbxTempSkinnedMeshes: [String: FBXSkinningExtractor.SkinnedMeshData] = [:]

func setFbxTempMesh(name: String, mesh: FBXMeshExtractor.MeshData) {
    fbxTempMeshes[name] = mesh
    let key = MeshGPUKey(resource: .fbxTemp(name: name), variant: .rigid)
    meshGpuCache[key] = nil
    meshGpuFailed.remove(key)
}

func setFbxTempSkinnedMesh(name: String, mesh: FBXSkinningExtractor.SkinnedMeshData) {
    fbxTempSkinnedMeshes[name] = mesh
    let key = MeshGPUKey(resource: .fbxTemp(name: name), variant: .skinned)
    meshGpuCache[key] = nil
    meshGpuFailed.remove(key)
}
```

### 修改后

新增了 imported skeletal asset 的最小注册层，核心包含两张表：

- `importedSkeletonAssets`
- `importedSkeletonAssetHandleByMeshResource`

并新增了注册/移除/查询接口。

```swift
// File: GameEngine_Ver_1/SharedHost/Assets/AssetManager.swift
// Function area: stored properties + imported asset registry APIs
// 功能说明：新增 imported skeletal asset 注册层，把 skeleton / mesh entries / per-mesh skinning 集中挂到 AssetManager
private var importedSkeletonAssets: [ImportedSkeletonAssetHandle: ImportedSkeletonAssetFacts] = [:]
private var importedSkeletonAssetHandleByMeshResource: [RenderMeshResource: ImportedSkeletonAssetHandle] = [:]

func setImportedSkeletonAsset(_ asset: ImportedSkeletonAssetFacts) {
    if let previous = importedSkeletonAssets[asset.handle] {
        for entry in previous.meshEntries {
            if importedSkeletonAssetHandleByMeshResource[entry.meshResource] == asset.handle {
                importedSkeletonAssetHandleByMeshResource.removeValue(forKey: entry.meshResource)
            }
        }
        for resource in previous.skinningByMeshResource.keys {
            if importedSkeletonAssetHandleByMeshResource[resource] == asset.handle {
                importedSkeletonAssetHandleByMeshResource.removeValue(forKey: resource)
            }
        }
    }

    importedSkeletonAssets[asset.handle] = asset
    for entry in asset.meshEntries {
        importedSkeletonAssetHandleByMeshResource[entry.meshResource] = asset.handle
    }
    for resource in asset.skinningByMeshResource.keys {
        importedSkeletonAssetHandleByMeshResource[resource] = asset.handle
    }
}

func removeImportedSkeletonAsset(handle: ImportedSkeletonAssetHandle) {
    guard let previous = importedSkeletonAssets.removeValue(forKey: handle) else { return }
    for entry in previous.meshEntries {
        if importedSkeletonAssetHandleByMeshResource[entry.meshResource] == handle {
            importedSkeletonAssetHandleByMeshResource.removeValue(forKey: entry.meshResource)
        }
    }
    for resource in previous.skinningByMeshResource.keys {
        if importedSkeletonAssetHandleByMeshResource[resource] == handle {
            importedSkeletonAssetHandleByMeshResource.removeValue(forKey: resource)
        }
    }
}

func getImportedSkeletonAsset(handle: ImportedSkeletonAssetHandle) -> ImportedSkeletonAssetFacts? {
    importedSkeletonAssets[handle]
}
```

### 本次新增的查询接口

本次还补了这些最小查询能力：

```swift
// File: GameEngine_Ver_1/SharedHost/Assets/AssetManager.swift
// Function names: getImportedSkeletonAssetHandle / getImportedSkeletonDebugFacts / getImportedMeshEntries / getImportedMeshSkinningFacts
// 功能说明：支持通过 meshResource 或 handle 读取 imported skeletal asset 事实
func getImportedSkeletonAssetHandle(for meshResource: RenderMeshResource) -> ImportedSkeletonAssetHandle?
func getImportedSkeletonDebugFacts(handle: ImportedSkeletonAssetHandle) -> ImportedSkeletonDebugFacts?
func getImportedSkeletonDebugFacts(for meshResource: RenderMeshResource) -> ImportedSkeletonDebugFacts?
func getImportedMeshEntries(handle: ImportedSkeletonAssetHandle) -> [ImportedSkeletonAssetMeshEntry]
func getImportedMeshSkinningFacts(
    handle: ImportedSkeletonAssetHandle,
    meshResource: RenderMeshResource
) -> ImportedMeshSkinningFacts?
func getImportedMeshSkinningFacts(for meshResource: RenderMeshResource) -> ImportedMeshSkinningFacts?
```

### 设计说明

本次设计刻意保持最小化：

- 继续沿用 `.fbxTemp(name:)` 作为 GPU mesh 身份
- 只新增 imported skeletal asset 的 facts 注册层
- 不去改现有 GLB 缓存体系
- 不去动 `Renderer` 对 `.glb` 的既有逻辑

也就是说，这一层是 `Phase 1` 的“数据归一化入口”，还不是最终消费层。

## 变更二：在 `MotionEditorPhase1Runtime` 中保存 imported asset handle

### 修改前

修改前，runtime 没有保存 imported skeletal asset 的统一身份，FBX 导入流程只会维护一批 runtime 私有缓存：

- `fbxPreviewSkinByTempName`
- `fbxPreviewSkeletonDebugByTempName`
- `fbxPreviewSkeletonLinesByTempName`

```swift
// File: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Function area: stored properties
// 功能说明：修改前 runtime 没有 imported skeletal asset handle，只保留按 tempName 的私有缓存
private var fbxPreviewSkinByTempName: [String: FBXSkinningExtractor.SkinningData] = [:]
private var fbxPreviewSkeletonDebugByTempName: [String: GltfSkeletonDebugLoader.SkeletonDebugData] = [:]
private var fbxPreviewSkeletonLinesByTempName: [String: GltfSkeletonLoader.SkeletonLines] = [:]
private var fbxActiveGizmoTempName: String? = nil
```

### 修改后

新增了 `fbxImportedAssetHandle`，用于记录当前导入 FBX 在统一 facts 注册层中的身份。

```swift
// File: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Function area: stored properties
// 功能说明：保存当前导入 FBX 对应的 imported skeletal asset handle，供导入重置与后续接统一 facts 使用
private var fbxPreviewSkinByTempName: [String: FBXSkinningExtractor.SkinningData] = [:]
private var fbxPreviewSkeletonDebugByTempName: [String: GltfSkeletonDebugLoader.SkeletonDebugData] = [:]
private var fbxPreviewSkeletonLinesByTempName: [String: GltfSkeletonLoader.SkeletonLines] = [:]
private var fbxActiveGizmoTempName: String? = nil
private var fbxImportedAssetHandle: ImportedSkeletonAssetHandle? = nil
```

## 变更三：FBX 导入开始前，先移除旧 imported asset 注册

### 修改前

修改前，导入新 FBX 时只会清空 runtime 私有缓存，并不会主动从 `AssetManager` 移除上一次导入注册过的 imported skeletal asset。

```swift
// File: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Function: runFbxImportA2_2A
// 功能说明：修改前只重置 runtime 本地状态，不清理 AssetManager 中的 imported asset 注册
tools.setFbxPreviewMeshList([])
tools.setFbxPreviewSelectedMeshIndex(nil)
fbxPreviewSelectedMeshIndex = nil
fbxPreviewSkinByTempName.removeAll(keepingCapacity: true)
fbxPreviewSkeletonDebugByTempName.removeAll(keepingCapacity: true)
fbxPreviewSkeletonLinesByTempName.removeAll(keepingCapacity: true)
```

### 修改后

导入前会先检查 `fbxImportedAssetHandle`，若存在，则先从 `AssetManager` 中移除旧注册，再清空本地 handle。

```swift
// File: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Function: runFbxImportA2_2A
// 功能说明：导入新 FBX 前先移除上一次注册的 imported skeletal asset，避免残留脏事实
tools.setFbxPreviewMeshList([])
tools.setFbxPreviewSelectedMeshIndex(nil)
fbxPreviewSelectedMeshIndex = nil
if let handle = fbxImportedAssetHandle {
    assets.removeImportedSkeletonAsset(handle: handle)
    fbxImportedAssetHandle = nil
}
fbxPreviewSkinByTempName.removeAll(keepingCapacity: true)
fbxPreviewSkeletonDebugByTempName.removeAll(keepingCapacity: true)
fbxPreviewSkeletonLinesByTempName.removeAll(keepingCapacity: true)
```

## 变更四：FBX 导入完成后，将导入结果注册到统一 facts

### 修改前

修改前，FBX 导入完成后虽然已经拿到了：

- `fbxGlobalSkeletonDebugData`
- `fbxPreviewMeshes`
- `fbxPreviewSkinByTempName`

但这些结果只存在于 runtime 私有状态中，没有进入统一注册层。

### 修改后

在 mesh 列表和 skinning 提取完成后，runtime 会组装：

- `ImportedSkeletonAssetHandle`
- `ImportedSkeletonAssetMeshEntry[]`
- `[RenderMeshResource: ImportedMeshSkinningFacts]`

然后调用 `assets.setImportedSkeletonAsset(...)` 完成统一注册，并把 handle 保存到 `fbxImportedAssetHandle`。

```swift
// File: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Function: runFbxImportA2_2A
// 功能说明：将本次 FBX 导入得到的 skeleton / mesh entries / per-mesh skinning 注册到 AssetManager
if let skeletonDebug = fbxGlobalSkeletonDebugData, !fbxPreviewMeshes.isEmpty {
    let handle = ImportedSkeletonAssetHandle(rawValue: "fbxImport:\(debugName)")
    let meshEntries: [ImportedSkeletonAssetMeshEntry] = fbxPreviewMeshes.map { e in
        ImportedSkeletonAssetMeshEntry(
            meshName: e.name,
            meshResource: .fbxTemp(name: e.name),
            geometryId: e.geometryId,
            modelId: e.modelId,
            modelName: e.modelName,
            modelGlobal: e.modelGlobal
        )
    }
    var skinningByMeshResource: [RenderMeshResource: ImportedMeshSkinningFacts] = [:]
    skinningByMeshResource.reserveCapacity(fbxPreviewSkinByTempName.count)
    for e in fbxPreviewMeshes {
        let resource: RenderMeshResource = .fbxTemp(name: e.name)
        guard let skin = fbxPreviewSkinByTempName[e.name] else { continue }
        skinningByMeshResource[resource] = ImportedMeshSkinningFacts(
            meshResource: resource,
            geometryId: e.geometryId,
            skinning: skin
        )
    }
    assets.setImportedSkeletonAsset(
        ImportedSkeletonAssetFacts(
            handle: handle,
            skeletonDebug: skeletonDebug,
            meshEntries: meshEntries,
            skinningByMeshResource: skinningByMeshResource
        )
    )
    fbxImportedAssetHandle = handle
    tools.appendFbxImportLogLine(
        "[FBXAsset] registered handle=\(handle.rawValue) meshes=\(meshEntries.count) skinnedMeshes=\(skinningByMeshResource.count)"
    )
} else {
    tools.appendFbxImportLogLine("[FBXAsset] registerSkipped reason=missingSkeletonOrMeshes")
}
```

### 行为变化说明

注册之后，当前 imported FBX 的这几类事实已经具备统一入口：

- 资产级 skeleton debug facts
- imported mesh entry 列表
- 每个 mesh 的 skinning facts

但当前行为仍是“兼容模式”：

- runtime 里的 `ByTempName` 缓存仍然保留
- 现有渲染和 gizmo 逻辑还没有改成走 imported facts

所以这一步的性质是：

- 统一事实源已经建立
- 但消费侧仍未全面切换

## 本次结果

- `AssetManager` 已具备 imported skeletal asset 的最小注册/查询能力
- `MotionEditor` 的 FBX 导入结果已在导入后同步注册为统一 facts
- 导入新 FBX 前会清理上一份 imported asset 注册，避免旧数据残留
- 现有 runtime 私有缓存仍保留，保证 `Phase 1` 不引入过大行为回归

## 下一步边界

这次修改完成后，后续进入 `Phase 2` 时，可以开始把以下能力从 `.glb` 特判改为 imported facts 驱动：

- rest pose skinning
- skeleton debug draw
- picking / gizmo
