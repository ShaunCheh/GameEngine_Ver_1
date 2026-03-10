# 20260310_105938_phase1_unify_runtime_mesh_skinning_facts

## 背景

这次修改对应 `FBX/glb` 在 `MotionEditor` 内运行时归一方案的 `Phase 1`。

本轮目标是先统一 `per-mesh skinning facts` 的运行时合同，让 `MotionEditor` 和 `Renderer` 的主链优先消费同一份 `RuntimeMeshSkinningFacts`，而不再直接耦合 `FBXSkinningExtractor.SkinningData`。

本轮涉及文件：

- `GameEngine_Ver_1/SharedHost/Assets/ImportedSkeletonAssetFacts.swift`
- `GameEngine_Ver_1/SharedHost/Assets/AssetManager.swift`
- `GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift`
- `GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift`

## 时间戳来源

```bash
# command: date +"%Y%m%d_%H%M%S"
date +"%Y%m%d_%H%M%S"
```

执行结果：`20260310_105938`

## 修改 1：给 `RuntimeMeshSkinningFacts` 补齐 `GLB` 桥接初始化

### 修改前

`RuntimeMeshSkinningFacts` 只有从 imported `FBX` 路径桥接的初始化器。

这意味着虽然 `Phase 0` 已经冻结了统一合同，但 `glb` 还没有正式落到这份合同里。

```swift
// GameEngine_Ver_1/SharedHost/Assets/ImportedSkeletonAssetFacts.swift
// 函数: RuntimeMeshSkinningFacts.init(importedSkinning:)
// 修改前: 统一 runtime skinning facts 只能从 imported FBX 结构生成
extension RuntimeMeshSkinningFacts {
    init(importedSkinning: ImportedMeshSkinningCore) {
        self.jointParents = importedSkinning.jointParents
        self.assetToMeshBindTransform = importedSkinning.meshInvBindGlobal
        self.jointBindGlobalsModel = importedSkinning.jointBindGlobalsModel
        self.inverseBindMatrices = importedSkinning.inverseBindMatrices
        self.jointMatricesRestPose = importedSkinning.jointMatricesRestPose
    }
}
```

### 修改后

新增了 `GLB` 桥接初始化器，明确约束：

- `glb` 当前路径下 `assetToMeshBindTransform = identity`
- `jointParents / jointBindGlobalsModel` 从 `GltfSkeletonDebugLoader.SkeletonDebugData` 来
- `inverseBindMatrices / jointMatricesRestPose` 从 `GltfSkinningLoader.SkinningData` 来

```swift
// GameEngine_Ver_1/SharedHost/Assets/ImportedSkeletonAssetFacts.swift
// 函数: RuntimeMeshSkinningFacts.init(gltfSkinning:skeletonDebug:)
// 修改后: glb 也能正式桥接到统一 RuntimeMeshSkinningFacts
extension RuntimeMeshSkinningFacts {
    init(
        gltfSkinning: GltfSkinningLoader.SkinningData,
        skeletonDebug: GltfSkeletonDebugLoader.SkeletonDebugData
    ) {
        self.jointParents = skeletonDebug.jointParents
        self.assetToMeshBindTransform = matrix_identity_float4x4
        self.jointBindGlobalsModel = skeletonDebug.jointBindGlobalsModel
        self.inverseBindMatrices = gltfSkinning.inverseBindMatrices
        self.jointMatricesRestPose = gltfSkinning.jointMatricesRestPose
    }
}
```

## 修改 2：在 `AssetManager` 新增统一 skinning facts 入口

### 修改前

`AssetManager` 里 imported `FBX` 和 `glb` 的 skinning 获取方式仍然分裂：

- imported `FBX`：`getImportedMeshSkinningFacts(for:)`
- `glb`：`getOrLoadSkinningData(resourceName:)`

而且 imported skeleton 的 mesh-space 适配逻辑还直接写死了 `skin.meshInvBindGlobal`。

```swift
// GameEngine_Ver_1/SharedHost/Assets/AssetManager.swift
// 函数: getImportedSkeletonDebugFactsAdaptedToMesh(for:)
// 修改前: imported 适配逻辑直接绑定 FBX 原始 skinning 字段 meshInvBindGlobal
let skeleton = asset.skeletonDebug
let skin = skinFacts.skinning
// ...
let jointBindGlobalsModel: [simd_float4x4] = skeleton.jointBindGlobalsModel.map { bindGlobal in
    skin.meshInvBindGlobal * bindGlobal
}
```

### 修改后

这次做了两层收口：

