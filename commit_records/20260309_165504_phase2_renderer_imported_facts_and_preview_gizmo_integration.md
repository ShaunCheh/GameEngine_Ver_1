# 20260309_165504_phase2_renderer_imported_facts_and_preview_gizmo_integration

## 概要

本次记录覆盖 `Phase 2` 的两步实施：

- 第一步：让 `Renderer` 能消费 imported FBX 的 skeleton/skinning facts，并让 preview mesh 走 `.restPose` skinning
- 第二步：把 imported FBX preview 的骨架显示与 gizmo 交互切到 `fbxGizmoController + 选中 mesh modelMatrix`

本次改动的目标是：

- imported FBX 不再只能靠 runtime 私有 debug line 勉强显示骨架
- imported FBX preview mesh 能复用 renderer 的 skeleton debug / rest-pose skinning 入口
- imported FBX 的当前选中 preview mesh 能使用独立 gizmo controller 做骨骼编辑，不再和 `fbx-nier.glb` 那套 controller 串线

本次**没有**进入以下范围：

- 删除 runtime 的旧 `ByTempName` 缓存
- 把 imported preview 的骨骼拾取切到 renderer 的 `debugSkeletonPickable`
- 统一 `GameApp`
- 动画、node graph、ragdoll

## 修改文件

- `GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift`
- `GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift`

---

## 第一部分：让 `Renderer` 能消费 imported facts

### 修改前

修改前，`Renderer` 的骨架入口只认 `.glb`，对 imported FBX mesh 没有 skeleton debug / rest-pose fallback 支持。

```swift
// File: GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift
// Functions: getOrLoadSkeletonDebugData / getOrLoadRestPoseJointMatrices
// 功能说明：修改前 skeleton debug 与 rest-pose 只支持 .glb 资源
private func getOrLoadSkeletonDebugData(_ resource: RenderMeshResource) -> GltfSkeletonDebugLoader.SkeletonDebugData? {
    guard case .glb(let name) = resource else { return nil }
    return assets.getOrLoadSkeletonDebugData(resourceName: name)
}

private func getOrLoadRestPoseJointMatrices(_ resource: RenderMeshResource) -> [simd_float4x4] {
    if let dbg = getOrLoadSkeletonDebugData(resource) { return dbg.jointMatricesRestPose }
    guard case .glb(let name) = resource else { return [matrix_identity_float4x4] }
    if let skin = assets.getOrLoadSkinningData(resourceName: name) { return skin.jointMatricesRestPose }
    return Array(repeating: matrix_identity_float4x4, count: Self.maxSkinJoints)
}
```

### 修改后

新增了 `makeImportedSkeletonDebugData(_:)`，会从 imported per-mesh skinning facts 动态构造 `GltfSkeletonDebugLoader.SkeletonDebugData`，并优先用于 imported FBX。

