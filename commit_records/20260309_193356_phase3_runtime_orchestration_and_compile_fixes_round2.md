# 20260309_193356_phase3_runtime_orchestration_and_compile_fixes_round2

## 背景

这次修改继续推进 `Phase 3` 收尾，目标不是新增功能，而是继续把 `MotionEditorPhase1Runtime` 从“依赖 FBX 私有缓存的拼装层”收敛为“基于统一 facts 的编排层”，并修复实施过程中出现的全部编译错误。

本轮只修改了：

- `GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift`

## 1. 新增统一 facts 查询与 palette 派生 helper

### 修改前

运行时主链虽然已经开始接入 `AssetManager`，但缺少正式 helper，很多地方仍然散着直接查：

- `ctx.assets.getImportedMeshSkinningFacts(...)`
- `fbxPreviewSkinByTempName[...]`
- `fbxImportedAssetHandle`

```swift
// GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: currentSelectedFbxPreviewContext(...)
// 修改前: 只有 selected mesh 上下文，没有统一 imported facts/palette helper
private func currentSelectedFbxPreviewContext() -> (index: Int, entry: FbxPreviewMeshEntry, resource: RenderMeshResource, modelMatrix: simd_float4x4)? {
    guard let idx = fbxPreviewSelectedMeshIndex, idx >= 0, idx < fbxPreviewMeshes.count else { return nil }
    let entry = fbxPreviewMeshes[idx]
    let resource: RenderMeshResource = .fbxTemp(name: entry.name)
    let modelMatrix = entry.modelGlobal * simd_float4x4.scaleUniform(fbxPreviewMeshScale)
    return (idx, entry, resource, modelMatrix)
}
```

### 修改后

补了 4 个 helper，把这条链显式化：

- `ImportedSkeletonAssetFacts`
- `mesh -> skinning`
- `selected mesh palette -> asset globals`
- `asset globals -> every mesh palette`

```swift
// GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: currentImportedSkeletonAsset(...), importedSkinning(...), importedAnimatedGlobalsFromMeshPalette(...), importedPaletteForMesh(...)
// 修改后: runtime 主链通过统一 facts 查询 skinning，并统一派生 per-mesh palette
private func currentImportedSkeletonAsset(assets: AssetManager) -> ImportedSkeletonAssetFacts? {
    guard let handle = fbxImportedAssetHandle else { return nil }
    return assets.getImportedSkeletonAsset(handle: handle)
}

private func importedSkinning(
    for resource: RenderMeshResource,
    assets: AssetManager
) -> FBXSkinningExtractor.SkinningData? {
    currentImportedSkeletonAsset(assets: assets)?.skinningFacts(for: resource)?.skinning
        ?? assets.getImportedMeshSkinningFacts(for: resource)?.skinning
}

private func importedAnimatedGlobalsFromMeshPalette(
    paletteMesh: [simd_float4x4],
    sourceSkin: FBXSkinningExtractor.SkinningData
) -> [simd_float4x4]? {
    guard paletteMesh.count == sourceSkin.inverseBindMatrices.count,
          paletteMesh.count == sourceSkin.jointParents.count,
          !paletteMesh.isEmpty else { return nil }
    let meshBindGlobal = simd_inverse(sourceSkin.meshInvBindGlobal)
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
    guard let skin = importedSkinning(for: resource, assets: assets) else { return nil }
    guard let globalsAnimated,
          globalsAnimated.count == skin.inverseBindMatrices.count,
          globalsAnimated.count == skin.jointParents.count,
          !globalsAnimated.isEmpty else {
        return skin.jointMatricesRestPose
    }
    var paletteMesh: [simd_float4x4] = []
    paletteMesh.reserveCapacity(globalsAnimated.count)
    for j in 0..<globalsAnimated.count {
        let jointGlobalMesh = skin.meshInvBindGlobal * globalsAnimated[j]
        paletteMesh.append(jointGlobalMesh * skin.inverseBindMatrices[j])
    }
    return paletteMesh
}
```

## 2. `tick(ctx:)` 主链继续收敛到统一 facts

### 修改前

`tick(ctx:)` 还是偏向“selected mesh only”思路：

- 先算 `selectedFbxTempName`
- 再从 `fbxPreviewSkinByTempName[name]` 里取 skinning
- 资产级 pose 没有被正式抽成统一 globals

