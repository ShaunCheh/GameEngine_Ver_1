# 20260309_193356_phase3_runtime_orchestration_and_compile_fixes

## 背景

这次修改对应 `方案二精简版：只保留 Mesh + Skeleton + Skinning` 中的 `Phase 3`：

- 目标是把 `MotionEditorPhase1Runtime` 从“自己维护 FBX mesh/skeleton/skinning 真源的拼装层”，收敛为“基于统一 facts 的状态编排层”。
- 同时，这次实施过程中引入了几轮编译错误，需要一起记录修复原因和最终结果。

本轮修改只涉及：

- `GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift`

---

## 1. Phase 3 核心目标

本轮真正要解决的不是“能不能看到骨架”，而是下面两个架构问题：

1. 运行时主链不应该继续直接依赖 `fbxPreviewSkinByTempName` 这类 `ByTempName` 私有缓存。
2. `skinned preview` 不能再只有当前选中的 mesh 才吃到 palette，而应该由**单一资产级 pose**派生出**每个 mesh 自己的 palette**。

---

## 2. 新增统一 facts 查询与 palette 派生 helper

### 修改前

`MotionEditorPhase1Runtime` 没有围绕 `ImportedSkeletonAssetFacts` 建立正式 helper。运行时主路径大量直接读：

- `fbxPreviewSkinByTempName`
- `fbxImportedAssetHandle`
- `ctx.assets.getImportedMeshSkinningFacts(...)`

导致逻辑散在不同代码块里，后续 Phase 3 很难收敛。

```swift
// GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: currentSelectedFbxPreviewContext(...)
// 修改前: 只有 selected mesh 的上下文 helper，没有统一 imported facts/palette helper
private func currentSelectedFbxPreviewContext() -> (index: Int, entry: FbxPreviewMeshEntry, resource: RenderMeshResource, modelMatrix: simd_float4x4)? {
    guard let idx = fbxPreviewSelectedMeshIndex, idx >= 0, idx < fbxPreviewMeshes.count else { return nil }
    let entry = fbxPreviewMeshes[idx]
    let resource: RenderMeshResource = .fbxTemp(name: entry.name)
    let modelMatrix = entry.modelGlobal * simd_float4x4.scaleUniform(fbxPreviewMeshScale)
    return (idx, entry, resource, modelMatrix)
}
```

### 修改后

新增 4 个 helper，把 `ImportedSkeletonAssetFacts -> mesh skinning -> asset globals -> per-mesh palette` 这条链显式化：

```swift
// GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: currentImportedSkeletonAsset(...), importedSkinning(...), importedAnimatedGlobalsFromMeshPalette(...), importedPaletteForMesh(...)
// 修改后: runtime 通过统一 facts 查询 skinning，并从资产级 animated globals 派生每个 mesh 的 palette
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

---

## 3. `tick(...)` 主链改为围绕“资产级 pose -> 每 mesh palette”运行

### 修改前

旧逻辑默认只关心 selected mesh：

- 先取 `selectedFbxTempName`
- 再从 `fbxPreviewSkinByTempName[name]` 取 skinning
- 自动 test pose 时只给当前 selected mesh 生成 `fbxSelectedTestPosePaletteModel`

```swift
// GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: tick(ctx:)
// 修改前: 以 selected tempName + ByTempName 缓存为主线
let selectedFbxTempName: String? = {
    guard let idx = fbxPreviewSelectedMeshIndex, idx >= 0, idx < fbxPreviewMeshes.count else { return nil }
    return fbxPreviewMeshes[idx].name
}()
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
    // ...
}()
```

### 修改后

现在 `tick(ctx:)` 主链改成：

- 先拿 `selectedPreviewContext`
- 再经 `importedSkinning(...)` 取得 selected mesh 的统一 facts
- 资产级 skeleton debug 优先从 `ImportedSkeletonAssetFacts` 取
- 资产级 test pose 先还原成 `importedAnimatedGlobals`
- 再通过 `importedPaletteForMesh(...)` 分发给每个 mesh

```swift
// GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: tick(ctx:)
// 修改后: selected mesh 只负责提供编辑入口，真正的动画姿态先还原成资产级 globals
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

