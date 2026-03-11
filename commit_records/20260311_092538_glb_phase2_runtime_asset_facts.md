# 20260311_092538_glb_phase2_runtime_asset_facts

## 背景

这次修改对应 `GLB 多 mesh 角色化计划` 的 `方案2 Phase2`，目标是不再让 `GLB` runtime 资产停留在“只有一个 merged mesh entry 的兼容模型”，而是正式让 `AssetManager` 为 `GLB` 构建真正的：

- 一个 asset-level `RuntimeSkeletalAssetHandle`
- 一个 asset-level `RuntimeSkeletonFacts`
- 多个 `RuntimeSkeletalAssetMeshEntry`
- 多个按 `RenderMeshResource.glbSubmesh(...)` 建立的 `RuntimeMeshSkinningFacts`

这一阶段的重点，不只是把 `meshEntries[]` 填满，还要把 asset skeleton 到每个 submesh local mesh 空间的适配合同补齐。否则后续 `Phase3 / Phase4` 一旦切到按 submesh 驱动 runtime、gizmo、skeleton overlay，就会出现 mesh 与骨骼空间不一致的问题。

## 时间戳来源

```bash
# 文件路径: system date
# 函数: shell command
# 作用: 生成本次记录文件名使用的时间戳前缀
date +"%Y%m%d_%H%M%S"
```

执行结果：`20260311_092538`

## 修改文件

- `GameEngine_Ver_1/SharedHost/Assets/ImportedSkeletonAssetFacts.swift`
- `GameEngine_Ver_1/SharedHost/Assets/AssetManager.swift`

## 修改 1：`RuntimeMeshSkinningFacts` 从“GLB 仅支持 identity mesh 空间”升级为“支持 submesh mesh-local 空间适配”

### 修改前

```swift
// 文件路径: GameEngine_Ver_1/SharedHost/Assets/ImportedSkeletonAssetFacts.swift
// 函数: RuntimeMeshSkinningFacts.init(gltfSkinning:skeletonDebug:)
// 作用: 修改前 GLB 只支持 merged 资产级 mesh 空间；assetToMeshBindTransform 固定为 identity
/// Per-mesh skinning facts that adapt one asset-level skeleton into the mesh MODEL space.
///
/// Space contract:
/// - `assetToMeshBindTransform` converts an asset-level bind/global joint transform into the
///   current mesh MODEL bind space.
/// - For current FBX extraction this is exactly `meshInvBindGlobal`.
/// - For current GLB assets the expected value is identity because skeleton and mesh already
///   share the same MODEL space.
/// - `jointBindGlobalsModel`, `inverseBindMatrices`, and `jointMatricesRestPose` are all in
///   the mesh MODEL space that the GPU skinning path consumes.
struct RuntimeMeshSkinningFacts: Equatable {
    var jointParents: [Int]
    var assetToMeshBindTransform: simd_float4x4
    var jointBindGlobalsModel: [simd_float4x4]
    var inverseBindMatrices: [simd_float4x4]
    var jointMatricesRestPose: [simd_float4x4]
}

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

### 修改后

```swift
// 文件路径: GameEngine_Ver_1/SharedHost/Assets/ImportedSkeletonAssetFacts.swift
// 函数: RuntimeMeshSkinningFacts.init(gltfSkinning:skeletonDebug:meshModelGlobal:)
// 作用: 修改后 GLB 可以把 asset-level skeleton 正式适配到每个 submesh 的 local mesh MODEL 空间
/// Per-mesh skinning facts that adapt one asset-level skeleton into the mesh MODEL space.
///
/// Space contract:
/// - `assetToMeshBindTransform` converts an asset-level bind/global joint transform into the
///   current mesh MODEL bind space.
/// - For current FBX extraction this is exactly `meshInvBindGlobal`.
/// - For legacy merged GLB assets the expected value is identity because skeleton and mesh
///   already share the same MODEL space.
/// - For exact `.glbSubmesh(...)` assets this may be `inverse(modelGlobal)` so the same
///   asset-level skeleton can be adapted into one submesh-local MODEL space.
/// - `jointBindGlobalsModel`, `inverseBindMatrices`, and `jointMatricesRestPose` are all in
///   the mesh MODEL space that the GPU skinning path consumes.
struct RuntimeMeshSkinningFacts: Equatable {
    var jointParents: [Int]
    var assetToMeshBindTransform: simd_float4x4
    var jointBindGlobalsModel: [simd_float4x4]
    var inverseBindMatrices: [simd_float4x4]
    var jointMatricesRestPose: [simd_float4x4]
}