```swift
// GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: tick(ctx:)
// 修改前: 以 selected tempName + ByTempName 缓存为主
let selectedFbxTempName: String? = {
    guard let idx = fbxPreviewSelectedMeshIndex, idx >= 0, idx < fbxPreviewMeshes.count else { return nil }
    return fbxPreviewMeshes[idx].name
}()

let importedPreviewEditActive: Bool = {
    guard fbxPreviewSkinnedEnabled,
          let selected = selectedFbxPreviewContext,
          let imported = ctx.assets.getImportedMeshSkinningFacts(for: selected.resource),
          let skel = importedSkeletonDebugData(from: imported.skinning)
    else {
        fbxGizmoController.setInjectedSkeletonDebugData(nil, lines: nil)
        return false
    }
    return true
}()
```

### 修改后

现在主链是：

- `selected mesh` 只负责给编辑提供入口
- 真正的 pose 先提升成 `importedAnimatedGlobals`
- 再由 `importedPaletteForMesh(...)` 发给每个 mesh

```swift
// GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: tick(ctx:)
// 修改后: selected mesh 提供编辑入口，资产级 globals 负责驱动全资产 mesh
let selectedFbxPreviewContext = currentSelectedFbxPreviewContext()
let selectedImportedSkin: FBXSkinningExtractor.SkinningData? = {
    guard let selected = selectedFbxPreviewContext else { return nil }
    return importedSkinning(for: selected.resource, assets: ctx.assets)
}()

let importedPreviewEditActive: Bool = {
    guard fbxPreviewSkinnedEnabled,
          let selectedSkin = selectedImportedSkin,
          let skel = importedSkeletonDebugData(from: selectedSkin)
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

let importedAssetSkeletonDebug = currentImportedSkeletonAsset(assets: ctx.assets)?.skeletonDebug
var importedAnimatedGlobals: [simd_float4x4]? = nil
```

## 3. 自动 test pose 与普通 gizmo 编辑，都统一回推成资产级 globals

### 修改前

自动 test pose 分支只给当前 selected mesh 做 mesh-local palette；普通编辑分支没有把 selected mesh 的 palette 正式还原为资产级 globals。

### 修改后

自动 test pose：

```swift
// GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: tick(ctx:)
// 修改后: 自动 test pose 先得到资产级 globals，再回派 selected mesh palette
if let paletteGlobal = fbxGlobalPoseController.paletteJointMatricesModel,
   paletteGlobal.count == globalDbg.inverseBindMatrices.count,
   !paletteGlobal.isEmpty {
    importedAnimatedGlobals = zip(paletteGlobal, globalDbg.inverseBindMatrices).map { palette, invBind in
        palette * simd_inverse(invBind)
    }
    fbxGlobalTestPoseGlobals = importedAnimatedGlobals
    fbxSelectedTestPosePaletteModel = importedPaletteForMesh(
        resource: selected.resource,
        assets: ctx.assets,
        globalsAnimated: importedAnimatedGlobals
    )
    fbxSelectedTestPoseTempName = selected.entry.name
}
```

普通 gizmo 编辑：

```swift
// GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: tick(ctx:)
// 修改后: 非自动 test pose 时，也把 selected mesh palette 还原为资产级 globals
} else if importedPreviewEditActive,
          let selected = selectedFbxPreviewContext,
          let selectedSkin = selectedImportedSkin,
          let selectedPalette = fbxGizmoController.paletteJointMatricesModel {
    importedAnimatedGlobals = importedAnimatedGlobalsFromMeshPalette(
        paletteMesh: selectedPalette,
        sourceSkin: selectedSkin
    )
    fbxGlobalTestPoseGlobals = importedAnimatedGlobals
    fbxSelectedTestPosePaletteModel = importedPaletteForMesh(
        resource: selected.resource,
        assets: ctx.assets,
        globalsAnimated: importedAnimatedGlobals
    )
    fbxSelectedTestPoseTempName = selected.entry.name
}
```

## 4. `makeFrame(...)` 从“selected mesh only”切到“全资产 per-mesh palette”

### 修改前

`makeFrame(...)` 原来：

- 没有 `assets` 参数
- 只有 `sel == i` 才会给 preview mesh 生成 palette
- 其他 mesh 即使属于同一 imported asset，也不会吃当前 pose

```swift
// GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: makeFrame(...)
// 修改前: 只有 selected mesh 才生成 palette
private func makeFrame(
    viewportLayout: ViewportSystem.ViewportLayout,
    skeletonStyleMode: MotionEditorToolState.SkeletonStyleMode
) -> RenderFrame {
    let palette: [simd_float4x4]? = {
        guard fbxPreviewSkinnedEnabled else { return nil }
        guard let sel = fbxPreviewSelectedMeshIndex, sel == i else { return nil }
        guard let skin = fbxPreviewSkinByTempName[e.name] else { return nil }
        return skin.jointMatricesRestPose
    }()
}
```