1. `getImportedSkeletonDebugFactsAdaptedToMesh(for:)` 先把 imported skinning 转成 `RuntimeMeshSkinningFacts`，再通过统一字段 `assetToMeshBindTransform` 做空间适配。
2. 新增 `getOrLoadRuntimeMeshSkinningFacts(for:)`，对外提供统一入口：
   - imported `FBX` -> `RuntimeMeshSkinningFacts(importedSkinning:)`
   - `glb` -> `RuntimeMeshSkinningFacts(gltfSkinning:skeletonDebug:)`

```swift
// GameEngine_Ver_1/SharedHost/Assets/AssetManager.swift
// 函数: getImportedSkeletonDebugFactsAdaptedToMesh(for:)
// 修改后: imported mesh-space 适配先落到统一 RuntimeMeshSkinningFacts，再使用统一桥接矩阵
let skeleton = asset.skeletonDebug
let skin = RuntimeMeshSkinningFacts(importedSkinning: skinFacts.skinning)
// ...
let jointBindGlobalsModel: [simd_float4x4] = skeleton.jointBindGlobalsModel.map { bindGlobal in
    skin.assetToMeshBindTransform * bindGlobal
}
```

```swift
// GameEngine_Ver_1/SharedHost/Assets/AssetManager.swift
// 函数: getOrLoadRuntimeMeshSkinningFacts(for:)
// 修改后: 统一 RuntimeMeshSkinningFacts 入口，同时覆盖 imported FBX 与 glb
func getOrLoadRuntimeMeshSkinningFacts(for meshResource: RenderMeshResource) -> RuntimeMeshSkinningFacts? {
    if let imported = getImportedMeshSkinningFacts(for: meshResource) {
        return RuntimeMeshSkinningFacts(importedSkinning: imported.skinning)
    }

    guard case .glb(let name) = meshResource,
          let skeletonDebug = getOrLoadSkeletonDebugData(resourceName: name),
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

    return RuntimeMeshSkinningFacts(
        gltfSkinning: skinning,
        skeletonDebug: skeletonDebug
    )
}
```

## 修改 3：把 `MotionEditorPhase1Runtime` 的运行主链切到统一 skinning facts

### 修改前

`MotionEditorPhase1Runtime` 里运行时主链直接依赖 `FBXSkinningExtractor.SkinningData`：

- 选中 mesh 的 skinning 获取
- palette 重建
- 从 mesh palette 反推全局 animated globals
- skinned preview 是否激活
- 当前 mesh 是否有 skinning

```swift
// GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: importedSkinning(for:assets:)
// 修改前: MotionEditor 主链直接读取 FBX 原始 skinning 结构
private func importedSkinning(
    for resource: RenderMeshResource,
    assets: AssetManager
) -> FBXSkinningExtractor.SkinningData? {
    currentImportedSkeletonAsset(assets: assets)?.skinningFacts(for: resource)?.skinning
        ?? assets.getImportedMeshSkinningFacts(for: resource)?.skinning
}
```

```swift
// GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: importedAnimatedGlobalsFromMeshPalette(...)
// 修改前: 全局 animated globals 的回推仍写死 meshInvBindGlobal
private func importedAnimatedGlobalsFromMeshPalette(
    paletteMesh: [simd_float4x4],
    sourceSkin: FBXSkinningExtractor.SkinningData
) -> [simd_float4x4]? {
    // ...
    let meshBindGlobal = simd_inverse(sourceSkin.meshInvBindGlobal)
    // ...
}
```

### 修改后

主链现在改成：

- `runtimeMeshSkinning(...)`：运行时统一入口
- `importedDiagnosticSkinning(...)`：仅保留给 `FBX` 诊断日志使用

而且 palette / animated globals 回推也已经改用统一字段 `assetToMeshBindTransform`。

```swift
// GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: runtimeMeshSkinning(for:assets:) / importedDiagnosticSkinning(for:assets:)
// 修改后: 运行主链与诊断链分离，主链统一走 RuntimeMeshSkinningFacts
private func runtimeMeshSkinning(
    for resource: RenderMeshResource,
    assets: AssetManager
) -> RuntimeMeshSkinningFacts? {
    assets.getOrLoadRuntimeMeshSkinningFacts(for: resource)
}

private func importedDiagnosticSkinning(
    for resource: RenderMeshResource,
    assets: AssetManager
) -> FBXSkinningExtractor.SkinningData? {
    currentImportedSkeletonAsset(assets: assets)?.skinningFacts(for: resource)?.skinning
        ?? assets.getImportedMeshSkinningFacts(for: resource)?.skinning
}
```