if fbxPreviewSkinnedEnabled,
   fbxPreviewAutoTestPoseEnabled,
   let selected = selectedFbxPreviewContext,
   let skin = selectedImportedSkin,
   let globalDbg = importedAssetSkeletonDebug ?? fbxGlobalSkeletonDebugData {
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
}
```

### 补充：非自动 test pose 时也要把局部 gizmo 编辑回推为资产级 globals

```swift
// GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: tick(ctx:)
// 修改后: 即使没开 auto test pose，只要 imported FBX 正在编辑，也会把局部 mesh palette 还原成资产级 globals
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

---

## 4. `makeFrame(...)` 从“selected mesh only”切到“所有 mesh 都派发 palette”

### 修改前

`makeFrame(...)` 原本：

- 没有 `assets` 参数
- preview mesh 只有在 `sel == i` 时才生成 palette
- 其他 mesh 即使属于同一 imported asset，也不会进入动画后的 skinning palette 路径

```swift
// GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: makeFrame(...)
// 修改前: 只有 selected mesh 才吃 palette
private func makeFrame(
    viewportLayout: ViewportSystem.ViewportLayout,
    skeletonStyleMode: MotionEditorToolState.SkeletonStyleMode
) -> RenderFrame {
    // ...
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
}
```

### 修改后

`makeFrame(...)` 现在显式接收 `assets`，并且每个 mesh 都通过统一 facts 查询自己的 skinning，再吃资产级 globals 派生出的 per-mesh palette：

