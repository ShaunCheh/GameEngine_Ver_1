# 20260310_123254_test_pose_backward_tilt_fix

## 背景

这次修改对应 `MotionEditor` 中 imported `FBX` 的一个回归问题：

- 导入 `FBX`
- 开启 `skinned preview`
- 再开启 `Test Pose`

此时模型会整体绕 `X` 轴向 `-Z` 方向旋转约 `90°`，视觉上表现为“向后倒”。

这次没有继续在 mesh 层补丁，而是按根因修正 `Test Pose` 的空间语义：

- `fbxGlobalPoseController` 必须消费 **asset-level skeleton**
- 不能再把 **已经适配到 mesh MODEL space 的 skeleton/palette** 当成 **asset/global skeleton** 再转换一次

本轮实际修改文件：

- `GameEngine_Ver_1/SharedHost/Assets/ImportedSkeletonAssetFacts.swift`
- `GameEngine_Ver_1/MotionEditorApp/Runtime/SkeletonEditing/MotionEditorSkeletonGizmoController.swift`
- `GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift`

## 时间戳来源

```bash
# 文件: system date
# 函数: shell command
# 作用: 生成本次记录文件名使用的时间戳
date +"%Y%m%d_%H%M%S"
```

执行结果：`20260310_123254`

## 根因

问题不在 `applyRotationAbsolute(...)` 的旋转轴本身，而在 `Test Pose` 这条链的**空间真源错位**：

1. `fbxGlobalPoseController` 名义上是“global / asset-level skeleton controller”
2. 但它实际通过 `getOrLoadRuntimeSkeletonDebugFactsAdaptedToMesh(for:)` 取到的是 **mesh MODEL space** 的 skeleton
3. 后续代码又把这套 mesh-space palette 回推成“global animated globals”
4. 再通过 `importedPaletteForMesh(...)` 把它转换回 mesh palette

结果就是 `assetToMeshBindTransform` 被重复应用了一次，模型整体吃到了一次额外的刚性旋转；对当前 `FBX` 来说，这个变换里正好包含了接近 `X 轴 -90°` 的基空间修正，所以开启 `Test Pose` 后模型会向后倒。

## 修改 1：补齐 asset-level skeleton 到 gizmo/debug shape 的桥接

### 修改前

运行时已经有 `RuntimeSkeletonFacts`，但 `Test Pose` controller 只能消费 `ImportedSkeletonDebugFacts` / `GltfSkeletonDebugLoader.SkeletonDebugData` 这种 debug 形状。

缺少一条明确的 **asset-level skeleton -> gizmo/debug skeleton** 桥接。

```swift
// 文件路径: GameEngine_Ver_1/SharedHost/Assets/ImportedSkeletonAssetFacts.swift
// 函数: RuntimeSkeletonFacts.init(debugFacts:)
// 修改前: 只有 debugFacts -> runtimeSkeleton 的方向，没有 runtimeSkeleton -> debugFacts 的桥接
extension RuntimeSkeletonFacts {
    init(debugFacts: ImportedSkeletonDebugFacts) {
        self.jointNodes = debugFacts.jointNodes
        self.jointParents = debugFacts.jointParents
        self.jointBindPositionsModel = debugFacts.jointBindPositionsModel
        self.jointBindGlobalsModel = debugFacts.jointBindGlobalsModel
    }
}
```

### 修改后

这次新增 `RuntimeSkeletonFacts -> GltfSkeletonDebugLoader.SkeletonDebugData` 的桥接：

- 直接复用 asset-level `jointBindGlobalsModel`
- 为 asset-level skeleton 生成对应的 `inverseBindMatrices`
- 生成 rest-pose palette，供 gizmo / `Test Pose` controller 使用

