# 20260311_162142_fbx_pose_persistence_diagnosis_and_fix

## 背景

这次记录覆盖的是 `方案2 Phase4` 收尾过程中发现的一次 `FBX` 侧姿态复位问题，以及围绕这个问题做的日志定位和最终修复。

问题场景是：

- 进入 `FBX` 面板
- 导入 `A2/2A.fbx`
- 打开 `skinned preview`
- 保持 `test pose = false`
- 选中一个骨骼，通过 gizmo 圆环做旋转
- 切换到同一个 `FBX character` 的另一个 mesh

现象是：切换 mesh 后，刚刚通过 gizmo 做出来的 pose 看起来复位了。

## 时间戳来源

```bash
# 文件路径: system date
# 函数: shell command
# 作用: 生成本次记录文件名使用的时间戳前缀
date +"%Y%m%d_%H%M%S"
```

执行结果：`20260311_162142`

## 涉及文件

- `GameEngine_Ver_1/MotionEditorApp/Runtime/SkeletonEditing/MotionEditorSkeletonGizmoController.swift`
- `GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift`
- `GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorFbxImportPanelView_macOS.swift`（辅助分析，未修改）

## 问题现象

### 复现场景日志（修复前）

```bash
# 文件路径: FBX 面板日志输出
# 函数: FBX gizmo 拖拽后切换 mesh
# 作用: 修改前同一 character 内切换 mesh 时，controller 从旧 mesh source 切到新 mesh source，pose cache 归零
[FBXPoseSwitchDiag] selected=fbx:A2/2A#0 active=fbx:A2/2A#0 selectedHandle=fbxImport:A2/2A.fbx activeHandle=fbxImport:A2/2A.fbx editActive=true testPose=false ringDrag=false skinJoints=133 globals=count=133 controller{source=imported:fbx:A2/2A#0 skeleton=true lines=true bindTRS=133 palette=133 extraCount=133 nonZero=1 firstJoint=127 firstDeg=81.545265 maxDeg=81.545265}
[FBXPoseSwitchDiag] selected=fbx:A2/2A#2 active=fbx:A2/2A#2 selectedHandle=fbxImport:A2/2A.fbx activeHandle=fbxImport:A2/2A.fbx editActive=true testPose=false ringDrag=false skinJoints=133 globals=count=133 controller{source=imported:fbx:A2/2A#2 skeleton=true lines=true bindTRS=133 palette=133 extraCount=133 nonZero=0 firstJoint=nil firstDeg=0.0 maxDeg=0.0}
```

### 现象说明

- 切换前后 `selectedHandle` / `activeHandle` 都没有变化，仍然是同一个 `fbxImport:A2/2A.fbx`。
- 但 `controller.source` 从 `imported:fbx:A2/2A#0` 变成了 `imported:fbx:A2/2A#2`。
- 同时 `nonZero` 从 `1` 直接掉回 `0`，说明 gizmo controller 里的 pose cache 已经被清空了。

这意味着问题不是“切到了另一个 character”，而是“同一个 character 内切 mesh 时，pose 被按 mesh 级 owner 清掉了”。

## 日志分析与原因

### 原因 1：`FBX` 的 gizmo cache key 是 mesh 级，不是 character 级