extension RuntimeMeshSkinningFacts {
    init(
        gltfSkinning: GltfSkinningLoader.SkinningData,
        skeletonDebug: GltfSkeletonDebugLoader.SkeletonDebugData,
        meshModelGlobal: simd_float4x4
    ) {
        self.jointParents = skeletonDebug.jointParents

        let assetToMeshBindTransform: simd_float4x4 = {
            let inv = simd_inverse(meshModelGlobal)
            let values = [
                inv.columns.0.x, inv.columns.0.y, inv.columns.0.z, inv.columns.0.w,
                inv.columns.1.x, inv.columns.1.y, inv.columns.1.z, inv.columns.1.w,
                inv.columns.2.x, inv.columns.2.y, inv.columns.2.z, inv.columns.2.w,
                inv.columns.3.x, inv.columns.3.y, inv.columns.3.z, inv.columns.3.w,
            ]
            return values.allSatisfy(\.isFinite) ? inv : matrix_identity_float4x4
        }()

        self.assetToMeshBindTransform = assetToMeshBindTransform
        self.jointBindGlobalsModel = skeletonDebug.jointBindGlobalsModel.map { bindGlobal in
            assetToMeshBindTransform * bindGlobal
        }
        self.inverseBindMatrices = gltfSkinning.inverseBindMatrices.map { inverseBind in
            inverseBind * meshModelGlobal
        }
        self.jointMatricesRestPose = zip(
            self.jointBindGlobalsModel,
            self.inverseBindMatrices
        ).map { bindGlobalMesh, inverseBindMesh in
            bindGlobalMesh * inverseBindMesh
        }
    }
}
```

## 修改 2：`AssetManager.buildRuntimeSkeletalAssetFactsForGlb(name:)` 从单个 merged entry 改成真正的 `meshEntries[]`

### 修改前

```swift
// 文件路径: GameEngine_Ver_1/SharedHost/Assets/AssetManager.swift
// 函数: buildRuntimeSkeletalAssetFactsForGlb(name:)
// 作用: 修改前 GLB runtime skeletal asset 只有一个 merged mesh entry，无法表达一个 character 下的多个 submesh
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
```

### 修改后

```swift
// 文件路径: GameEngine_Ver_1/SharedHost/Assets/AssetManager.swift
// 函数: buildRuntimeSkeletalAssetFactsForGlb(name:)
// 作用: 修改后 GLB runtime skeletal asset 会基于 GltfSubmeshCatalog 生成真实的多 mesh entry，并为每个 glbSubmesh 建立独立 skinning facts
private func buildRuntimeSkeletalAssetFactsForGlb(name: String) -> RuntimeSkeletalAssetFacts? {
    guard let skeletonDebug = getOrLoadSkeletonDebugData(resourceName: name),
          let skinning = getOrLoadSkinningData(resourceName: name),
          let glb = getOrLoadGlbChunks(resourceName: name),
          let catalog = GltfSubmeshCatalog.load(
            glb: glb,
            assetName: name,
            debugName: "\(name).glb"
          ) else {
        return nil
    }
    let jointCount = skeletonDebug.jointParents.count
    guard jointCount > 0,
          skeletonDebug.jointBindGlobalsModel.count == jointCount,
          skinning.inverseBindMatrices.count == jointCount,
          skinning.jointMatricesRestPose.count == jointCount,
          !catalog.entries.isEmpty else {
        return nil
    }

    let legacyMergedResource: RenderMeshResource = .glb(name: name)
    let handle = runtimeSkeletalAssetHandleForGlb(name: name)
    let meshEntries: [RuntimeSkeletalAssetMeshEntry] = catalog.entries.map { entry in
        RuntimeSkeletalAssetMeshEntry(
            meshName: entry.displayName,
            meshResource: entry.meshResource,
            modelGlobal: entry.modelGlobal
        )
    }
    var skinningByMeshResource: [RenderMeshResource: RuntimeMeshSkinningFacts] = [:]
    skinningByMeshResource.reserveCapacity(catalog.entries.count + 1)

    // 兼容旧 `.glb(name:)` 主链路，直到后续 phase 清理 legacy path。
    skinningByMeshResource[legacyMergedResource] = RuntimeMeshSkinningFacts(
        gltfSkinning: skinning,
        skeletonDebug: skeletonDebug
    )
    for entry in catalog.entries {
        skinningByMeshResource[entry.meshResource] = RuntimeMeshSkinningFacts(
            gltfSkinning: skinning,
            skeletonDebug: skeletonDebug,
            meshModelGlobal: entry.modelGlobal
        )
    }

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
}
```

## 修改 3：runtime skinning / skeleton debug 查询统一收口到 exact-first GLB helper

### 修改前

```swift
// 文件路径: GameEngine_Ver_1/SharedHost/Assets/AssetManager.swift
// 函数: getOrLoadRuntimeSkeletonDebugFactsAdaptedToMesh(for:), getOrLoadRuntimeMeshSkinningFacts(for:)
// 作用: 修改前调用点既走 runtimeGlbSkinningFacts(...)，又额外直接回退到 asset.skinningFacts(...)，exact-first 规则没有完全收口到一处
func getOrLoadRuntimeSkeletonDebugFactsAdaptedToMesh(for meshResource: RenderMeshResource) -> ImportedSkeletonDebugFacts? {
    guard let asset = getOrLoadRuntimeSkeletalAsset(for: meshResource),
          let skin = runtimeGlbSkinningFacts(in: asset, for: meshResource) ?? asset.skinningFacts(for: meshResource) else {
        return nil
    }
    return makeRuntimeSkeletonDebugFactsAdaptedToMesh(
        skeleton: asset.skeleton,
        skin: skin
    )
}