```swift
// 文件路径: GameEngine_Ver_1/SharedHost/Assets/ImportedSkeletonAssetFacts.swift
// 函数: GltfSkeletonDebugLoader.SkeletonDebugData.init(runtimeSkeleton:)
// 修改后: 为 asset-level skeleton 提供 gizmo/debug 可消费的统一 skeleton 形状
extension GltfSkeletonDebugLoader.SkeletonDebugData {
    init(runtimeSkeleton: RuntimeSkeletonFacts) {
        let jointCount = runtimeSkeleton.jointParents.count
        let jointNodes: [Int] = (runtimeSkeleton.jointNodes.count == jointCount)
            ? runtimeSkeleton.jointNodes
            : Array(0..<jointCount)
        let jointBindPositionsModel: [SIMD3<Float>] = (runtimeSkeleton.jointBindPositionsModel.count == jointCount)
            ? runtimeSkeleton.jointBindPositionsModel
            : runtimeSkeleton.jointBindGlobalsModel.map { m in
                SIMD3<Float>(m.columns.3.x, m.columns.3.y, m.columns.3.z)
            }
        let inverseBindMatrices: [simd_float4x4] = runtimeSkeleton.jointBindGlobalsModel.map { simd_inverse($0) }
        let jointMatricesRestPose: [simd_float4x4] = zip(
            runtimeSkeleton.jointBindGlobalsModel,
            inverseBindMatrices
        ).map { bindGlobal, inverseBind in
            bindGlobal * inverseBind
        }

        self = GltfSkeletonDebugLoader.SkeletonDebugData(
            jointNodes: jointNodes,
            jointParents: runtimeSkeleton.jointParents,
            jointBindPositionsModel: jointBindPositionsModel,
            jointBindGlobalsModel: runtimeSkeleton.jointBindGlobalsModel,
            inverseBindMatrices: inverseBindMatrices,
            jointMatricesRestPose: jointMatricesRestPose
        )
    }
}
```

## 修改 2：让 `MotionEditorSkeletonGizmoController` 支持按 asset identity 装载 skeleton

### 修改前

`MotionEditorSkeletonGizmoController` 的 source key 只有两类：

- `glb(String)`
- `imported(RenderMeshResource)`

并且 `ensureSkeletonLoadedIfNeeded(...)` / `ensureSkeletonLinesLoadedIfNeeded(...)` 只有按 `resource` 装载的入口。

这会让 `fbxGlobalPoseController` 天然走到 **mesh-space adapted skeleton** 路径上。

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/Runtime/SkeletonEditing/MotionEditorSkeletonGizmoController.swift
// 函数: SkeletonSourceKey, ensureSkeletonLoadedIfNeeded(assets:resource:), ensureSkeletonLinesLoadedIfNeeded(assets:resource:)
// 修改前: controller 只能按 mesh resource 装载 skeleton，无法表达 asset-level source
private enum SkeletonSourceKey: Equatable {
    case glb(String)
    case imported(RenderMeshResource)
}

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

### 修改后

这次新增了 asset 级 source key 和一组重载入口：

- `case runtimeSkeletalAsset(RuntimeSkeletalAssetHandle)`
- `ensureSkeletonLoadedIfNeeded(assetHandle:skeleton:)`
- `ensureSkeletonLinesLoadedIfNeeded(assetHandle:skeleton:)`

同时提取出 `cacheLoadedSkeletonIfNeeded(...)`，让两类入口共用同一套缓存装载逻辑。

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/Runtime/SkeletonEditing/MotionEditorSkeletonGizmoController.swift
// 函数: SkeletonSourceKey, cacheLoadedSkeletonIfNeeded(...), ensureSkeletonLoadedIfNeeded(assetHandle:skeleton:), ensureSkeletonLinesLoadedIfNeeded(assetHandle:skeleton:)
// 修改后: controller 既能按 mesh resource 装载 mesh-space skeleton，也能按 asset handle 装载 asset-level skeleton
private enum SkeletonSourceKey: Equatable {
    case glb(String)
    case imported(RenderMeshResource)
    case runtimeSkeletalAsset(RuntimeSkeletalAssetHandle)
}