### 修改后

`makeFrame(...)` 现在显式接收 `assets`，每个 mesh 都根据统一 facts 和 `fbxGlobalTestPoseGlobals` 派生自己的 palette：

```swift
// GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: tick(ctx:), makeFrame(...)
// 修改后: makeFrame 显式接收 AssetManager，并给每个 mesh 派发自己的 palette
if ctx.rawInput.serial == lastConsumedInputSerial, !hasToolEvents {
    return makeFrame(viewportLayout: ctx.viewportLayout, skeletonStyleMode: ctx.tools.getSkeletonStyleMode(), assets: ctx.assets)
}

return makeFrame(viewportLayout: ctx.viewportLayout, skeletonStyleMode: ctx.tools.getSkeletonStyleMode(), assets: ctx.assets)

private func makeFrame(
    viewportLayout: ViewportSystem.ViewportLayout,
    skeletonStyleMode: MotionEditorToolState.SkeletonStyleMode,
    assets: AssetManager
) -> RenderFrame {
    let importedPreviewSkeletonRenderActive: Bool = {
        guard let selected = selectedPreviewContext,
              importedSkinning(for: selected.resource, assets: assets) != nil else { return false }
        return true
    }()

    let palette: [simd_float4x4]? = {
        guard fbxPreviewSkinnedEnabled else { return nil }
        return importedPaletteForMesh(
            resource: .fbxTemp(name: e.name),
            assets: assets,
            globalsAnimated: fbxGlobalTestPoseGlobals
        )
    }()
    let hasImportedSkinning = assets.getImportedMeshSkinningFacts(for: .fbxTemp(name: e.name)) != nil

    RenderItem(
        mesh: .fbxTemp(name: e.name),
        skinningMode: (fbxPreviewSkinnedEnabled && hasImportedSkinning) ? .restPose : .none,
        jointMatricesModel: palette
    )
}
```

这一步是本轮 `Phase 3` 的核心行为变化：

- 修改前：只有当前 selected mesh 会真正吃到当前 pose
- 修改后：同一 imported asset 的每个 skinned mesh 都能从统一 pose 派生自己的 palette

## 5. rotation arm 与诊断路径同步切到统一 facts

### 修改前

`rotation arm` 的 CPU 采样中心和部分选择诊断路径仍直接从 `fbxPreviewSkinByTempName` 取 skinning。

```swift
// GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: makeFrame(...)
// 修改前: rotation arm 仍直接查 ByTempName 私有缓存
guard let skin = fbxPreviewSkinByTempName[e.name] else {
    let centerModel = (e.boundsMin + e.boundsMax) * 0.5
    return fbxMulPoint(modelMatrix, centerModel)
}
let palette = (fbxSelectedTestPoseTempName == e.name) ? (fbxSelectedTestPosePaletteModel ?? skin.jointMatricesRestPose) : skin.jointMatricesRestPose
```

### 修改后

改成通过统一 facts + 资产级 globals 派生：

```swift
// GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: makeFrame(...)
// 修改后: rotation arm 的 CPU 采样中心改为统一 facts + 统一 globals
let resource: RenderMeshResource = .fbxTemp(name: e.name)
guard let skin = importedSkinning(for: resource, assets: assets) else {
    let centerModel = (e.boundsMin + e.boundsMax) * 0.5
    return fbxMulPoint(modelMatrix, centerModel)
}
let palette = importedPaletteForMesh(
    resource: resource,
    assets: assets,
    globalsAnimated: fbxGlobalTestPoseGlobals
) ?? skin.jointMatricesRestPose
```

选择诊断路径也同步改成了：

```swift
// GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: tick(ctx:)
// 修改后: 选中 mesh 的诊断走 importedSkinning(...)
if let skin = importedSkinning(for: .fbxTemp(name: e.name), assets: ctx.assets),
   !skin.jointBindGlobalsModel.isEmpty {
    // 打印 bind/global 对齐诊断
}
```

## 6. 编译错误修复一：`assets / ctx / importedAnimatedGlobals` 作用域错误

### 现象

在 `Phase 3` 首次改造后，出现过这几类编译错误：

- `Cannot find 'assets' in scope`
- `Cannot find 'ctx' in scope`
- `Cannot find 'importedAnimatedGlobals' in scope`

### 根因

根因不是单个变量拼写问题，而是作用域边界没收好：

- 新逻辑被放进了 `makeFrame(...)`
- 但 `makeFrame(...)` 原来没有 `assets` 参数
- 同时里面还错误引用了只存在于 `tick(ctx:)` 局部作用域里的 `ctx` 和 `importedAnimatedGlobals`