```swift
// File: GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift
// Functions: makeImportedSkeletonDebugData / getOrLoadSkeletonDebugData / getOrLoadRestPoseJointMatrices
// 功能说明：为 imported FBX mesh 提供 renderer 可直接消费的 skeleton debug 与 rest-pose skinning 数据
private func makeImportedSkeletonDebugData(_ resource: RenderMeshResource) -> GltfSkeletonDebugLoader.SkeletonDebugData? {
    guard let imported = assets.getImportedMeshSkinningFacts(for: resource) else { return nil }
    let skin = imported.skinning
    let jointCount = skin.jointParents.count
    guard jointCount > 0,
          skin.jointBindGlobalsModel.count == jointCount,
          skin.inverseBindMatrices.count == jointCount,
          skin.jointMatricesRestPose.count == jointCount
    else {
        return nil
    }

    let bindPos: [SIMD3<Float>] = skin.jointBindGlobalsModel.map { m in
        SIMD3<Float>(m.columns.3.x, m.columns.3.y, m.columns.3.z)
    }

    return GltfSkeletonDebugLoader.SkeletonDebugData(
        // Imported FBX skinning already uses joint-array ordering, so a synthetic 0..<N mapping is sufficient here.
        jointNodes: Array(0..<jointCount),
        jointParents: skin.jointParents,
        jointBindPositionsModel: bindPos,
        jointBindGlobalsModel: skin.jointBindGlobalsModel,
        inverseBindMatrices: skin.inverseBindMatrices,
        jointMatricesRestPose: skin.jointMatricesRestPose
    )
}

private func getOrLoadSkeletonDebugData(_ resource: RenderMeshResource) -> GltfSkeletonDebugLoader.SkeletonDebugData? {
    if let imported = makeImportedSkeletonDebugData(resource) { return imported }
    guard case .glb(let name) = resource else { return nil }
    return assets.getOrLoadSkeletonDebugData(resourceName: name)
}

private func getOrLoadRestPoseJointMatrices(_ resource: RenderMeshResource) -> [simd_float4x4] {
    if let imported = assets.getImportedMeshSkinningFacts(for: resource) {
        return imported.skinning.jointMatricesRestPose
    }
    if let dbg = getOrLoadSkeletonDebugData(resource) { return dbg.jointMatricesRestPose }
    guard case .glb(let name) = resource else { return [matrix_identity_float4x4] }
    if let skin = assets.getOrLoadSkinningData(resourceName: name) { return skin.jointMatricesRestPose }
    return Array(repeating: matrix_identity_float4x4, count: Self.maxSkinJoints)
}
```

### 设计说明

这里没有新造一套 renderer 专用 skeleton 类型，而是直接把 imported per-mesh skinning facts 适配成现有 `GltfSkeletonDebugLoader.SkeletonDebugData`。

这样做的好处是：

- 复用 renderer 已有骨架绘制与 palette 逻辑
- 避免同时维护两套 skeleton debug 数据格式
- imported FBX 和 `.glb` 在 renderer 的消费侧开始收敛

---

## 第二部分：让 imported preview mesh 走 `.restPose` skinning

### 修改前

修改前，FBX preview item 即使有 skinning 数据，也默认仍然是 `skinningMode: .none`；只有选中的 mesh 才会临时塞显式 `jointMatricesModel`。

```swift
// File: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Function: makeFrame
// 功能说明：修改前 imported preview mesh 不走 renderer 的 rest-pose skinning 主路径
let palette: [simd_float4x4]? = {
    guard fbxPreviewSkinnedEnabled else { return nil }
    guard let sel = fbxPreviewSelectedMeshIndex, sel == i else { return nil }
    guard let skin = fbxPreviewSkinByTempName[e.name] else { return nil }
    if fbxPreviewAutoTestPoseEnabled {
        if fbxSelectedTestPoseTempName == e.name {
            return fbxSelectedTestPosePaletteModel ?? skin.jointMatricesRestPose
        }
        return skin.jointMatricesRestPose
    }
    return skin.jointMatricesRestPose
}()

RenderItem(
    mesh: .fbxTemp(name: e.name),
    shading: fbxPreviewMeshShadingMode(),
    modelMatrix: m,
    backfaceCullingEnabled: fbxPreviewBackfaceCullingEnabled,
    skinningMode: .none,
    jointMatricesModel: palette,
    debugDrawSkeleton: false,
    // ...
)
```

### 修改后

现在只要 preview mesh 有 skinning facts，并且 `fbxPreviewSkinnedEnabled` 打开，就会走 `.restPose` skinning；显式 `palette` 只保留给选中 mesh 做 test pose / gizmo 覆盖。

```swift
// File: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Function: makeFrame
// 功能说明：让 imported preview mesh 在 skinned 开关打开时统一走 rest-pose skinning，选中 mesh 可继续覆盖 palette
let palette: [simd_float4x4]? = {
    guard fbxPreviewSkinnedEnabled else { return nil }
    guard let sel = fbxPreviewSelectedMeshIndex, sel == i else { return nil }
    guard let skin = fbxPreviewSkinByTempName[e.name] else { return nil }
    if fbxPreviewAutoTestPoseEnabled {
        if fbxSelectedTestPoseTempName == e.name {
            return fbxSelectedTestPosePaletteModel ?? skin.jointMatricesRestPose
        }
        return skin.jointMatricesRestPose
    }
    return skin.jointMatricesRestPose
}()

RenderItem(
    mesh: .fbxTemp(name: e.name),
    shading: fbxPreviewMeshShadingMode(),
    modelMatrix: m,
    backfaceCullingEnabled: fbxPreviewBackfaceCullingEnabled,
    skinningMode: (fbxPreviewSkinnedEnabled && fbxPreviewSkinByTempName[e.name] != nil) ? .restPose : .none,
    jointMatricesModel: palette,
    debugDrawSkeleton: false,
    // ...
)
```