@discardableResult
private func cacheLoadedSkeletonIfNeeded(
    _ skeleton: GltfSkeletonDebugLoader.SkeletonDebugData,
    sourceKey: SkeletonSourceKey
) -> GltfSkeletonDebugLoader.SkeletonDebugData {
    updateSkeletonSourceIfNeeded(sourceKey)
    if cachedSkeleton == nil {
        cachedSkeleton = skeleton
    }
    if cachedSkeletonLines == nil {
        cachedSkeletonLines = skeletonLines(from: skeleton)
    }
    return cachedSkeleton ?? skeleton
}

func ensureSkeletonLoadedIfNeeded(
    assetHandle: RuntimeSkeletalAssetHandle,
    skeleton: GltfSkeletonDebugLoader.SkeletonDebugData
) -> GltfSkeletonDebugLoader.SkeletonDebugData? {
    cacheLoadedSkeletonIfNeeded(skeleton, sourceKey: .runtimeSkeletalAsset(assetHandle))
}

func ensureSkeletonLinesLoadedIfNeeded(
    assetHandle: RuntimeSkeletalAssetHandle,
    skeleton: GltfSkeletonDebugLoader.SkeletonDebugData
) -> GltfSkeletonLoader.SkeletonLines? {
    _ = cacheLoadedSkeletonIfNeeded(skeleton, sourceKey: .runtimeSkeletalAsset(assetHandle))
    return cachedSkeletonLines
}
```

## 修改 3：把 `fbxGlobalPoseController` 从 mesh-space 真源切回 asset-level 真源

### 修改前

`MotionEditorPhase1Runtime` 里 `fbxGlobalPoseController` 的注释写的是“global skeleton controller”，但实际仍按 `selected.resource` 去装载：

- `ensureSkeletonLoadedIfNeeded(assets:resource:)`
- `ensureSkeletonLinesLoadedIfNeeded(assets:resource:)`

这两条入口内部都会走 `getOrLoadRuntimeSkeletonDebugFactsAdaptedToMesh(for:)`，拿到的是 **mesh MODEL space** skeleton。

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: makeFrame(ctx:)
// 修改前: fbxGlobalPoseController 名义上是 global/controller，但实际仍按 selected.resource 加载 mesh-space skeleton
if fbxPreviewSkinnedEnabled,
   fbxPreviewAutoTestPoseEnabled,
   let selected = selectedFbxPreviewContext,
   let skin = selectedImportedSkin,
   let globalDbg = fbxGlobalPoseController.ensureSkeletonLoadedIfNeeded(
        assets: ctx.assets,
        resource: selected.resource
   ) {
    _ = fbxGlobalPoseController.ensureSkeletonLinesLoadedIfNeeded(
        assets: ctx.assets,
        resource: selected.resource
    )
    fbxGlobalPoseController.ensureEditPoseCaches()
    if fbxGlobalPoseController.paletteJointMatricesModel == nil {
        _ = fbxGlobalPoseController.rebuildPalette()
    }

    if let paletteGlobal = fbxGlobalPoseController.paletteJointMatricesModel,
       paletteGlobal.count == globalDbg.inverseBindMatrices.count,
       !paletteGlobal.isEmpty {
        importedAnimatedGlobals = zip(paletteGlobal, globalDbg.inverseBindMatrices).map { palette, invBind in
            palette * simd_inverse(invBind)
        }
        fbxGlobalTestPoseGlobals = importedAnimatedGlobals
    }
}
```

### 修改后

这次新增 `runtimeSkeletonDebugFacts(assets:)`，把 `currentRuntimeSkeletalAsset(...).skeleton` 转成 asset-level debug shape；然后 `fbxGlobalPoseController` 直接按 `runtimeAsset.handle` 装载 asset-level skeleton。

这样这条链才真正满足：

- controller 内部是 **asset-level skeleton**
- 回推出来的 `paletteGlobal -> importedAnimatedGlobals` 也是 **asset/global space**
- 最后再经 `importedPaletteForMesh(...)` 转到各个 mesh 的 palette

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: runtimeSkeletonDebugFacts(assets:), makeFrame(ctx:)
// 修改后: Test Pose 的 global controller 改为直接消费 asset-level skeleton 真源
private func runtimeSkeletonDebugFacts(assets: AssetManager) -> ImportedSkeletonDebugFacts? {
    guard let skeleton = runtimeSkeletonFacts(assets: assets) else { return nil }
    return ImportedSkeletonDebugFacts(runtimeSkeleton: skeleton)
}

