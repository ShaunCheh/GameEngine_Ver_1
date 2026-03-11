# 20260311_145159_motioneditor_phase4_gizmo_outline_render_owner

## 背景

这次记录只覆盖 `GLB 多mesh角色化计划` 里的 `方案2 Phase4`。

这一环的目标，不是继续给 `FBX` 路径打补丁，而是把 `MotionEditor` runtime 里仍然残留的“两套 render owner”彻底收口成一套：

- 不再把默认 `GLB` 主链路和 `FBX preview` 链路分别拼装成 `RenderFrame`。
- 不再让 `gizmoController` 默认绑定 `.glb(name: "fbx-nier")`，而是绑定当前 `activePreviewSource + activePreviewMeshResource`。
- 让 `outline`、`skeleton overlay`、`rotation arm`、`skinned render`、`gizmo owner` 都基于当前活动 character 的 meshEntries 统一决策。

## 时间戳来源

```bash
# 文件路径: system date
# 函数: shell command
# 作用: 生成本次记录文件名使用的时间戳前缀
date +"%Y%m%d_%H%M%S"
```

执行结果：`20260311_145159`

## 涉及文件

- `GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift`

## 修改 1：补齐 active character 级 helper 与动画真源

### 修改前

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: 属性定义 / currentRuntimeSkeletalAsset(assets:) / currentSelectedImportedPreviewPaletteModel(assets:) / importedAnimatedGlobalsFromMeshPalette(...) / importedPaletteForMesh(...)
// 作用: 修改前 runtime 只有 active anchor，没有 active character meshEntries / active mesh helper，也没有统一的 asset-level animated globals 真源
private var activePreviewSource: MotionEditorToolState.PreviewSource = .glb
private var activePreviewMeshResource: RenderMeshResource? = nil
private var activeCharacterAnchorMeshResource: RenderMeshResource? = nil

private func currentRuntimeSkeletalAsset(assets: AssetManager) -> RuntimeSkeletalAssetFacts? {
    guard let resource = currentActiveCharacterAnchorResource() else { return nil }
    return assets.getOrLoadRuntimeSkeletalAsset(for: resource)
}

private func currentSelectedImportedPreviewPaletteModel(assets: AssetManager) -> [simd_float4x4]? {
    guard let selected = currentSelectedImportedPreviewContext(),
          let globalsAnimated = fbxGlobalTestPoseGlobals else { return nil }
    return importedPaletteForMesh(
        resource: selected.resource,
        assets: assets,
        globalsAnimated: globalsAnimated
    )
}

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

### 修改后

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: 属性定义 / currentRuntimeSkeletalAsset(assets:) / currentActiveCharacterMeshEntries(assets:) / currentActiveMeshEntry(assets:) / activePreview* helpers / runtimeAnimatedGlobalsFromMeshPalette(...) / runtimePaletteForMesh(...)
// 作用: 修改后 runtime 显式维护 active character 的动画 globals，并提供统一的 meshEntries / shading / culling / skinning / gizmo owner helper
private var activePreviewSource: MotionEditorToolState.PreviewSource = .glb
private var activePreviewMeshResource: RenderMeshResource? = nil
private var activeCharacterAnchorMeshResource: RenderMeshResource? = nil
private var activeCharacterAnimatedGlobals: [simd_float4x4]? = nil

private func currentRuntimeSkeletalAsset(assets: AssetManager) -> RuntimeSkeletalAssetFacts? {
    guard let resource = currentActiveCharacterAnchorResource() else { return nil }
    return assets.getOrLoadRuntimeSkeletalAsset(for: resource)
}

private func currentActiveCharacterMeshEntries(assets: AssetManager) -> [RuntimeSkeletalAssetMeshEntry] {
    currentRuntimeSkeletalAsset(assets: assets)?.meshEntries ?? []
}

private func currentActiveMeshEntry(assets: AssetManager) -> RuntimeSkeletalAssetMeshEntry? {
    guard let resource = activePreviewMeshResource else { return nil }
    return currentRuntimeSkeletalAsset(assets: assets)?.meshEntry(for: resource)
}