#### 修改前

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/Runtime/SkeletonEditing/MotionEditorSkeletonGizmoController.swift
// 函数: skeletonSourceKey(for:) / cacheLoadedSkeletonIfNeeded(...) / ensureSkeletonLoadedIfNeeded(...)
// 作用: 修改前 FBX controller 的缓存 key 直接绑定到 RenderMeshResource；切 mesh 时 key 变化，缓存会被清掉
private func skeletonSourceKey(for resource: RenderMeshResource) -> SkeletonSourceKey {
    if let assetName = resource.glbAssetName {
        return .glb(assetName)
    }
    return .imported(resource)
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
    assets: AssetManager,
    resource: RenderMeshResource
) -> GltfSkeletonDebugLoader.SkeletonDebugData? {
    guard let skeleton = assets.getOrLoadRuntimeSkeletonDebugFactsAdaptedToMesh(for: resource) else {
        clearLoadedSkeletonCache()
        return nil
    }
    return cacheLoadedSkeletonIfNeeded(skeleton, sourceKey: skeletonSourceKey(for: resource))
}
```

#### 说明

- `GLB` 走的是 `.glb(assetName)`，同一个 `GLB` character 切 submesh 时 key 不变。
- `FBX` 走的是 `.imported(resource)`，同一个 `FBX character` 的不同 mesh 对应不同 key。
- 一旦 key 变化，`updateSkeletonSourceIfNeeded(_:)` 就会触发 `clearLoadedSkeletonCache()`，于是 `cachedExtraLocalRot`、`paletteJointMatricesModel` 一起丢失。

### 原因 2：`FBX` 骨架不是单纯共享一个 mesh-local controller，就能直接跨 mesh 复用

```swift
// 文件路径: GameEngine_Ver_1/SharedHost/Assets/AssetManager.swift
// 函数: makeRuntimeSkeletonDebugFactsAdaptedToMesh(skeleton:skin:)
// 作用: FBX 的 gizmo / skeleton debug 数据在 runtime 中是按 mesh 做 assetToMeshBindTransform 适配的
private func makeRuntimeSkeletonDebugFactsAdaptedToMesh(
    skeleton: RuntimeSkeletonFacts,
    skin: RuntimeMeshSkinningFacts
) -> ImportedSkeletonDebugFacts? {
    let jointBindGlobalsModel: [simd_float4x4] = skeleton.jointBindGlobalsModel.map { bindGlobal in
        skin.assetToMeshBindTransform * bindGlobal
    }
    let jointBindPositionsModel: [SIMD3<Float>] = jointBindGlobalsModel.map { m in
        SIMD3<Float>(m.columns.3.x, m.columns.3.y, m.columns.3.z)
    }
    // ... 省略其余构造逻辑 ...
}
```

#### 说明

- `FBX` 当前用的是“asset 级 skeleton + per-mesh bind space adaptation”。
- 所以修法不能偷懒成“直接把 controller 的 key 提升成 handle”，否则 controller 会继续拿旧 mesh 的适配骨架去服务新 mesh。
- 正确修法只能是：
  - pose 真源提升到 `character` 级
  - controller 仍然跟当前 mesh 的适配骨架绑定
  - 切 mesh 时用同一个 `character pose` 去重新恢复新 mesh controller 的状态

### 辅助分析：为什么第一次 `select` 日志里 old/new 看起来都是新 mesh

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorFbxImportPanelView_macOS.swift
// 函数: tableViewSelectionDidChange(_:)
// 作用: 面板在 enqueue 事件之前，先把新 mesh 写回 ToolState；runtime 下一帧一进来就会先 syncActivePreviewState(tools:)
func tableViewSelectionDidChange(_ notification: Notification) {
    let row = meshTableView.selectedRow
    if row >= 0, row < meshList.count {
        let item = meshList[row]
        if selectedMeshResource == item.meshResource { return }
        tools.setPreviewSelectedMeshResource(item.meshResource, source: .fbx)
        tools.enqueue(.previewSelectMesh(resource: item.meshResource))
        statusLabel.stringValue = "Selected mesh #\(item.index)"
    }
}
```

#### 说明

- 这解释了为什么早期诊断里 `oldSelected` / `newSelected` 都可能已经变成新 mesh。
- 这是“日志读数的时序现象”，不是这次 pose 复位的主因。
- 这次真正的主因，还是 `fbxGizmoController` 的 pose cache 被按 mesh owner 清掉。

## 修改 1：为 `FBX` 姿态复位问题补诊断日志