func getOrLoadRuntimeMeshSkinningFacts(for meshResource: RenderMeshResource) -> RuntimeMeshSkinningFacts? {
    guard let asset = getOrLoadRuntimeSkeletalAsset(for: meshResource) else { return nil }
    return runtimeGlbSkinningFacts(in: asset, for: meshResource) ?? asset.skinningFacts(for: meshResource)
}
```

### 修改后

```swift
// 文件路径: GameEngine_Ver_1/SharedHost/Assets/AssetManager.swift
// 函数: runtimeGlbSkinningFacts(in:for:), getOrLoadRuntimeSkeletonDebugFactsAdaptedToMesh(for:), getOrLoadRuntimeMeshSkinningFacts(for:)
// 作用: 修改后 exact glbSubmesh 命中和 legacy merged alias fallback 都统一收口到 runtimeGlbSkinningFacts(...)，调用面不再各自拼回退逻辑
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

func getOrLoadRuntimeSkeletonDebugFactsAdaptedToMesh(for meshResource: RenderMeshResource) -> ImportedSkeletonDebugFacts? {
    guard let asset = getOrLoadRuntimeSkeletalAsset(for: meshResource),
          let skin = runtimeGlbSkinningFacts(in: asset, for: meshResource) else {
        return nil
    }
    return makeRuntimeSkeletonDebugFactsAdaptedToMesh(
        skeleton: asset.skeleton,
        skin: skin
    )
}

func getOrLoadRuntimeMeshSkinningFacts(for meshResource: RenderMeshResource) -> RuntimeMeshSkinningFacts? {
    guard let asset = getOrLoadRuntimeSkeletalAsset(for: meshResource) else { return nil }
    return runtimeGlbSkinningFacts(in: asset, for: meshResource)
}
```

## 验证

### Lints

- `ReadLints` 在 `ImportedSkeletonAssetFacts.swift` 上仍报告一组 `SourceKit` 类型缺失/构造器签名错误。
- 这些诊断与本次 `xcodebuild` 结果不一致：`xcodebuild` 在进入 `Metal` 编译前没有报出对应的 Swift 编译错误。
- 因此这里仍按 IDE / SourceKit 诊断噪声记录，不把它判定为本次修改引入的新 Swift 编译失败。

### 编译验证

```bash
# 文件路径: 项目根目录
# 函数: shell command
# 作用: 使用工作区内 DerivedData 做一次 Debug 构建，验证本次 Phase2 修改没有引入新的 Swift 编译问题
DEVELOPER_DIR="/Applications/Xcode.app/Contents/Developer" \
xcodebuild -project "GameEngine_Ver_1.xcodeproj" \
  -scheme "GameEngine_Ver_1" \
  -configuration Debug \
  -derivedDataPath ".build/DerivedData" \
  build
```

结果：

- 构建仍然失败在已知环境问题：`cannot execute tool 'metal' due to missing Metal Toolchain`。
- 在到达 `CompileMetalFile` 之前，没有出现新的 Swift 编译报错。

## 当前边界

- 这次 `Phase2` 已经让 `AssetManager` 内部的 `GLB runtime skeletal asset` 真正变成了 `character -> meshEntries[]`，但 `MotionEditor` 视口和交互主链路还没有切到统一的 `activeCharacter / activeMesh` 真源；那是 `方案2 Phase3` 的工作。
- 旧的 `.glb(name:)` 仍保留在 `skinningByMeshResource` 里作为兼容 alias，目的是保证当前默认 `GLB` 主链路不被这一阶段打断。
- 这次没有改动 `panel UI`、`render owner`、`gizmo owner` 的最终选择逻辑；这些仍留待后续 phase 收口。