if fbxPreviewSkinnedEnabled,
   fbxPreviewAutoTestPoseEnabled,
   let selected = selectedFbxPreviewContext,
   let skin = selectedImportedSkin,
   let runtimeAsset = currentRuntimeSkeletalAsset(assets: ctx.assets),
   let globalDbg = runtimeSkeletonDebugFacts(assets: ctx.assets),
   let _ = fbxGlobalPoseController.ensureSkeletonLoadedIfNeeded(
        assetHandle: runtimeAsset.handle,
        skeleton: globalDbg
   ) {
    _ = fbxGlobalPoseController.ensureSkeletonLinesLoadedIfNeeded(
        assetHandle: runtimeAsset.handle,
        skeleton: globalDbg
    )
    fbxGlobalPoseController.ensureEditPoseCaches()
    if fbxGlobalPoseController.paletteJointMatricesModel == nil {
        _ = fbxGlobalPoseController.rebuildPalette()
    }

    if let paletteGlobal = fbxGlobalPoseController.paletteJointMatricesModel,
       paletteGlobal.count == globalDbg.inverseBindMatrices.count,
       !paletteGlobal.isEmpty {
        importedAnimatedGlobals = zip(paletteGlobal, globalDbg.inverseBindMatrices).map { palette, invBind in
            palette * simd_inverse(invBind)
        }
        fbxGlobalTestPoseGlobals = importedAnimatedGlobals
    }
}
```

## 修改 4：同步修正文档化注释，明确 `Test Pose` 的空间语义

### 修改前

注释里仍然把 `Scheme A` 表述成“FBX Model-graph global space”，但在 `Phase 3/4` 之后，代码真正应该依赖的是统一 runtime asset 的 asset-level skeleton facts。

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: MotionEditorPhase1Runtime 存储属性, makeFrame(ctx:)
// 修改前: 注释仍然强调 FBX global space，容易掩盖 controller 实际吃的是 mesh-adapted skeleton 的问题
// Scheme A: a single global skeleton controller for Test Pose (FBX Model-graph global space).
private let fbxGlobalPoseController = MotionEditorSkeletonGizmoController()

// Scheme A:
// - Test Pose is defined in a single FBX global skeleton space (shared across all meshes).
// - For the selected mesh, we convert the global pose into a per-mesh palette for GPU skinning.
```

### 修改后

这次把注释改成 asset-level skeleton 语义，和当前修正后的真实数据流保持一致。

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: MotionEditorPhase1Runtime 存储属性, makeFrame(ctx:)
// 修改后: 注释明确 Test Pose 依赖的是统一 runtime asset 的 asset-level skeleton 空间
// Scheme A: a single asset-level skeleton controller for Test Pose.
// For current imported FBX assets, this asset bind/model space matches the extracted global rest skeleton.
private let fbxGlobalPoseController = MotionEditorSkeletonGizmoController()

// Scheme A:
// - Test Pose is defined in a single asset-level skeleton space (shared across all meshes).
// - For the selected mesh, we convert that asset pose into a per-mesh palette for GPU skinning.
```

## 结果

这次修复的核心不是“再调一次角度”或“在 mesh 层打补丁”，而是把 `Test Pose` 链重新拉回正确的空间语义：

- `fbxGlobalPoseController` 不再消费 mesh-adapted skeleton
- `paletteGlobal` 真正代表 asset-level skeleton 的 pose
- `fbxGlobalTestPoseGlobals` 真正代表 asset/global animated globals
- `importedPaletteForMesh(...)` 只执行一次正确的 `asset -> mesh` 转换

按这个修改，开启 `Test Pose` 后不应再出现 imported `FBX` 整体向后倒的现象。

## 当前验证情况

- 已完成代码修改
- 已完成本次修改记录整理
- 本轮未提交 git commit
- 完整运行时构建仍受当前环境中的 `Metal Toolchain` 问题影响，尚未在这里完成最终 build 验证
