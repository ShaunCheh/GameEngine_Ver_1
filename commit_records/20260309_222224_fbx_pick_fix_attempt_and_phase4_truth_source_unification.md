# 20260309_222224_fbx_pick_fix_attempt_and_phase4_truth_source_unification

## 背景

这次记录覆盖“上一次整理总结之后”的两段连续修改：

- 第一段：发现 imported `FBX` 在开启 `skinned preview` 后骨骼无法点击选中，先做了一次 `picking style` 对齐尝试
- 第二段：继续排查后，确认根因不是单纯 `picking style`，而是 `Renderer` / `GizmoController` 在 imported `FBX` 上吃的不是同一份 skeleton 真源，于是继续做 `Phase 4` 真源统一修复

本轮涉及文件：

- `GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift`
- `GameEngine_Ver_1/SharedHost/Assets/AssetManager.swift`
- `GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift`
- `GameEngine_Ver_1/MotionEditorApp/Runtime/SkeletonEditing/MotionEditorSkeletonGizmoController.swift`

## 时间戳来源

```bash
# 当前时间戳
date +"%Y%m%d_%H%M%S"
```

```text
20260309_222224
```

## 1. 第一次修复尝试：先把 imported `FBX` 的 picking style 对齐到当前渲染骨架样式

### 修改前

在 `MotionEditorPhase1Runtime.tick(ctx:)` 里，hover / click 骨骼时使用的 `pickStyle` 仍然是根据 UI 模式现拼的 `.rods3D` 或 `.rods3DJointSpheres`。

但 imported `FBX` 实际渲染骨架已经是 `importedPreviewSkeletonStyle()`，也就是 `.rods3DJointSpheresFixedWorld(...)`。

这意味着第一眼看到的问题是：

- 渲染骨架粗细：固定世界半径
- CPU picking 样式：模型空间半径

两者不一致。

```swift
// GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: tick(ctx:)
// 修改前: hover 骨骼时的 pickStyle 仍按工具面板样式现拼，没有复用 imported FBX 实际渲染样式
let pickStyle: RenderDebugSkeletonStyle = {
    switch ctx.tools.getSkeletonStyleMode() {
    case .legacyGreenRods:
        return .rods3D(radiusModel: 0.03, sides: 10, capped: true)
    case .whiteRodsWithSpheres:
        return .rods3DJointSpheres(
            rodRadiusModel: 0.012,
            rodSides: 10,
            sphereRadiusScale: 1.2,
            sphereSlices: 10,
            sphereStacks: 8
        )
    }
}()
```

```swift
// GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: tick(ctx:)
// 修改前: click 选骨骼时同样重复现拼一份 pickStyle
let pickStyle: RenderDebugSkeletonStyle = {
    switch ctx.tools.getSkeletonStyleMode() {
    case .legacyGreenRods:
        return .rods3D(radiusModel: 0.03, sides: 10, capped: true)
    case .whiteRodsWithSpheres:
        return .rods3DJointSpheres(
            rodRadiusModel: 0.012,
            rodSides: 10,
            sphereRadiusScale: 1.2,
            sphereSlices: 10,
            sphereStacks: 8
        )
    }
}()
```

### 修改后

先新增了 `skeletonPickStyle(...)` helper：

- imported `FBX` 的 `skinned preview` 路径直接复用 `importedPreviewSkeletonStyle()`
- 其他旧路径仍保持原来的 `.legacyGreenRods / .whiteRodsWithSpheres`

这一步的目的，是先把 imported `FBX` 的“显示骨架样式”和“CPU picking 样式”统一到同一套 `RenderDebugSkeletonStyle`。

```swift
// GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: skeletonPickStyle(...)
// 修改后: imported FBX 的 picking style 直接复用 importedPreviewSkeletonStyle()
private func skeletonPickStyle(
    skeletonStyleMode: MotionEditorToolState.SkeletonStyleMode,
    importedPreviewActive: Bool
) -> RenderDebugSkeletonStyle {
    if importedPreviewActive {
        return importedPreviewSkeletonStyle()
    }
    switch skeletonStyleMode {
    case .legacyGreenRods:
        return .rods3D(radiusModel: 0.03, sides: 10, capped: true)
    case .whiteRodsWithSpheres:
        return .rods3DJointSpheres(
            rodRadiusModel: 0.012,
            rodSides: 10,
            sphereRadiusScale: 1.2,
            sphereSlices: 10,
            sphereStacks: 8
        )
    }
}
```

```swift
// GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: tick(ctx:)
// 修改后: hover / click 两处都改为统一走 skeletonPickStyle(...)
let pickStyle = skeletonPickStyle(
    skeletonStyleMode: ctx.tools.getSkeletonStyleMode(),
    importedPreviewActive: importedPreviewEditActive
)
```

### 这一步为什么还不够

后续运行日志表明，这次尝试并没有真正恢复 imported `FBX` 的 hover / click。

原因不是“样式仍未对齐”，而是更深一层的真源问题：