### 行为变化说明

这一步之后：

- imported FBX mesh 已经能进入 renderer 的 skinned pipeline
- 没有显式 `palette` 时，也能靠 imported facts 提供的 `jointMatricesRestPose` 做静止贴骨
- 选中 mesh 的 test pose 仍然可以覆盖 rest pose，不影响现有调试逻辑

---

## 第三部分：把 imported preview 的 gizmo 交互切到独立 controller

### 修改前

修改前，`tick()` 的交互路径始终使用 `gizmoController`，并且 `modelMatrix` 一直传 `matrix_identity_float4x4`。这意味着：

- 交互默认绑定的是 `fbx-nier.glb` 那套 skeleton
- imported preview mesh 的 `modelGlobal * scale` 没有进入 gizmo 计算
- imported preview 的骨骼编辑与原 controller 存在语义串线风险

```swift
// File: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Function: tick
// 功能说明：修改前交互总是走 gizmoController，并假定 modelMatrix 为 identity
_ = gizmoController.ensureSkeletonLoadedIfNeeded(assets: ctx.assets, resourceName: "fbx-nier")
_ = gizmoController.ensureSkeletonLinesLoadedIfNeeded(assets: ctx.assets, resourceName: "fbx-nier")
gizmoController.ensureEditPoseCaches()
if gizmoController.paletteJointMatricesModel == nil {
    _ = gizmoController.rebuildPalette()
}
```

### 修改后

新增了 imported preview 专用辅助函数，并在 `tick()` 中动态选择当前活跃控制器：

- `gizmoController`
- 或 `fbxGizmoController`

同时把当前选中 preview mesh 的 `modelMatrix` 带进所有 gizmo 几何计算。

```swift
// File: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Functions: importedSkeletonDebugData / currentSelectedFbxPreviewContext / tick
// 功能说明：为 imported preview 构建可编辑 skeleton debug 数据，并按当前上下文切换到 fbxGizmoController
private func importedSkeletonDebugData(
    from skin: FBXSkinningExtractor.SkinningData
) -> GltfSkeletonDebugLoader.SkeletonDebugData? {
    let jointCount = skin.jointParents.count
    guard jointCount > 0,
          skin.jointBindGlobalsModel.count == jointCount,
          skin.inverseBindMatrices.count == jointCount,
          skin.jointMatricesRestPose.count == jointCount else {
        return nil
    }
    let bindPos: [SIMD3<Float>] = skin.jointBindGlobalsModel.map { m in
        SIMD3<Float>(m.columns.3.x, m.columns.3.y, m.columns.3.z)
    }
    return GltfSkeletonDebugLoader.SkeletonDebugData(
        jointNodes: Array(0..<jointCount),
        jointParents: skin.jointParents,
        jointBindPositionsModel: bindPos,
        jointBindGlobalsModel: skin.jointBindGlobalsModel,
        inverseBindMatrices: skin.inverseBindMatrices,
        jointMatricesRestPose: skin.jointMatricesRestPose
    )
}

private func currentSelectedFbxPreviewContext() -> (index: Int, entry: FbxPreviewMeshEntry, resource: RenderMeshResource, modelMatrix: simd_float4x4)? {
    guard let idx = fbxPreviewSelectedMeshIndex, idx >= 0, idx < fbxPreviewMeshes.count else { return nil }
    let entry = fbxPreviewMeshes[idx]
    let resource: RenderMeshResource = .fbxTemp(name: entry.name)
    let modelMatrix = entry.modelGlobal * simd_float4x4.scaleUniform(fbxPreviewMeshScale)
    return (idx, entry, resource, modelMatrix)
}
```