### 修改前

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: FBX runtime 调试字段定义
// 作用: 修改前只有 FBX import 诊断开关，没有针对 pose 持久化问题的专用日志状态
private var fbxImportDiagEnabled: Bool = false
private var fbxPreviewMeshName: String? = nil
private var fbxPreviewMeshCenter: SIMD3<Float> = .zero
private var fbxPreviewMeshScale: Float = 1.0
private var fbxPreviewSkinnedEnabled: Bool = false
private var fbxPreviewAutoTestPoseEnabled: Bool = false
```

### 修改后

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: FBX runtime 调试字段定义 / fbxPoseDiagHandleLabel(...) / logFbxPosePersistenceDiagIfNeeded(...)
// 作用: 修改后专门记录 FBX pose 在“拖 gizmo -> 切 mesh”过程中的 handle、mesh、controller cache 和 globals 状态
private var fbxImportDiagEnabled: Bool = false
private var fbxPosePersistenceDiagEnabled: Bool = true
private var fbxPosePersistenceDiagLastSummary: String? = nil
private var fbxPoseControllerHydratedMeshResource: RenderMeshResource? = nil

private func fbxPoseDiagHandleLabel(
    for resource: RenderMeshResource?,
    assets: AssetManager
) -> String {
    guard let resource else { return "nil" }
    return assets.getOrLoadRuntimeSkeletalAsset(for: resource)?.handle.rawValue ?? "nil"
}

private func logFbxPosePersistenceDiagIfNeeded(
    tools: MotionEditorToolState,
    assets: AssetManager,
    activePreviewEditActive: Bool,
    activeSelectedSkin: RuntimeMeshSkinningFacts?
) {
    guard fbxPosePersistenceDiagEnabled else { return }
    guard activePreviewSource == .fbx, fbxPreviewSkinnedEnabled else {
        fbxPosePersistenceDiagLastSummary = nil
        return
    }

    let selectedLabel = fbxPreviewSelectedMeshResource?.debugIdentityLabel ?? "nil"
    let activeLabel = activePreviewMeshResource?.debugIdentityLabel ?? "nil"
    let selectedHandle = fbxPoseDiagHandleLabel(for: fbxPreviewSelectedMeshResource, assets: assets)
    let activeHandle = fbxPoseDiagHandleLabel(for: activePreviewMeshResource, assets: assets)
    let globalsSummary: String = {
        guard let globals = activeCharacterAnimatedGlobals else { return "nil" }
        return "count=\(globals.count)"
    }()
    let skinJointCount = activeSelectedSkin?.jointParents.count ?? -1
    let summary =
        "selected=\(selectedLabel) active=\(activeLabel) selectedHandle=\(selectedHandle) activeHandle=\(activeHandle) " +
        "editActive=\(activePreviewEditActive) testPose=\(fbxPreviewAutoTestPoseEnabled) ringDrag=\(ringDragState != nil) " +
        "skinJoints=\(skinJointCount) globals=\(globalsSummary) controller{\(fbxGizmoController.debugCacheStateSummary())}"

    if summary != fbxPosePersistenceDiagLastSummary {
        tools.appendFbxImportLogLine("[FBXPoseSwitchDiag] \(summary)")
        fbxPosePersistenceDiagLastSummary = summary
    }
}
```

### 修改后（controller 侧辅助日志）

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/Runtime/SkeletonEditing/MotionEditorSkeletonGizmoController.swift
// 函数: debugSourceKeySummary(_:) / debugCacheStateSummary()
// 作用: 修改后 controller 可以把 source key、palette、extraLocalRot 非零 joint 数量打印出来，直接证明 pose 有没有被清空
private func debugSourceKeySummary(_ key: SkeletonSourceKey?) -> String {
    guard let key else { return "nil" }
    switch key {
    case .glb(let name):
        return "glb:\(name)"
    case .imported(let resource):
        return "imported:\(resource.debugIdentityLabel)"
    case .runtimeSkeletalAsset(let handle):
        return "runtimeAsset:\(handle.rawValue)"
    }
}