- `GizmoController` 在 imported `FBX` 上读取的是 `ImportedSkeletonAssetFacts.skeletonDebug`
- `Renderer` 在 imported `FBX` 上读取的却是每个 mesh 的 `ImportedMeshSkinningFacts.skinning` 再现场拼一份 skeleton debug

也就是说，这一步虽然统一了“样式枚举”，但没有统一“骨架事实来源”，所以仍会出现：

- 屏幕上看到的是一套骨架
- CPU picking / gizmo 打的是另一套空间

## 2. 真正根因：`Renderer` 与 `GizmoController` 在 imported `FBX` 上吃了两份不同的 skeleton 真源

### 修改前

`GizmoController` 在 `Phase 4` 之后，已经优先读 imported asset 的 skeleton facts。

但 `Renderer` 仍然沿用旧逻辑：对 `.fbxTemp(name:)` 先拿 per-mesh `ImportedMeshSkinningFacts.skinning`，再拼一份 `SkeletonDebugData`。

这会导致 imported `FBX` 在显示、hover、click、gizmo 锚点之间出现空间分叉。

```swift
// GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift
// 函数: makeImportedSkeletonDebugData(...)
// 修改前: Renderer 对 imported FBX 继续使用 per-mesh skinning 临时合成 skeleton debug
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
        jointNodes: Array(0..<jointCount),
        jointParents: skin.jointParents,
        jointBindPositionsModel: bindPos,
        jointBindGlobalsModel: skin.jointBindGlobalsModel,
        inverseBindMatrices: skin.inverseBindMatrices,
        jointMatricesRestPose: skin.jointMatricesRestPose
    )
}
```

```swift
// GameEngine_Ver_1/MotionEditorApp/Runtime/SkeletonEditing/MotionEditorSkeletonGizmoController.swift
// 函数: ensureSkeletonLoadedIfNeeded(...), ensureSkeletonLinesLoadedIfNeeded(...)
// 修改前: GizmoController 读 imported asset 级 skeleton facts，并按 asset handle 缓存
if let handle = assets.getImportedSkeletonAssetHandle(for: resource),
   let imported = assets.getImportedSkeletonDebugFacts(handle: handle) {
    updateSkeletonSourceIfNeeded(.imported(handle))
    if cachedSkeleton == nil {
        cachedSkeleton = imported
    }
    if cachedSkeletonLines == nil {
        cachedSkeletonLines = skeletonLines(from: imported)
    }
    return cachedSkeleton
}
```

## 3. `Phase 4` 真源统一方案：在 `AssetManager` 增加共享适配入口

### 修改后

没有直接让 `Renderer` 无脑吃 `ImportedSkeletonAssetFacts.skeletonDebug`，因为那份数据当前是资产级骨架。

真正的修法是：

- 先在 `AssetManager` 新增一个共享 helper
- 输入：`ImportedSkeletonAssetFacts.skeletonDebug` + 当前 mesh 的 `ImportedMeshSkinningFacts.skinning`
- 输出：转换到当前 mesh 可直接消费的 `SkeletonDebugData`

核心转换点是：

- 资产级 `jointBindGlobalsModel`
- 通过当前 mesh 的 `meshInvBindGlobal`
- 投影到该 mesh 的 MODEL 空间

这样 `Renderer` 和 `GizmoController` 都能吃同一份“适配后”的 skeleton facts。

```swift
// GameEngine_Ver_1/SharedHost/Assets/AssetManager.swift
// 函数: getImportedSkeletonDebugFactsAdaptedToMesh(...)
// 修改后: 统一把 asset-level skeletonDebug 适配成当前 mesh 可消费的 skeleton debug
func getImportedSkeletonDebugFactsAdaptedToMesh(for meshResource: RenderMeshResource) -> ImportedSkeletonDebugFacts? {
    guard let handle = importedSkeletonAssetHandleByMeshResource[meshResource],
          let asset = importedSkeletonAssets[handle],
          let skinFacts = asset.skinningFacts(for: meshResource) else { return nil }

    let skeleton = asset.skeletonDebug
    let skin = skinFacts.skinning
    let jointCount = skeleton.jointParents.count
    guard jointCount > 0,
          skeleton.jointBindGlobalsModel.count == jointCount,
          skin.jointParents.count == jointCount,
          skin.inverseBindMatrices.count == jointCount,
          skin.jointMatricesRestPose.count == jointCount else {
        return nil
    }

    let jointBindGlobalsModel: [simd_float4x4] = skeleton.jointBindGlobalsModel.map { bindGlobal in
        skin.meshInvBindGlobal * bindGlobal
    }
    let jointBindPositionsModel: [SIMD3<Float>] = jointBindGlobalsModel.map { m in
        SIMD3<Float>(m.columns.3.x, m.columns.3.y, m.columns.3.z)
    }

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

## 4. `Renderer` 改成复用共享适配结果，不再保留第二份 imported 真源

### 修改前

`Renderer` 的 imported skeleton 和 rest pose 两个入口，都是自己继续吃 per-mesh skinning。

```swift
// GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift
// 函数: getOrLoadRestPoseJointMatrices(...)
// 修改前: rest pose 也优先吃 per-mesh skinning 的 jointMatricesRestPose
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