交互侧的核心切换如下：

```swift
// File: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Function: tick
// 功能说明：根据当前是否在 imported preview 编辑模式，动态选择 active gizmo controller 与 active modelMatrix
let selectedFbxPreviewContext = currentSelectedFbxPreviewContext()
let importedPreviewEditActive: Bool = {
    guard fbxPreviewSkinnedEnabled,
          let selected = selectedFbxPreviewContext,
          let imported = ctx.assets.getImportedMeshSkinningFacts(for: selected.resource),
          let skel = importedSkeletonDebugData(from: imported.skinning)
    else {
        fbxGizmoController.setInjectedSkeletonDebugData(nil, lines: nil)
        return false
    }
    fbxGizmoController.setInjectedSkeletonDebugData(skel, lines: nil)
    fbxGizmoController.ensureEditPoseCaches()
    if fbxGizmoController.paletteJointMatricesModel == nil {
        _ = fbxGizmoController.rebuildPalette()
    }
    return true
}()
let activeGizmoController = importedPreviewEditActive ? fbxGizmoController : gizmoController
let activeGizmoModelMatrix = selectedFbxPreviewContext?.modelMatrix ?? matrix_identity_float4x4
```

### 行为变化说明

这一步之后，imported preview 的交互链不再默认绑在 `fbx-nier.glb` 那套 controller 上，而是：

- 当前在 imported preview 编辑模式时：
  - 使用 `fbxGizmoController`
  - 使用当前选中 mesh 的 `modelGlobal * scale`
- 当前不在 imported preview 编辑模式时：
  - 继续使用原 `gizmoController`
  - 继续使用原有 `fbx-nier.glb` 路径

这样做避免了两条编辑链路互相污染。

---

## 第四部分：让 selected preview item 真正走 renderer 的 skeleton debug / gizmo 显示

### 修改前

修改前，preview item 统一是：

- `debugDrawSkeleton: false`
- `debugSelectedSkeletonBone: nil`
- `debugSkeletonGizmoJointIndex: nil`

也就是说 imported preview mesh 即使已经有 skinning，也并没有正式接到 renderer 自带的 skeleton debug/gizmo 绘制路径。

```swift
// File: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Function: makeFrame
// 功能说明：修改前 imported preview item 不参与 renderer 自带 skeleton debug / gizmo 绘制
RenderItem(
    mesh: .fbxTemp(name: e.name),
    shading: fbxPreviewMeshShadingMode(),
    modelMatrix: m,
    backfaceCullingEnabled: fbxPreviewBackfaceCullingEnabled,
    skinningMode: (fbxPreviewSkinnedEnabled && fbxPreviewSkinByTempName[e.name] != nil) ? .restPose : .none,
    jointMatricesModel: palette,
    debugDrawAxes: (i == 0),
    debugDrawSkeleton: false,
    debugSkeletonDepthMode: .overlay,
    debugSkeletonPickable: false,
    debugSelectedSkeletonBone: nil,
    debugSkeletonGizmoJointIndex: nil,
    // ...
)
```

### 修改后

现在，当前选中的 imported preview mesh 会挂上：

- `debugDrawSkeleton`
- `debugSelectedSkeletonBone`
- `debugSkeletonGizmoJointIndex`
- `debugHoveredSkeletonBone`
- `debugShowSkeletonRotationGizmo`

并且会用 `fbxGizmoController` 的 facing / fixed-size 配置。