### 修复后

修复方式是把边界理顺，而不是临时补变量：

```swift
// GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: tick(ctx:), makeFrame(...)
// 修复后: 显式传入 assets；makeFrame 内部统一用 assets；每帧稳定 pose 来源改为 fbxGlobalTestPoseGlobals
return makeFrame(viewportLayout: ctx.viewportLayout, skeletonStyleMode: ctx.tools.getSkeletonStyleMode(), assets: ctx.assets)

private func makeFrame(
    viewportLayout: ViewportSystem.ViewportLayout,
    skeletonStyleMode: MotionEditorToolState.SkeletonStyleMode,
    assets: AssetManager
) -> RenderFrame {
    let palette: [simd_float4x4]? = {
        guard fbxPreviewSkinnedEnabled else { return nil }
        return importedPaletteForMesh(
            resource: .fbxTemp(name: e.name),
            assets: assets,
            globalsAnimated: fbxGlobalTestPoseGlobals
        )
    }()
}
```

## 7. 编译错误修复二：`runFbxImportA2_2A(...)` 缺失右花括号

### 现象

后续又出现了一组看似分散、实际上同源的错误：

- `Errors thrown from here are not handled`
- `Consecutive statements on a line must be separated by ';'`
- `Expected expression`
- `Attribute 'private' can only be used in a non-local scope`

### 根因

`runFbxImportA2_2A(...)` 里“导入后立即显示 bind-pose skeleton lines”那段代码少了一个外层 `}`，导致：

- 后面的 `catch`
- 后续 `private func dumpFbxGeometryArraysDiag(...)`
- `private struct MeshDiag`
- `private func makeMeshDiag(...)`

都被编译器误判进了局部作用域。

### 修改前

```swift
// GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: runFbxImportA2_2A(...)
// 修改前: 外层 if 少了一个右花括号
if let s = selected, s >= 0, s < fbxPreviewMeshes.count {
    let e = fbxPreviewMeshes[s]
    let name = e.name
    if let bindLines = fbxPreviewSkeletonLinesByTempName[name] {
        let modelMatrix = e.modelGlobal * simd_float4x4.scaleUniform(fbxPreviewMeshScale)
        var vtx: [RenderLineVertex] = []
        // ...
        fbxPreviewSkeletonLines = vtx
    }
// 这里缺少一个 }，导致后面的 Optional diag / catch 全部错位
if fbxImportDiagEnabled, let idx = maxTrisIndex, idx < extractedAll.count {
    // ...
}
```

### 修改后

```swift
// GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: runFbxImportA2_2A(...)
// 修改后: 补回外层 if 的右花括号，恢复 do/catch 与后续 private 成员的正确作用域
if let s = selected, s >= 0, s < fbxPreviewMeshes.count {
    let e = fbxPreviewMeshes[s]
    let name = e.name
    if let bindLines = fbxPreviewSkeletonLinesByTempName[name] {
        let modelMatrix = e.modelGlobal * simd_float4x4.scaleUniform(fbxPreviewMeshScale)
        var vtx: [RenderLineVertex] = []
        // ...
        fbxPreviewSkeletonLines = vtx
    }
}

if fbxImportDiagEnabled, let idx = maxTrisIndex, idx < extractedAll.count {
    let diag = makeMeshDiag(mesh: extractedAll[idx].mesh)
    let triCount = max(1, extractedAll[idx].summary.triangleCount)
    tools.appendFbxImportLogLine("[FBXMeshDiag] selected nanPos=\(diag.nanPos) ...")
}
```

## 8. 当前结果

这次继续实施后的结果是：

- `Phase 3` 继续推进，但还没有完全结束
- runtime 主消费路径已经更明显地转向 `ImportedSkeletonAssetFacts + AssetManager`
- `selected mesh only` 的旧限制继续被削弱
- `makeFrame(...)`、rotation arm、选择诊断都开始按统一 facts 工作
- 本轮引入的所有编译错误都已经修复

## 9. 仍保留的过渡状态

本轮没有一次性删除全部旧缓存，仍然保留但已经明显降级为“导入期/诊断期”用途的包括：

- `fbxPreviewSkinByTempName`
- `fbxPreviewSkeletonDebugByTempName`
- `fbxPreviewSkeletonLinesByTempName`
- `fbxPreviewSkinSourceDiagByTempName`
- `fbxRotationArmSamplesByTempName`

也就是说，这次是继续完成 `Phase 3` 的“主链切换”，但**还没到可以宣称 Phase 3 全部完成**的程度。