func debugCacheStateSummary() -> String {
    let poseSummary: String = {
        guard let extra = cachedExtraLocalRot else { return "extra=nil" }
        var nonZeroCount = 0
        var firstNonZeroJoint: Int? = nil
        var firstNonZeroDeg: Float = 0
        var maxDeg: Float = 0

        for (jointIndex, q) in extra.enumerated() {
            let deg = abs(q.angle) * (180.0 / Float.pi)
            guard deg.isFinite else { continue }
            if deg > 0.01 {
                nonZeroCount += 1
                if firstNonZeroJoint == nil {
                    firstNonZeroJoint = jointIndex
                    firstNonZeroDeg = deg
                }
                if deg > maxDeg {
                    maxDeg = deg
                }
            }
        }

        let firstJointText = firstNonZeroJoint.map(String.init) ?? "nil"
        return "extraCount=\(extra.count) nonZero=\(nonZeroCount) firstJoint=\(firstJointText) firstDeg=\(firstNonZeroDeg) maxDeg=\(maxDeg)"
    }()

    return "source=\(debugSourceKeySummary(cachedSkeletonSourceKey)) skeleton=\(cachedSkeleton != nil) lines=\(cachedSkeletonLines != nil) bindTRS=\(cachedBindLocalTRS?.count ?? 0) palette=\(paletteJointMatricesModel?.count ?? 0) \(poseSummary)"
}
```

### 说明

- 这一步不是修复，只是为了把“pose 是否真的被清空”用日志直接钉死。
- 诊断结果明确表明：修改前切 mesh 时 `nonZero` 会从 `1` 回到 `0`。

## 修改 2：在 gizmo controller 里补“从当前 mesh palette 反解恢复 pose cache”的能力

### 修改前

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/Runtime/SkeletonEditing/MotionEditorSkeletonGizmoController.swift
// 函数: applyRotationDelta(...) / applyRotationAbsolute(...)
// 作用: 修改前 controller 只能从当前缓存继续编辑 pose，不能把另一个 mesh 的 palette 反解回 cachedExtraLocalRot
func applyRotationDelta(jointIndex j: Int, axisLocal: SIMD3<Float>, deltaAngleRad: Float) {
    ensureEditPoseCaches()
    guard var extra = cachedExtraLocalRot, j >= 0, j < extra.count else { return }
    let dq = simd_quatf(angle: deltaAngleRad, axis: axisLocal)
    extra[j] = simd_normalize(extra[j] * dq)
    cachedExtraLocalRot = extra
    _ = rebuildPalette()
}

func applyRotationAbsolute(jointIndex j: Int, axisLocal: SIMD3<Float>, angleRad: Float, startExtraRot: simd_quatf) {
    ensureEditPoseCaches()
    guard var extra = cachedExtraLocalRot, j >= 0, j < extra.count else { return }
    let dq = simd_quatf(angle: angleRad, axis: axisLocal)
    extra[j] = simd_normalize(startExtraRot * dq)
    cachedExtraLocalRot = extra
    _ = rebuildPalette()
}
```