```swift
// File: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Function: makeFrame
// 功能说明：让当前选中的 imported preview mesh 正式接入 renderer 的 skeleton debug / gizmo 显示
let selectedPreviewContext = currentSelectedFbxPreviewContext()
let importedPreviewRenderActive: Bool = {
    guard fbxPreviewSkinnedEnabled,
          let selected = selectedPreviewContext,
          fbxPreviewSkinByTempName[selected.entry.name] != nil else { return false }
    return true
}()
let selectedChild = selectedChildJointIndex
let hoveredChild = hoveredChildJointIndex
let gizmoOwnerController = importedPreviewRenderActive ? fbxGizmoController : gizmoController
let gizmoJoint = selectedChild.map { gizmoOwnerController.resolveGizmoJointIndex(selectedChild: $0) }

RenderItem(
    mesh: .fbxTemp(name: e.name),
    shading: fbxPreviewMeshShadingMode(),
    modelMatrix: m,
    backfaceCullingEnabled: fbxPreviewBackfaceCullingEnabled,
    skinningMode: (fbxPreviewSkinnedEnabled && fbxPreviewSkinByTempName[e.name] != nil) ? .restPose : .none,
    jointMatricesModel: palette,
    debugDrawAxes: (i == 0),
    debugDrawSkeleton: importedPreviewRenderActive && selectedPreviewContext?.index == i,
    debugSkeletonStyle: skelStyle,
    debugSkeletonDepthMode: .overlay,
    debugSkeletonPickable: false,
    debugSelectedSkeletonBone: (importedPreviewRenderActive && selectedPreviewContext?.index == i) ? selectedChild : nil,
    debugSkeletonGizmoJointIndex: (importedPreviewRenderActive && selectedPreviewContext?.index == i) ? gizmoJoint : nil,
    debugSkeletonGizmoFacingMode: (importedPreviewRenderActive && selectedPreviewContext?.index == i) ? fbxGizmoController.facingMode : .screen,
    debugSkeletonGizmoFixedSizeEnabled: (importedPreviewRenderActive && selectedPreviewContext?.index == i) ? fbxGizmoController.fixedSizeEnabled : false,
    debugSkeletonGizmoFixedDiameterPx: (importedPreviewRenderActive && selectedPreviewContext?.index == i) ? fbxGizmoController.fixedDiameterPx : 160,
    debugHoveredSkeletonBone: (importedPreviewRenderActive && selectedPreviewContext?.index == i) ? hoveredChild : nil,
    debugShowSkeletonRotationGizmo: importedPreviewRenderActive && selectedPreviewContext?.index == i && (selectedChild != nil),
    debugGizmoHotAxis: (importedPreviewRenderActive && selectedPreviewContext?.index == i) ? hotAxis : nil,
    debugGizmoActiveAxis: (importedPreviewRenderActive && selectedPreviewContext?.index == i) ? activeAxis : nil
)
```

### 同步调整

为了避免 imported preview 与旧全局 skeleton debug line 重复显示，这里还对主调试线做了收口：

```swift
// File: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Function: makeFrame
// 功能说明：当 imported preview 已正式走 renderer skeleton debug 时，抑制旧的全局线段兜底显示
let skeletonPrimaryWorld = importedPreviewRenderActive ? [] : fbxGlobalSkeletonLinesWorld
```

---

## 本次结果

经过 `Phase 2` 这两步后，当前状态变成：

- imported FBX 已能通过 renderer 的 imported facts 路径获得：
  - skeleton debug data
  - rest-pose joint matrices
- imported preview mesh 已统一走 skinned pipeline 的 rest pose
- 当前选中的 imported preview mesh 已开始走 renderer 的 skeleton debug / gizmo 显示路径
- imported preview 的交互链已切到 `fbxGizmoController + 当前 mesh modelMatrix`

## 仍然保留的边界

本次仍然保留了这些过渡状态：

- runtime 内的 `ByTempName` 缓存仍在
- imported preview 骨骼拾取仍然走 `cpuPickJointIndexDetailed(...)`
- `debugSkeletonPickable` 仍未打开
- `GameApp` 仍未参与

这意味着当前 `Phase 2` 是“导入 facts 已进入 renderer 和 gizmo 主链”，但还没有做最后的缓存收敛与 pick backend 统一。

## 后续建议

下一步进入 `Phase 3` 时，重点应该放在：

- 收敛 `MotionEditorPhase1Runtime` 的私有 `ByTempName` 缓存
- 让 imported facts 成为主真源
- 再决定是否把 imported preview 的拾取切到 renderer 的 `debugSkeletonPickable` 路径