private func activePreviewUniformScale() -> Float {
    switch activePreviewSource {
    case .glb:
        return 1.0
    case .fbx:
        return fbxPreviewMeshScale
    }
}

private func activePreviewShadingMode() -> MeshShadingMode {
    switch activePreviewSource {
    case .glb:
        return .litLambert
    case .fbx:
        return fbxPreviewMeshShadingMode()
    }
}

private func activePreviewBackfaceCullingEnabled() -> Bool {
    switch activePreviewSource {
    case .glb:
        return true
    case .fbx:
        return fbxPreviewBackfaceCullingEnabled
    }
}

private func activePreviewSkinningEnabled() -> Bool {
    switch activePreviewSource {
    case .glb:
        return true
    case .fbx:
        return fbxPreviewSkinnedEnabled
    }
}

private func activeMeshPoseController() -> MotionEditorSkeletonGizmoController {
    switch activePreviewSource {
    case .glb:
        return gizmoController
    case .fbx:
        return fbxGizmoController
    }
}

private func currentActiveMeshModelMatrix(assets: AssetManager) -> simd_float4x4 {
    let modelGlobal = currentActiveMeshEntry(assets: assets)?.modelGlobal ?? matrix_identity_float4x4
    return modelGlobal * simd_float4x4.scaleUniform(activePreviewUniformScale())
}

private func currentSelectedImportedPreviewPaletteModel(assets: AssetManager) -> [simd_float4x4]? {
    guard let selected = currentSelectedImportedPreviewContext(),
          let globalsAnimated = fbxGlobalTestPoseGlobals else { return nil }
    return runtimePaletteForMesh(
        resource: selected.resource,
        assets: assets,
        globalsAnimated: globalsAnimated
    )
}