### 修改后

`Renderer` 现在改成统一复用 `AssetManager.getImportedSkeletonDebugFactsAdaptedToMesh(for:)`：

- `makeImportedSkeletonDebugData(_:)` 直接转发到共享 helper
- `getOrLoadRestPoseJointMatrices(_:)` 也先从同一份 adapted skeleton facts 里取 `jointMatricesRestPose`

这样 imported `FBX` 的显示骨架、solid rods、gizmo overlay、rest pose 入口就不再偷偷走第二套真源。

```swift
// GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift
// 函数: makeImportedSkeletonDebugData(...), getOrLoadRestPoseJointMatrices(...)
// 修改后: Renderer imported skeleton / rest pose 全部收口到共享适配结果
private func makeImportedSkeletonDebugData(_ resource: RenderMeshResource) -> GltfSkeletonDebugLoader.SkeletonDebugData? {
    assets.getImportedSkeletonDebugFactsAdaptedToMesh(for: resource)
}

private func getOrLoadRestPoseJointMatrices(_ resource: RenderMeshResource) -> [simd_float4x4] {
    if let dbg = getOrLoadSkeletonDebugData(resource) { return dbg.jointMatricesRestPose }
    guard case .glb(let name) = resource else { return [matrix_identity_float4x4] }
    if let skin = assets.getOrLoadSkinningData(resourceName: name) { return skin.jointMatricesRestPose }
    return Array(repeating: matrix_identity_float4x4, count: Self.maxSkinJoints)
}
```

## 5. `GizmoController` 也改成复用共享适配结果，并修正 imported 缓存边界

### 修改前

`GizmoController` 在 imported 路径上按 asset handle 缓存：

- 这意味着同一个 imported asset 切不同 mesh 时，controller 可能继续沿用上一张 mesh 的 skeleton 缓存

```swift
// GameEngine_Ver_1/MotionEditorApp/Runtime/SkeletonEditing/MotionEditorSkeletonGizmoController.swift
// 函数: SkeletonSourceKey / ensureSkeletonLoadedIfNeeded(...)
// 修改前: imported 缓存边界只按 ImportedSkeletonAssetHandle，而不是按当前 meshResource
private enum SkeletonSourceKey: Equatable {
    case injected
    case glb(String)
    case imported(ImportedSkeletonAssetHandle)
}
```

### 修改后

现在 imported 缓存边界改成按 `RenderMeshResource`：

- 保证切 mesh 时会正确清 cache
- 并且 controller 也改成和 renderer 一样，统一吃 `getImportedSkeletonDebugFactsAdaptedToMesh(for:)`

```swift
// GameEngine_Ver_1/MotionEditorApp/Runtime/SkeletonEditing/MotionEditorSkeletonGizmoController.swift
// 函数: SkeletonSourceKey / ensureSkeletonLoadedIfNeeded(...) / ensureSkeletonLinesLoadedIfNeeded(...)
// 修改后: imported 路径改为按 meshResource 缓存，并统一走共享 skeleton adapter
private enum SkeletonSourceKey: Equatable {
    case injected
    case glb(String)
    case imported(RenderMeshResource)
}

func ensureSkeletonLoadedIfNeeded(
    assets: AssetManager,
    resource: RenderMeshResource,
    fallbackResourceName: String? = nil
) -> GltfSkeletonDebugLoader.SkeletonDebugData? {
    if assets.getImportedSkeletonAssetHandle(for: resource) != nil,
       let imported = assets.getImportedSkeletonDebugFactsAdaptedToMesh(for: resource) {
        updateSkeletonSourceIfNeeded(.imported(resource))
        if cachedSkeleton == nil {
            cachedSkeleton = imported
        }
        if cachedSkeletonLines == nil {
            cachedSkeletonLines = skeletonLines(from: imported)
        }
        return cachedSkeleton
    }
    // fallback ...
}
```

## 6. 这次修改的结构性结果

经过这两轮修改后，imported `FBX` 在 `skinned preview` 下的相关路径变成：

- CPU picking 样式：复用当前 imported `FBX` 的实际渲染骨架样式
- `AssetManager`：统一提供 imported skeleton 的 mesh 适配结果
- `Renderer`：显示骨架 / rest pose 走共享适配结果
- `GizmoController`：hover / click / gizmo anchor / edit pose 也走共享适配结果

也就是说，之前“显示是一套骨架，点击打在另一套空间”的问题，已经从真源层收口。

## 7. 检查情况

本轮已做代码级检查：

- `AssetManager.swift` 未报新增 lint 错误
- `Renderer.swift` 未报新增 lint 错误
- `MotionEditorSkeletonGizmoController.swift` 未报新增 lint 错误
- `MotionEditorPhase1Runtime.swift` 的本次改动部分已静态核对，当前已存在的 SourceKit 噪音主要来自工程索引状态，不是这次新增变更直接引起

本轮没有提交，也没有修改任何已有 `.md` 文件，只新增了这份记录文件。