```swift
// GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: tick(ctx:), makeFrame(...)
// 修改后: makeFrame 显式接收 AssetManager，previewItems 对每个 mesh 都派发自己的 palette
if ctx.rawInput.serial == lastConsumedInputSerial, !hasToolEvents {
    return makeFrame(viewportLayout: ctx.viewportLayout, skeletonStyleMode: ctx.tools.getSkeletonStyleMode(), assets: ctx.assets)
}

return makeFrame(viewportLayout: ctx.viewportLayout, skeletonStyleMode: ctx.tools.getSkeletonStyleMode(), assets: ctx.assets)

private func makeFrame(
    viewportLayout: ViewportSystem.ViewportLayout,
    skeletonStyleMode: MotionEditorToolState.SkeletonStyleMode,
    assets: AssetManager
) -> RenderFrame {
    // ...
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

这一步是本轮 `Phase 3` 最关键的行为变化：

- **修改前**：只有 selected mesh 会真正进入“当前 pose”的动画 palette。
- **修改后**：同一 imported asset 下的每个 skinned mesh 都会从统一 pose 派生自己的 palette。

---

## 5. 运行时配套路径同步切换到统一 facts

除了主渲染链，这次还把两个配套路径一起切到了统一 facts：

### 5.1 选中 mesh 时的诊断路径

```swift
// GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: tick(ctx:)
// 修改前后: 诊断不再直接依赖 fbxPreviewSkinByTempName
if let skin = importedSkinning(for: .fbxTemp(name: e.name), assets: ctx.assets),
   !skin.jointBindGlobalsModel.isEmpty {
    // 打印 bind/global 对齐诊断
}
```

### 5.2 rotation arm 的 CPU 采样中心

```swift
// GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: makeFrame(...)
// 修改后: rotation arm 的 CPU 采样中心也通过统一 facts + 统一 globals 派生
let centerWorld: SIMD3<Float> = {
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
    // 后续继续按 palette 对采样点做 CPU 蒙皮
}
```

---

## 6. 编译错误修复一：`makeFrame(...)` 作用域/依赖传递修正

### 现象

在 `Phase 3` 第一次改造后，出现了几类编译错误：

- `Cannot find 'assets' in scope`
- `Cannot find 'ctx' in scope`
- `Cannot find 'importedAnimatedGlobals' in scope`

根因是：

- 新逻辑被放进了 `makeFrame(...)`
- 但 `makeFrame(...)` 原来没有 `assets` 参数
- 同时还错误引用了只存在于 `tick(ctx:)` 局部作用域里的 `ctx` 和 `importedAnimatedGlobals`

### 修复方式

修复不是简单把变量硬塞进去，而是把依赖边界整理正确：

1. 给 `makeFrame(...)` 显式传 `assets`
2. `makeFrame(...)` 内一律用 `assets`
3. 每帧真正稳定存在的资产级 pose 来源，用 `fbxGlobalTestPoseGlobals`

这也是为什么最终代码里：

- `tick(ctx:) -> makeFrame(..., assets: ctx.assets)`
- `makeFrame(...)` 内 palette 派生用 `fbxGlobalTestPoseGlobals`

而不是继续引用 `tick(ctx:)` 里的局部变量。

---

## 7. 编译错误修复二：`runFbxImportA2_2A(...)` 缺失右花括号

### 现象

后续又出现一组看起来分散、但实际上同源的编译错误：

- `Errors thrown from here are not handled`
- `Consecutive statements on a line must be separated by ';'`
- `Expected expression`
- `Attribute 'private' can only be used in a non-local scope`

### 根因

在 `runFbxImportA2_2A(...)` 中，“导入后立即显示 bind-pose skeleton lines” 这一段代码里：

- 内层 `if let bindLines = ... { ... }` 关掉了
- 但外层 `if let s = selected ... { ... }` 没关掉

结果：

- 后面的 `catch`
- 以及下面的 `private func dumpFbxGeometryArraysDiag(...)`
- `private struct MeshDiag`
- `private func makeMeshDiag(...)`

都被编译器错误地视为“仍然在局部作用域里”。

### 修改前

```swift
// GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: runFbxImportA2_2A(...)
// 修改前: 外层 if 少了一个右花括号，导致后续 catch/private 成员全部错位
if let s = selected, s >= 0, s < fbxPreviewMeshes.count {
    let e = fbxPreviewMeshes[s]
    let name = e.name
    if let bindLines = fbxPreviewSkeletonLinesByTempName[name] {
        let modelMatrix = e.modelGlobal * simd_float4x4.scaleUniform(fbxPreviewMeshScale)
        var vtx: [RenderLineVertex] = []
        // ...
        fbxPreviewSkeletonLines = vtx
    }
// 这里缺少一个 } ，后面的 Optional diag / catch 都被拖进了错误作用域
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

---

## 8. 修改结果总结

本轮完成后的实际结果：

1. `MotionEditorPhase1Runtime` 已经开始从“私有缓存拼装层”收敛为“统一 facts 编排层”。
2. `skinned preview` 不再沿用“selected mesh only”旧限制，而是支持：
   - 单一资产级 pose
   - 每个 mesh 各自派生 palette
3. 运行时主链、rotation arm、选择诊断都开始转向统一 facts 查询。
4. 实施过程中引入的所有编译错误都已修复：
   - `assets/ctx/importedAnimatedGlobals` 作用域问题
   - `runFbxImportA2_2A(...)` 缺失右花括号导致的连锁语法/作用域错误

---

## 9. 仍保留的过渡状态

这次并没有一次性删除所有旧缓存。

仍然保留、但已经被弱化为过渡层或诊断层的包括：

- `fbxPreviewSkinByTempName`
- `fbxPreviewSkeletonLinesByTempName`
- `fbxPreviewSkinSourceDiagByTempName`
- `fbxRotationArmSamplesByTempName`

也就是说，本轮 `Phase 3` 的重点是：

- **先把 runtime 主消费路径切到统一 facts**
- **再逐步回收剩余导入期/诊断期私有缓存**

这也是后续继续实施时最自然的下一步。