private func runtimeAnimatedGlobalsFromMeshPalette(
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

private func runtimePaletteForMesh(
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

### 说明

- `activeCharacterAnimatedGlobals` 把“当前正在编辑的姿态”提升成 asset-level 真源，后续每个 mesh 都从同一个 globals 派生自己的 palette。
- `currentActiveCharacterMeshEntries()` 和 `currentActiveMeshEntry()` 让后续渲染装配不再区分“默认 GLB 主 mesh”和“FBX preview mesh list”。
- `activePreviewShadingMode()`、`activePreviewBackfaceCullingEnabled()`、`activePreviewSkinningEnabled()`、`activeMeshPoseController()` 把 source-specific 的策略判断收口成 helper，避免在渲染主流程里散落 if/else。

## 修改 2：`tick(ctx:)` 不再预热默认 GLB controller，而是按 active preview 选择 gizmo owner

### 修改前

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: tick(ctx:)
// 作用: 修改前 tick 先无条件预热默认 GLB controller，再根据 importedPreviewEditActive 在 FBX / 默认 GLB 两个 gizmo controller 之间切换
_ = gizmoController.ensureSkeletonLoadedIfNeeded(
    assets: ctx.assets,
    resource: .glb(name: defaultCharacterGlbName)
)
_ = gizmoController.ensureSkeletonLinesLoadedIfNeeded(
    assets: ctx.assets,
    resource: .glb(name: defaultCharacterGlbName)
)
gizmoController.ensureEditPoseCaches()
if gizmoController.paletteJointMatricesModel == nil {
    _ = gizmoController.rebuildPalette()
}

let selectedImportedPreviewContext = currentSelectedImportedPreviewContext()
let selectedImportedSkin: RuntimeMeshSkinningFacts? = {
    guard let selected = selectedImportedPreviewContext else { return nil }
    return runtimeMeshSkinning(for: selected.resource, assets: ctx.assets)
}()
let importedPreviewEditActive: Bool = {
    guard activePreviewSource == .fbx,
          fbxPreviewSkinnedEnabled,
          selectedImportedSkin != nil,
          let selected = selectedImportedPreviewContext,
          fbxGizmoController.ensureSkeletonLoadedIfNeeded(
            assets: ctx.assets,
            resource: selected.resource
          ) != nil
    else {
        fbxGizmoController.clearLoadedSkeletonCache()
        return false
    }
    _ = fbxGizmoController.ensureSkeletonLinesLoadedIfNeeded(
        assets: ctx.assets,
        resource: selected.resource
    )
    fbxGizmoController.ensureEditPoseCaches()
    if fbxGizmoController.paletteJointMatricesModel == nil {
        _ = fbxGizmoController.rebuildPalette()
    }
    return true
}()
let activeGizmoController = importedPreviewEditActive ? fbxGizmoController : gizmoController
let activeGizmoModelMatrix = importedPreviewEditActive
    ? (selectedImportedPreviewContext?.modelMatrix ?? matrix_identity_float4x4)
    : matrix_identity_float4x4
fbxGlobalTestPoseGlobals = nil
var importedAnimatedGlobals: [simd_float4x4]? = nil

// ... 省略 FBX test pose 全局骨架计算分支 ...

if let paletteGlobal = fbxGlobalPoseController.paletteJointMatricesModel,
   paletteGlobal.count == globalDbg.inverseBindMatrices.count,
   !paletteGlobal.isEmpty {
    importedAnimatedGlobals = zip(paletteGlobal, globalDbg.inverseBindMatrices).map { palette, invBind in
        palette * simd_inverse(invBind)
    }
    fbxGlobalTestPoseGlobals = importedAnimatedGlobals
}

// ... 省略 joint #1 诊断与 debug line 生成分支 ...

} else if importedPreviewEditActive,
          let selectedSkin = selectedImportedSkin,
          let selectedPalette = fbxGizmoController.paletteJointMatricesModel {
    importedAnimatedGlobals = importedAnimatedGlobalsFromMeshPalette(
        paletteMesh: selectedPalette,
        sourceSkin: selectedSkin
    )
    fbxGlobalTestPoseGlobals = importedAnimatedGlobals
}
```

### 修改后

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: tick(ctx:)
// 作用: 修改后 tick 直接按 active preview 解析当前 gizmo owner，并把编辑后的 palette 统一回写为 active character animated globals
let selectedImportedPreviewContext = currentSelectedImportedPreviewContext()
let selectedImportedSkin: RuntimeMeshSkinningFacts? = {
    guard let selected = selectedImportedPreviewContext else { return nil }
    return runtimeMeshSkinning(for: selected.resource, assets: ctx.assets)
}()
let activeSelectedSkin: RuntimeMeshSkinningFacts? = {
    guard let resource = activePreviewMeshResource else { return nil }
    return runtimeMeshSkinning(for: resource, assets: ctx.assets)
}()
let activeGizmoController = activeMeshPoseController()
let activePreviewEditActive: Bool = {
    guard activePreviewSkinningEnabled(),
          let resource = activePreviewMeshResource,
          activeSelectedSkin != nil,
          activeGizmoController.ensureSkeletonLoadedIfNeeded(
            assets: ctx.assets,
            resource: resource
          ) != nil
    else {
        activeGizmoController.clearLoadedSkeletonCache()
        return false
    }
    _ = activeGizmoController.ensureSkeletonLinesLoadedIfNeeded(
        assets: ctx.assets,
        resource: resource
    )
    activeGizmoController.ensureEditPoseCaches()
    if activeGizmoController.paletteJointMatricesModel == nil {
        _ = activeGizmoController.rebuildPalette()
    }
    return true
}()
let importedPreviewEditActive = (activePreviewSource == .fbx && activePreviewEditActive)
let activeGizmoModelMatrix = currentActiveMeshModelMatrix(assets: ctx.assets)
fbxGlobalTestPoseGlobals = nil
activeCharacterAnimatedGlobals = nil

// ... 省略 FBX test pose 全局骨架计算分支 ...

if let paletteGlobal = fbxGlobalPoseController.paletteJointMatricesModel,
   paletteGlobal.count == globalDbg.inverseBindMatrices.count,
   !paletteGlobal.isEmpty {
    activeCharacterAnimatedGlobals = zip(paletteGlobal, globalDbg.inverseBindMatrices).map { palette, invBind in
        palette * simd_inverse(invBind)
    }
    fbxGlobalTestPoseGlobals = activeCharacterAnimatedGlobals
}

// ... 省略 joint #1 诊断与 debug line 生成分支 ...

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

### 说明

- 默认 `GLB` 的 gizmo controller 预热逻辑被去掉了，不再在每帧开头硬绑定 `.glb(name: defaultCharacterGlbName)`。
- 当前可编辑的 skeleton owner 改成由 `activeMeshPoseController()` 和 `activePreviewMeshResource` 联合决定，`GLB` 和 `FBX` 都走同一套入口。
- `activeCharacterAnimatedGlobals` 成为当前 character 的动画真源；`FBX` 的 `fbxGlobalTestPoseGlobals` 只保留为 `test pose` 诊断与 overlay 的兼容桥接。

## 修改 3：`makeFrame(...)` 从“默认 GLB item + FBX previewItems”改成统一的 active character render items

### 修改前

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: makeFrame(viewportLayout:skeletonStyleMode:assets:)
// 作用: 修改前 RenderFrame 由一个默认 GLB item 和一组 FBX previewItems 拼接而成，outline / skeleton / gizmo 也分别依赖两套 render owner
let item = RenderItem(
    mesh: .glb(name: defaultCharacterGlbName),
    shading: .litLambert,
    modelMatrix: matrix_identity_float4x4,
    backfaceCullingEnabled: true,
    skinningMode: .restPose,
    jointMatricesModel: gizmoController.paletteJointMatricesModel,
    debugDrawAxes: false,
    debugDrawSkeleton: true,
    debugSkeletonStyle: skelStyle,
    debugSkeletonDepthMode: .overlay,
    debugSkeletonPickable: false,
    debugSelectedSkeletonBone: importedPreviewRenderActive ? nil : selectedChild,
    debugSkeletonGizmoJointIndex: importedPreviewRenderActive ? nil : gizmoJoint,
    debugSkeletonGizmoFacingMode: gizmoController.facingMode,
    debugSkeletonGizmoFixedSizeEnabled: gizmoController.fixedSizeEnabled,
    debugSkeletonGizmoFixedDiameterPx: gizmoController.fixedDiameterPx,
    debugSkeletonGizmoFixedWorldRadiusEnabled: gizmoController.fixedWorldRadiusEnabled,
    debugSkeletonGizmoFixedWorldRadius: gizmoController.fixedWorldRadius,
    debugHoveredSkeletonBone: importedPreviewRenderActive ? nil : hoveredChild,
    debugSkeletonBaseColor: baseColor,
    debugSkeletonHoverColor: hoverColor,
    debugSkeletonSelectedColor: selectedColor,
    debugShowSkeletonRotationGizmo: (!importedPreviewRenderActive && selectedChild != nil),
    debugGizmoHotAxis: hotAxis,
    debugGizmoActiveAxis: activeAxis
)

var outline: RenderOutlineRequest? = nil
let previewItems: [RenderItem] = {
    guard !fbxPreviewMeshes.isEmpty else { return [] }

    var items: [RenderItem] = []
    items.reserveCapacity(fbxPreviewMeshes.count)

    for (i, e) in fbxPreviewMeshes.enumerated() {
        let s = simd_float4x4.scaleUniform(fbxPreviewMeshScale)
        let m = e.modelGlobal * s
        let resource = fbxPreviewResource(for: e)
        let importedPreviewSkelStyle = importedPreviewSkeletonStyle()
        if fbxPreviewSelectedMeshResource == resource {
            outline = RenderOutlineRequest(
                mesh: resource,
                modelMatrix: m,
                color: SIMD3<Float>(1, 0, 0),
                thicknessPx: 2
            )
        }

        let palette: [simd_float4x4]? = {
            guard fbxPreviewSkinnedEnabled else { return nil }
            return importedPaletteForMesh(
                resource: resource,
                assets: assets,
                globalsAnimated: fbxGlobalTestPoseGlobals
            )
        }()
        let hasImportedSkinning = runtimeMeshSkinning(for: resource, assets: assets) != nil

        items.append(
            RenderItem(
                mesh: resource,
                shading: fbxPreviewMeshShadingMode(),
                modelMatrix: m,
                backfaceCullingEnabled: fbxPreviewBackfaceCullingEnabled,
                skinningMode: (fbxPreviewSkinnedEnabled && hasImportedSkinning) ? .restPose : .none,
                jointMatricesModel: palette,
                debugDrawAxes: (i == 0),
                debugDrawSkeleton: importedPreviewSkeletonRenderActive && selectedPreviewContext?.index == i,
                debugSkeletonStyle: importedPreviewSkelStyle,
                debugSelectedSkeletonBone: (importedPreviewSkeletonRenderActive && selectedPreviewContext?.index == i) ? selectedChild : nil,
                debugSkeletonGizmoJointIndex: (importedPreviewSkeletonRenderActive && selectedPreviewContext?.index == i) ? gizmoJoint : nil
            )
        )
    }

    return items
}()

let importedSkeletonLinesModel = importedPreviewSourceActive ? runtimeSkeletonLines(assets: assets) : nil
let importedSkeletonRestGlobalsModel = importedPreviewSourceActive ? runtimeSkeletonRestGlobals(assets: assets) : []
let fbxGlobalSkeletonLinesWorld: [RenderLineVertex] = {
    guard importedPreviewSourceActive else { return [] }
    guard let skel = importedSkeletonLinesModel else { return [] }
    let s = fbxPreviewMeshScale
    let posW: [SIMD3<Float>] = skel.jointPositionsModel.map { $0 * s }
    // ... 省略 skeleton world line 组装 ...
    return vtx
}()

let fbxTestPoseAxisHighlightWorld: [RenderLineVertex] = {
    guard importedPreviewSourceActive,
          fbxPreviewSkinnedEnabled,
          fbxPreviewAutoTestPoseEnabled else { return [] }
    guard let skel = importedSkeletonLinesModel else { return [] }
    guard j < importedSkeletonRestGlobalsModel.count else { return [] }
    // ... 省略 axis highlight 计算 ...
    return out
}()

let fbxTestPoseRotationArmWorld: [RenderLineVertex] = {
    guard importedPreviewSourceActive,
          fbxPreviewSkinnedEnabled,
          fbxPreviewAutoTestPoseEnabled else { return [] }
    // ... 省略 rotation arm 计算 ...
    let palette = importedPaletteForMesh(
        resource: resource,
        assets: assets,
        globalsAnimated: fbxGlobalTestPoseGlobals
    ) ?? skin.jointMatricesRestPose
    return out
}()

let skeletonPrimaryWorld = importedPreviewSkeletonRenderActive ? [] : fbxGlobalSkeletonLinesWorld
return RenderFrame(
    camera: cam,
    lighting: lighting,
    items: [item] + previewItems,
    outline: outline,
    debugLineBatches: (skeletonPrimaryWorld.isEmpty && fbxTestPoseAxisHighlightWorld.isEmpty && fbxTestPoseRotationArmWorld.isEmpty)
        ? []
        : [RenderLineBatch(vertices: skeletonPrimaryWorld + fbxTestPoseAxisHighlightWorld + fbxTestPoseRotationArmWorld, depthMode: .overlay)],
    extraPasses: [],
    ui: nil
)
```

### 修改后

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: makeFrame(viewportLayout:skeletonStyleMode:assets:)
// 作用: 修改后 RenderFrame 完全由当前 active character 的 meshEntries[] 生成，outline / skeleton / gizmo / overlay 全部跟随 active mesh
let activeCharacterMeshEntries = currentActiveCharacterMeshEntries(assets: assets)
let activePreviewSkeletonRenderActive: Bool = {
    guard activePreviewSkinningEnabled(),
          let selected = activePreviewMeshResource,
          runtimeMeshSkinning(for: selected, assets: assets) != nil else { return false }
    return true
}()
let activeCharacterRenderActive = !activeCharacterMeshEntries.isEmpty
let selectedChild = selectedChildJointIndex
let hoveredChild = hoveredChildJointIndex
let activeGizmoController = activeMeshPoseController()
let gizmoJoint = selectedChild.map { activeGizmoController.resolveGizmoJointIndex(selectedChild: $0) }

// ... 省略 axis / skeleton style / color 计算 ...

var outline: RenderOutlineRequest? = nil
let activeCharacterItems: [RenderItem] = {
    guard activeCharacterRenderActive else { return [] }

    var items: [RenderItem] = []
    items.reserveCapacity(activeCharacterMeshEntries.count)

    let scale = simd_float4x4.scaleUniform(activePreviewUniformScale())
    let shading = activePreviewShadingMode()
    let backfaceCullingEnabled = activePreviewBackfaceCullingEnabled()
    let skinningEnabled = activePreviewSkinningEnabled()

    for (i, entry) in activeCharacterMeshEntries.enumerated() {
        let resource = entry.meshResource
        let modelMatrix = entry.modelGlobal * scale
        let isSelected = (activePreviewMeshResource == resource)
        if isSelected {
            outline = RenderOutlineRequest(
                mesh: resource,
                modelMatrix: modelMatrix,
                color: SIMD3<Float>(1, 0, 0),
                thicknessPx: 2
            )
        }

        let palette: [simd_float4x4]? = {
            guard skinningEnabled else { return nil }
            return runtimePaletteForMesh(
                resource: resource,
                assets: assets,
                globalsAnimated: activeCharacterAnimatedGlobals
            )
        }()
        let hasSkinning = runtimeMeshSkinning(for: resource, assets: assets) != nil
        let skeletonOnItem = activePreviewSkeletonRenderActive && isSelected

        items.append(
            RenderItem(
                mesh: resource,
                shading: shading,
                modelMatrix: modelMatrix,
                backfaceCullingEnabled: backfaceCullingEnabled,
                skinningMode: (skinningEnabled && hasSkinning) ? .restPose : .none,
                jointMatricesModel: palette,
                debugDrawAxes: (activePreviewSource == .fbx && i == 0),
                debugDrawSkeleton: skeletonOnItem,
                debugSkeletonStyle: activeItemSkeletonStyle,
                debugSelectedSkeletonBone: skeletonOnItem ? selectedChild : nil,
                debugSkeletonGizmoJointIndex: skeletonOnItem ? gizmoJoint : nil,
                debugSkeletonGizmoFacingMode: skeletonOnItem ? activeGizmoController.facingMode : .screen
            )
        )
    }

    return items
}()

let activeSkeletonLinesModel = activeCharacterRenderActive ? runtimeSkeletonLines(assets: assets) : nil
let activeSkeletonRestGlobalsModel = activeCharacterRenderActive ? runtimeSkeletonRestGlobals(assets: assets) : []
let activeCharacterSkeletonLinesWorld: [RenderLineVertex] = {
    guard activeCharacterRenderActive else { return [] }
    guard let skel = activeSkeletonLinesModel else { return [] }
    let s = activePreviewUniformScale()
    let posW: [SIMD3<Float>] = skel.jointPositionsModel.map { $0 * s }
    // ... 省略 skeleton world line 组装 ...
    return vtx
}()

let fbxTestPoseAxisHighlightWorld: [RenderLineVertex] = {
    guard activePreviewSource == .fbx,
          activeCharacterRenderActive,
          fbxPreviewSkinnedEnabled,
          fbxPreviewAutoTestPoseEnabled else { return [] }
    guard let skel = activeSkeletonLinesModel else { return [] }
    guard j < activeSkeletonRestGlobalsModel.count else { return [] }
    // ... 省略 axis highlight 计算 ...
    return out
}()

let fbxTestPoseRotationArmWorld: [RenderLineVertex] = {
    guard activePreviewSource == .fbx,
          activeCharacterRenderActive,
          fbxPreviewSkinnedEnabled,
          fbxPreviewAutoTestPoseEnabled else { return [] }
    // ... 省略 rotation arm 计算 ...
    let palette = runtimePaletteForMesh(
        resource: resource,
        assets: assets,
        globalsAnimated: fbxGlobalTestPoseGlobals
    ) ?? skin.jointMatricesRestPose
    return out
}()

let skeletonPrimaryWorld = activePreviewSkeletonRenderActive ? [] : activeCharacterSkeletonLinesWorld
return RenderFrame(
    camera: cam,
    lighting: lighting,
    items: activeCharacterItems,
    outline: outline,
    debugLineBatches: (skeletonPrimaryWorld.isEmpty && fbxTestPoseAxisHighlightWorld.isEmpty && fbxTestPoseRotationArmWorld.isEmpty)
        ? []
        : [RenderLineBatch(vertices: skeletonPrimaryWorld + fbxTestPoseAxisHighlightWorld + fbxTestPoseRotationArmWorld, depthMode: .overlay)],
    extraPasses: [],
    ui: nil
)
```

### 说明

- 默认 `.glb(name: defaultCharacterGlbName)` 那个单独的 `RenderItem` 被移除了，`RenderFrame.items` 现在完全来自当前活动角色的 `meshEntries[]`。
- `outline` 改成只跟当前 `activePreviewMeshResource` 绑定，因此切源时不会继续沿用上一个 source 的 owner。
- `skeleton overlay`、`rotation gizmo`、`rotation arm`、`axis highlight` 的 gating 也跟着统一：`FBX` 的 test pose 诊断只在 `activePreviewSource == .fbx` 时工作，普通骨架渲染则基于当前活动角色统一出图。

## 验证

### 代码诊断

本次改动后，`ReadLints` 对 `MotionEditorPhase1Runtime.swift` 未报告新增问题。

### 构建命令

```bash
# 文件路径: 工作区根目录
# 函数: xcodebuild build
# 作用: 验证本次 Phase4 没有引入新的 Swift 编译错误
DEVELOPER_DIR="/Applications/Xcode.app/Contents/Developer" xcodebuild -project "GameEngine_Ver_1.xcodeproj" -scheme "GameEngine_Ver_1" -derivedDataPath ".build/DerivedData" build
```

### 实际输出

```bash
# 文件路径: Xcode 构建输出
# 函数: GameEngine_Ver_1 scheme build
# 作用: 本次构建未出现新的 Swift 编译报错，最终仍阻塞在既有 Metal Toolchain 环境问题
CompileMetalFile /Users/shaun/Library/Mobile Documents/com~apple~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/SharedHost/Rendering/Shaders.metal (in target 'GameEngine_Ver_1' from project 'GameEngine_Ver_1')
/Users/shaun/Library/Mobile Documents/com~apple~CloudDocs/Develop/GameEngine_Ver_1/.build/DerivedData/Build/Intermediates.noindex/GameEngine_Ver_1.build/Debug/GameEngine_Ver_1.build/Metal/Shaders.dia:1:1: warning: Could not read serialized diagnostics file: error("Failed to open diagnostics file") (in target 'GameEngine_Ver_1' from project 'GameEngine_Ver_1')
error: error: cannot execute tool 'metal' due to missing Metal Toolchain; use: xcodebuild -downloadComponent MetalToolchain

** BUILD FAILED **
```

## 最终结果

- `MotionEditorPhase1Runtime` 现在已经不再依赖“默认 GLB 主 item + FBX previewItems”这种双路径渲染结构。
- `gizmo owner`、`outline`、`skeleton overlay`、`rotation gizmo`、`skinned render` 已经统一收口到 `activePreviewSource + activePreviewMeshResource + RuntimeSkeletalAssetFacts.meshEntries[]`。
- `GLB` 和 `FBX` 都可以通过同一套 runtime skeletal asset 规则生成当前 frame；source 差异现在主要只剩导入方式和 `FBX test pose` 的专项诊断逻辑。
- 当前命令行构建剩余阻塞项仍然只是环境问题：`Metal Toolchain` 缺失。