### 修改后

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/Runtime/SkeletonEditing/MotionEditorSkeletonGizmoController.swift
// 函数: restorePoseFromPaletteModel(_:)
// 作用: 修改后 controller 可以把同一个 character 的目标 mesh palette 反解回 localAnimated / extraLocalRot，从而在切 mesh 后恢复 pose
@discardableResult
func restorePoseFromPaletteModel(_ palette: [simd_float4x4]) -> Bool {
    ensureEditPoseCaches()
    guard let skel = cachedSkeleton else { return false }
    let jointCount = skel.jointParents.count
    guard jointCount > 0,
          palette.count == jointCount,
          skel.inverseBindMatrices.count == jointCount,
          let bindTRS = cachedBindLocalTRS,
          bindTRS.count == jointCount else {
        return false
    }

    var globalAnimated: [simd_float4x4] = []
    globalAnimated.reserveCapacity(jointCount)
    for j in 0..<jointCount {
        globalAnimated.append(palette[j] * simd_inverse(skel.inverseBindMatrices[j]))
    }

    var localAnimated: [simd_float4x4] = Array(repeating: matrix_identity_float4x4, count: jointCount)
    for j in 0..<jointCount {
        let parent = skel.jointParents[j]
        if parent >= 0 && parent < jointCount {
            localAnimated[j] = simd_inverse(globalAnimated[parent]) * globalAnimated[j]
        } else {
            localAnimated[j] = globalAnimated[j]
        }
    }

    var restoredExtra: [simd_quatf] = []
    restoredExtra.reserveCapacity(jointCount)
    for j in 0..<jointCount {
        let bind = bindTRS[j]
        let animated = decomposeTRS(localAnimated[j])
        let extra = simd_normalize(simd_inverse(bind.r) * animated.r)
        restoredExtra.append(extra)
    }

    cachedExtraLocalRot = restoredExtra
    _ = rebuildPalette()
    return paletteJointMatricesModel?.count == jointCount
}
```

### 说明

- 这一步是最终修复的关键桥梁。
- 因为 `FBX` controller 绑定的是“当前 mesh 的适配骨架”，所以切 mesh 后不能直接沿用旧的 `cachedExtraLocalRot`。
- 正确做法是先根据 `character pose` 计算出“新 mesh 自己的 palette”，再把它反解回新的 controller cache。

## 修改 3：把 `FBX` pose 提升为 character 级缓存，并在切 mesh 时 hydrate 新 mesh controller

### 修改前

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: 属性定义 / tick(ctx:)
// 作用: 修改前 runtime 只有一份当前帧的 activeCharacterAnimatedGlobals 工作态，没有按 character 持久化缓存；切 mesh 时也不会把旧 pose 恢复到新 mesh controller
private var fbxImportDiagEnabled: Bool = false
private var fbxPreviewMeshName: String? = nil
private var fbxPreviewMeshCenter: SIMD3<Float> = .zero
private var fbxPreviewMeshScale: Float = 1.0
private var fbxPreviewSkinnedEnabled: Bool = false
private var fbxPreviewAutoTestPoseEnabled: Bool = false

private var activePreviewSource: MotionEditorToolState.PreviewSource = .glb
private var activePreviewMeshResource: RenderMeshResource? = nil
private var activeCharacterAnchorMeshResource: RenderMeshResource? = nil
private var activeCharacterAnimatedGlobals: [simd_float4x4]? = nil

let importedPreviewEditActive = (activePreviewSource == .fbx && activePreviewEditActive)
let activeGizmoModelMatrix = currentActiveMeshModelMatrix(assets: ctx.assets)
fbxGlobalTestPoseGlobals = nil
activeCharacterAnimatedGlobals = nil

// ... 省略 test pose 分支 ...

} else if activePreviewEditActive,
          let selectedSkin = activeSelectedSkin,
          let selectedPalette = activeGizmoController.paletteJointMatricesModel {
    activeCharacterAnimatedGlobals = runtimeAnimatedGlobalsFromMeshPalette(
        paletteMesh: selectedPalette,
        sourceSkin: selectedSkin
    )
    if activePreviewSource == .fbx {
        fbxGlobalTestPoseGlobals = activeCharacterAnimatedGlobals
    }
}
```

### 修改后

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: 属性定义 / cachedCharacterAnimatedGlobals(handle:) / cacheCharacterAnimatedGlobals(_:handle:) / syncFbxPoseControllerFromCharacterGlobalsIfNeeded(...) / tick(ctx:)
// 作用: 修改后 runtime 把 pose 按 RuntimeSkeletalAssetHandle 持久化缓存，并在 FBX 切 mesh 时先 hydrate 新 mesh controller，再继续当前帧
private var fbxImportDiagEnabled: Bool = false
private var fbxPosePersistenceDiagEnabled: Bool = true
private var fbxPosePersistenceDiagLastSummary: String? = nil
private var fbxPoseControllerHydratedMeshResource: RenderMeshResource? = nil

private var activePreviewSource: MotionEditorToolState.PreviewSource = .glb
private var activePreviewMeshResource: RenderMeshResource? = nil
private var activeCharacterAnchorMeshResource: RenderMeshResource? = nil
private var activeCharacterAnimatedGlobals: [simd_float4x4]? = nil
private var characterAnimatedGlobalsByHandle: [RuntimeSkeletalAssetHandle: [simd_float4x4]] = [:]

private func cachedCharacterAnimatedGlobals(
    handle: RuntimeSkeletalAssetHandle?
) -> [simd_float4x4]? {
    guard let handle else { return nil }
    return characterAnimatedGlobalsByHandle[handle]
}

private func cacheCharacterAnimatedGlobals(
    _ globals: [simd_float4x4]?,
    handle: RuntimeSkeletalAssetHandle?
) {
    guard let handle else { return }
    if let globals {
        characterAnimatedGlobalsByHandle[handle] = globals
    } else {
        characterAnimatedGlobalsByHandle.removeValue(forKey: handle)
    }
}