```swift
// GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: importedAnimatedGlobalsFromMeshPalette(...)
// 修改后: 通过统一 bridge 字段 assetToMeshBindTransform 回推 asset/global animated joints
private func importedAnimatedGlobalsFromMeshPalette(
    paletteMesh: [simd_float4x4],
    sourceSkin: RuntimeMeshSkinningFacts
) -> [simd_float4x4]? {
    guard paletteMesh.count == sourceSkin.inverseBindMatrices.count,
          paletteMesh.count == sourceSkin.jointParents.count,
          !paletteMesh.isEmpty else { return nil }
    let meshBindGlobal = simd_inverse(sourceSkin.assetToMeshBindTransform)
    var globalsAnimated: [simd_float4x4] = []
    globalsAnimated.reserveCapacity(paletteMesh.count)
    for j in 0..<paletteMesh.count {
        let jointGlobalMesh = paletteMesh[j] * simd_inverse(sourceSkin.inverseBindMatrices[j])
        globalsAnimated.append(meshBindGlobal * jointGlobalMesh)
    }
    return globalsAnimated
}
```

```swift
// GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: importedPaletteForMesh(...)
// 修改后: 每 mesh palette 派生统一基于 RuntimeMeshSkinningFacts
private func importedPaletteForMesh(
    resource: RenderMeshResource,
    assets: AssetManager,
    globalsAnimated: [simd_float4x4]?
) -> [simd_float4x4]? {
    guard let skin = runtimeMeshSkinning(for: resource, assets: assets) else { return nil }
    guard let globalsAnimated,
          globalsAnimated.count == skin.inverseBindMatrices.count,
          globalsAnimated.count == skin.jointParents.count,
          !globalsAnimated.isEmpty else {
        return skin.jointMatricesRestPose
    }
    var paletteMesh: [simd_float4x4] = []
    paletteMesh.reserveCapacity(globalsAnimated.count)
    for j in 0..<globalsAnimated.count {
        let jointGlobalMesh = skin.assetToMeshBindTransform * globalsAnimated[j]
        paletteMesh.append(jointGlobalMesh * skin.inverseBindMatrices[j])
    }
    return paletteMesh
}
```

## 修改 4：把 `Renderer` 的 rest-pose fallback 收口到统一 skinning facts

### 修改前

`Renderer.getOrLoadRestPoseJointMatrices(_:)` 仍直接回退到 `glb` 专用 skinning API。

```swift
// GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift
// 函数: getOrLoadRestPoseJointMatrices(_:)
// 修改前: rest pose fallback 仍直接走 glb 专用 getOrLoadSkinningData(resourceName:)
private func getOrLoadRestPoseJointMatrices(_ resource: RenderMeshResource) -> [simd_float4x4] {
    if let dbg = getOrLoadSkeletonDebugData(resource) { return dbg.jointMatricesRestPose }
    guard case .glb(let name) = resource else { return [matrix_identity_float4x4] }
    if let skin = assets.getOrLoadSkinningData(resourceName: name) { return skin.jointMatricesRestPose }
    return Array(repeating: matrix_identity_float4x4, count: Self.maxSkinJoints)
}
```

### 修改后

改为统一回退到 `AssetManager.getOrLoadRuntimeMeshSkinningFacts(for:)`。

```swift
// GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift
// 函数: getOrLoadRestPoseJointMatrices(_:)
// 修改后: rest pose fallback 统一走 RuntimeMeshSkinningFacts
private func getOrLoadRestPoseJointMatrices(_ resource: RenderMeshResource) -> [simd_float4x4] {
    if let dbg = getOrLoadSkeletonDebugData(resource) { return dbg.jointMatricesRestPose }
    if let skin = assets.getOrLoadRuntimeMeshSkinningFacts(for: resource) { return skin.jointMatricesRestPose }
    return Array(repeating: matrix_identity_float4x4, count: Self.maxSkinJoints)
}
```

## 结果

这次 `Phase 1` 完成后，`MotionEditor` 侧的 skinning 合同已经进入统一状态：

- `FBX` 和 `glb` 都能桥接到 `RuntimeMeshSkinningFacts`
- `AssetManager` 有了统一的 skinning facts 入口
- `MotionEditorPhase1Runtime` 的运行主链不再直接依赖 `FBXSkinningExtractor.SkinningData`
- `FBX` 原始 skinning 结构继续保留给诊断日志，不再承担运行时主链职责
- `Renderer` 的 rest-pose fallback 也已接入统一 skinning facts

## 验证

本轮已完成：

- 读取实际 `git diff` 对齐修改内容
- 对以下文件执行 `ReadLints`
  - `GameEngine_Ver_1/SharedHost/Assets/ImportedSkeletonAssetFacts.swift`
  - `GameEngine_Ver_1/SharedHost/Assets/AssetManager.swift`
  - `GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift`
  - `GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift`

结果：

- 无新增 lint 错误

本轮未完成：

- 实际运行时验收
- `glb` 资产级 skeletal asset registry 统一

原因：

- 这两项属于后续 `Phase 2+` 范围，不属于本次 `Phase 1`