private func syncFbxPoseControllerFromCharacterGlobalsIfNeeded(
    tools: MotionEditorToolState,
    assets: AssetManager,
    controller: MotionEditorSkeletonGizmoController,
    activeSelectedSkin: RuntimeMeshSkinningFacts?,
    activeRuntimeAssetHandle: RuntimeSkeletalAssetHandle?,
    previousCharacterAnimatedGlobals: [simd_float4x4]?
) {
    guard activePreviewSource == .fbx,
          fbxPreviewSkinnedEnabled,
          !fbxPreviewAutoTestPoseEnabled,
          let resource = activePreviewMeshResource,
          activeSelectedSkin != nil else {
        return
    }
    guard fbxPoseControllerHydratedMeshResource != resource else { return }
    guard let palette = runtimePaletteForMesh(
        resource: resource,
        assets: assets,
        globalsAnimated: previousCharacterAnimatedGlobals
    ) else {
        return
    }

    let restored = controller.restorePoseFromPaletteModel(palette)
    if fbxPosePersistenceDiagEnabled {
        tools.appendFbxImportLogLine(
            "[FBXPoseSwitchDiag][hydrate] mesh=\(resource.debugIdentityLabel) handle=\(activeRuntimeAssetHandle?.rawValue ?? "nil") restored=\(restored) " +
            "globalsCount=\(previousCharacterAnimatedGlobals?.count ?? 0) paletteCount=\(palette.count) controllerAfter{\(controller.debugCacheStateSummary())}"
        )
    }
    if restored {
        fbxPoseControllerHydratedMeshResource = resource
    }
}

let activeRuntimeAsset = currentRuntimeSkeletalAsset(assets: ctx.assets)
let activeRuntimeAssetHandle = activeRuntimeAsset?.handle
let previousCharacterAnimatedGlobals = cachedCharacterAnimatedGlobals(handle: activeRuntimeAssetHandle)
activeCharacterAnimatedGlobals = previousCharacterAnimatedGlobals

let importedPreviewEditActive = (activePreviewSource == .fbx && activePreviewEditActive)
let activeGizmoModelMatrix = currentActiveMeshModelMatrix(assets: ctx.assets)
fbxGlobalTestPoseGlobals = nil
syncFbxPoseControllerFromCharacterGlobalsIfNeeded(
    tools: ctx.tools,
    assets: ctx.assets,
    controller: activeGizmoController,
    activeSelectedSkin: activeSelectedSkin,
    activeRuntimeAssetHandle: activeRuntimeAssetHandle,
    previousCharacterAnimatedGlobals: previousCharacterAnimatedGlobals
)

// ... 省略 test pose 分支 ...

if let paletteGlobal = fbxGlobalPoseController.paletteJointMatricesModel,
   paletteGlobal.count == globalDbg.inverseBindMatrices.count,
   !paletteGlobal.isEmpty {
    activeCharacterAnimatedGlobals = zip(paletteGlobal, globalDbg.inverseBindMatrices).map { palette, invBind in
        palette * simd_inverse(invBind)
    }
    cacheCharacterAnimatedGlobals(activeCharacterAnimatedGlobals, handle: runtimeAsset.handle)
    fbxGlobalTestPoseGlobals = activeCharacterAnimatedGlobals
}

// ... 省略普通 gizmo 编辑分支 ...

} else if activePreviewEditActive,
          let selectedSkin = activeSelectedSkin,
          let selectedPalette = activeGizmoController.paletteJointMatricesModel {
    activeCharacterAnimatedGlobals = runtimeAnimatedGlobalsFromMeshPalette(
        paletteMesh: selectedPalette,
        sourceSkin: selectedSkin
    )
    cacheCharacterAnimatedGlobals(activeCharacterAnimatedGlobals, handle: activeRuntimeAssetHandle)
    if activePreviewSource == .fbx, let resource = activePreviewMeshResource {
        fbxPoseControllerHydratedMeshResource = resource
    }
    if activePreviewSource == .fbx {
        fbxGlobalTestPoseGlobals = activeCharacterAnimatedGlobals
    }
}
```

### 说明

- `activeCharacterAnimatedGlobals` 现在不再只是当前帧的临时工作态，而是会按 `RuntimeSkeletalAssetHandle` 回写到 `characterAnimatedGlobalsByHandle`。
- 切 mesh 时，runtime 会先取出当前 character 的上一份 pose globals，再对新 mesh 计算 palette，并调用 `restorePoseFromPaletteModel(_:)` 恢复 controller。
- 这样既保留了 `FBX` 每个 mesh 自己的 bind/model space 适配，又把 pose 真源提升到了 character 级。

## 修复后日志验证

### 切 mesh 后的恢复日志

```bash
# 文件路径: FBX 面板日志输出
# 函数: FBX gizmo 拖拽后切换 mesh
# 作用: 修改后同一 character 内切换 mesh 时，会先用 character 级 pose 恢复新 mesh controller，再进入新 mesh 的稳定状态
[FBXPoseSwitchDiag] selected=fbx:A2/2A#0 active=fbx:A2/2A#0 selectedHandle=fbxImport:A2/2A.fbx activeHandle=fbxImport:A2/2A.fbx editActive=true testPose=false ringDrag=false skinJoints=133 globals=count=133 controller{source=imported:fbx:A2/2A#0 skeleton=true lines=true bindTRS=133 palette=133 extraCount=133 nonZero=1 firstJoint=82 firstDeg=37.435505 maxDeg=37.435505}
[FBXPoseSwitchDiag][hydrate] mesh=fbx:A2/2A#4 handle=fbxImport:A2/2A.fbx restored=true globalsCount=133 paletteCount=133 controllerAfter{source=imported:fbx:A2/2A#4 skeleton=true lines=true bindTRS=133 palette=133 extraCount=133 nonZero=1 firstJoint=82 firstDeg=37.435493 maxDeg=37.435493}
[FBXPoseSwitchDiag] selected=fbx:A2/2A#4 active=fbx:A2/2A#4 selectedHandle=fbxImport:A2/2A.fbx activeHandle=fbxImport:A2/2A.fbx editActive=true testPose=false ringDrag=false skinJoints=133 globals=count=133 controller{source=imported:fbx:A2/2A#4 skeleton=true lines=true bindTRS=133 palette=133 extraCount=133 nonZero=1 firstJoint=82 firstDeg=37.435493 maxDeg=37.435493}
```

### 结论

- 修复前：`handle` 不变，但 `controller.source` 变更后 `nonZero=0`，pose cache 丢失。
- 修复后：切换到新 mesh 时先出现 `restored=true` 的 `hydrate` 日志，且新 mesh 状态里的 `nonZero` 仍然保持为 `1`，说明 pose 已经成功延续。

## 编译验证

### 构建命令

```bash
# 文件路径: 工作区根目录
# 函数: xcodebuild build
# 作用: 验证这次 FBX pose 持久化修复没有引入新的 Swift 编译错误
DEVELOPER_DIR="/Applications/Xcode.app/Contents/Developer" xcodebuild -project "GameEngine_Ver_1.xcodeproj" -scheme "GameEngine_Ver_1" -derivedDataPath ".build/DerivedData" build
```

### 关键输出

```bash
# 文件路径: Xcode 构建输出
# 函数: GameEngine_Ver_1 scheme build
# 作用: 本次构建未出现新的 Swift 编译报错，最终仍然阻塞在既有 Metal Toolchain 环境问题
CompileMetalFile /Users/shaun/Library/Mobile Documents/com~apple~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/SharedHost/Rendering/Shaders.metal (in target 'GameEngine_Ver_1' from project 'GameEngine_Ver_1')
error: error: cannot execute tool 'metal' due to missing Metal Toolchain; use: xcodebuild -downloadComponent MetalToolchain

** BUILD FAILED **
```

## 最终结果

- `FBX` 在 `skinned preview = true`、`test pose = false` 的场景下，gizmo 旋转出来的 pose 不再在切换 mesh 时被清空。
- 这次修复不是改日志顺序，也不是只改事件顺序，而是把 `pose` 真源正式提升到了 `character` 级，并在切 mesh 时把同一份 `character pose` 重新恢复到新 mesh 的 controller。
- 之前新增的 `FBXPoseSwitchDiag` 和 `hydrate` 日志已经证明修复有效：同一个 `RuntimeSkeletalAssetHandle` 下，切换 mesh 后 `nonZero` 不再掉回 `0`。
