# 20260310_092120_phase5_cleanup_and_boundary_freeze

## 背景

这次记录对应刚刚完成的 `Phase 5` 收口清理，目标不是继续加功能，而是把已经退出正常运行时主链的过渡缓存、过渡分支和旧接口真正删掉，冻结当前 `mesh + skeleton + skinning` 的稳定边界。

本轮涉及文件：

- `GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift`
- `GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift`
- `GameEngine_Ver_1/MotionEditorApp/Runtime/SkeletonEditing/MotionEditorSkeletonGizmoController.swift`

## 时间戳来源

```bash
# command: date +"%Y%m%d_%H%M%S"
date +"%Y%m%d_%H%M%S"
```

执行结果：`20260310_092120`

## 1. 清掉 runtime 中已经退出主链的过渡缓存

### 修改前

`MotionEditorPhase1Runtime` 里还保留了一批已经不再参与正常帧路径的状态：

- `fbxPreviewSkeletonLines`
- `fbxGlobalSkeletonLinesModel`
- `fbxGlobalSkeletonDebugData`
- `fbxPreviewSkinByTempName`
- `fbxActiveGizmoTempName`
- `fbxSelectedTestPoseTempName`

这些字段要么只写不读，要么只是在旧过渡方案里用过，继续保留会让后续排查误以为运行时仍然依赖它们。

```swift
// 文件: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 作用域: MotionEditorPhase1Runtime stored properties
// 修改前: runtime 顶部仍保留多组已退出正常主链的过渡缓存
private var fbxPreviewMeshes: [FbxPreviewMeshEntry] = []
private var fbxPreviewSkeletonLines: [RenderLineVertex] = []
private var fbxGlobalSkeletonLinesModel: GltfSkeletonLoader.SkeletonLines? = nil
private var fbxGlobalSkeletonRestGlobalsModel: [simd_float4x4] = []
private var fbxGlobalSkeletonDebugData: GltfSkeletonDebugLoader.SkeletonDebugData? = nil
private var fbxGlobalTestPoseGlobals: [simd_float4x4]? = nil
private var fbxSelectedTestPosePaletteModel: [simd_float4x4]? = nil
private var fbxSelectedTestPoseTempName: String? = nil
private var fbxPreviewSkinByTempName: [String: FBXSkinningExtractor.SkinningData] = [:]
private var fbxPreviewSkinSourceDiagByTempName: [String: [String]] = [:]
private var fbxActiveGizmoTempName: String? = nil
private var fbxImportedAssetHandle: ImportedSkeletonAssetHandle? = nil
```

### 修改后

保留的只剩：

- 仍用于诊断的 `fbxGlobalSkeletonRestGlobalsModel`
- 当前运行时真正使用的 pose / imported asset 状态

```swift
// 文件: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 作用域: MotionEditorPhase1Runtime stored properties
// 修改后: 只保留仍有真实职责的诊断状态和运行时状态
private var fbxPreviewMeshes: [FbxPreviewMeshEntry] = []
private var fbxGlobalSkeletonRestGlobalsModel: [simd_float4x4] = []
private var fbxGlobalTestPoseGlobals: [simd_float4x4]? = nil
private var fbxSelectedTestPosePaletteModel: [simd_float4x4]? = nil
private var fbxPreviewSkinSourceDiagByTempName: [String: [String]] = [:]
private var fbxImportedAssetHandle: ImportedSkeletonAssetHandle? = nil
```

## 2. 导入期 skeletonDebug 改成局部值直传，不再绕经 runtime 成员缓存

### 修改前

导入 `FBX` 时，Phase 2 提前抽出的 skeleton debug 先写进 `fbxGlobalSkeletonDebugData`，后面注册 imported asset 时再从这个 runtime 成员回读。

```swift
// 文件: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: runFbxImportA2_2A(...)
// 修改前: 导入期 skeletonDebug 先落到 runtime 成员，再由后续注册逻辑回读
let invBind = bindPos.isEmpty ? [] : fbxInverseBindForGlobals(skel.jointGlobalRest)
let restPalette: [simd_float4x4] = invBind.isEmpty ? [] : zip(skel.jointGlobalRest, invBind).map { $0 * $1 }
fbxGlobalSkeletonDebugData = GltfSkeletonDebugLoader.SkeletonDebugData(
    jointNodes: Array(0..<skel.jointParents.count),
    jointParents: skel.jointParents,
    jointBindPositionsModel: bindPos,
    jointBindGlobalsModel: skel.jointGlobalRest,
    inverseBindMatrices: invBind,
    jointMatricesRestPose: restPalette
)
```

```swift
// 文件: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: runFbxImportA2_2A(...)
// 修改前: 注册 imported asset 时继续依赖 runtime 成员 fbxGlobalSkeletonDebugData
var registeredSkinnedMeshCount = 0
if let skeletonDebug = fbxGlobalSkeletonDebugData, !fbxPreviewMeshes.isEmpty {
    let handle = ImportedSkeletonAssetHandle(rawValue: "fbxImport:\(debugName)")
    // ...
}
```

### 修改后

现在改成导入期局部变量 `importedAssetSkeletonDebug`，只在本次导入流程内部生产并消费，不再制造 runtime 级的第二份状态。

```swift
// 文件: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: runFbxImportA2_2A(...)
// 修改后: skeletonDebug 变成导入期局部值，避免 runtime 成员缓存继续充当真源
var importedAssetSkeletonDebug: GltfSkeletonDebugLoader.SkeletonDebugData? = nil
if let skel = skelPhase2, !skel.jointGlobalRest.isEmpty, skel.jointGlobalRest.count == skel.jointParents.count {
    fbxGlobalSkeletonRestGlobalsModel = skel.jointGlobalRest
    let bindPos: [SIMD3<Float>] = skel.jointGlobalRest.map { m in
        SIMD3<Float>(m.columns.3.x, m.columns.3.y, m.columns.3.z)
    }
    let invBind = bindPos.isEmpty ? [] : fbxInverseBindForGlobals(skel.jointGlobalRest)
    let restPalette: [simd_float4x4] = invBind.isEmpty ? [] : zip(skel.jointGlobalRest, invBind).map { $0 * $1 }
    importedAssetSkeletonDebug = GltfSkeletonDebugLoader.SkeletonDebugData(
        jointNodes: Array(0..<skel.jointParents.count),
        jointParents: skel.jointParents,
        jointBindPositionsModel: bindPos,
        jointBindGlobalsModel: skel.jointGlobalRest,
        inverseBindMatrices: invBind,
        jointMatricesRestPose: restPalette
    )
}
```

```swift
// 文件: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: runFbxImportA2_2A(...)
// 修改后: imported asset 注册直接消费导入期局部值
var registeredSkinnedMeshCount = 0
if let skeletonDebug = importedAssetSkeletonDebug, !fbxPreviewMeshes.isEmpty {
    let handle = ImportedSkeletonAssetHandle(rawValue: "fbxImport:\(debugName)")
    // ...
}
```

## 3. 删除只剩展示意义的旧 skeleton line 过渡逻辑

### 修改前

导入完成后，代码还会额外构造一套 `fbxPreviewSkeletonLines`：

- 一处是“立刻显示 selected mesh 的 bind-pose skeleton lines”
- 另一处是“当 imported skeletal asset 还没注册成功时，退回 Phase 2 global lines”

这两段逻辑已经不再是当前稳定路径所需。

```swift
// 文件: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: runFbxImportA2_2A(...)
// 修改前: 导入结束后还会额外塞一份 selected mesh 的 bind skeleton lines 到 fbxPreviewSkeletonLines
if let s = selected, s >= 0, s < fbxPreviewMeshes.count {
    let e = fbxPreviewMeshes[s]
    let resource: RenderMeshResource = .fbxTemp(name: e.name)
    if let selectedSkin = importedSkinning(for: resource, assets: assets) {
        let bindLines = GltfSkeletonLoader.SkeletonLines(
            jointParents: selectedSkin.jointParents,
            jointPositionsModel: selectedSkin.jointBindGlobalsModel.map { m in
                SIMD3<Float>(m.columns.3.x, m.columns.3.y, m.columns.3.z)
            }
        )
        // ...
        fbxPreviewSkeletonLines = vtx
    }
}
```

```swift
// 文件: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: runFbxImportA2_2A(...)
// 修改前: Phase 2 失败/回退路径还会继续写 fbxPreviewSkeletonLines
var lines: [RenderLineVertex] = []
lines.reserveCapacity(jointCount * 2)
// ...
if currentImportedSkeletonAsset(assets: assets)?.skinningByMeshResource.isEmpty ?? true {
    fbxPreviewSkeletonLines = lines
}
```

### 修改后

现在这里只保留 skeleton 提取与日志汇总，不再维护额外的 line cache。

```swift
// 文件: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: runFbxImportA2_2A(...)
// 修改后: 导入阶段只负责 skeleton 提取和 imported asset 注册，不再额外维护旧 line cache
tools.appendFbxImportLogLine("[FBXSkin] skinnedMeshes=\(registeredSkinnedMeshCount)/\(fbxPreviewMeshes.count)")

// Optional diag: run on the selected (largest) mesh only.
if fbxImportDiagEnabled, let idx = maxTrisIndex, idx < extractedAll.count {
    let diag = makeMeshDiag(mesh: extractedAll[idx].mesh)
    let triCount = max(1, extractedAll[idx].summary.triangleCount)
    tools.appendFbxImportLogLine("[FBXMeshDiag] selected nanPos=\(diag.nanPos) nanNrm=\(diag.nanNrm) zeroNrm=\(diag.zeroNrm) avgNrmLen=\(String(format: "%.3f", Double(diag.avgNrmLen))) degenerateTris=\(diag.degenerateTris)/\(triCount)")
}
```

```swift
// 文件: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: runFbxImportA2_2A(...)
// 修改后: Phase 2 skeleton 阶段只记 summary，不再写回旧的 preview line 状态
do {
    let skel = try FBXSkeletonExtractor.extractSkeleton(doc: doc)
    let jointCount = skel.joints.count
    let rootCount = skel.jointParents.filter { $0 < 0 }.count
    tools.appendFbxImportLogLine("[FBXSkeleton] joints=\(jointCount) roots=\(rootCount)")
} catch {
    tools.appendFbxImportLogLine("[FBXSkeleton] extract FAILED error=\(error)")
}
```

## 4. Renderer 收平 imported skeleton 的空转发 wrapper

### 修改前

`Renderer` 里还保留了一层 `makeImportedSkeletonDebugData(_:)`，实际只是转发给 `AssetManager.getImportedSkeletonDebugFactsAdaptedToMesh(for:)`。

```swift
// 文件: GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift
// 函数: makeImportedSkeletonDebugData(_:) / getOrLoadSkeletonDebugData(_:)
// 修改前: imported skeleton 先经过一层空 wrapper，再进入统一入口
private func makeImportedSkeletonDebugData(_ resource: RenderMeshResource) -> GltfSkeletonDebugLoader.SkeletonDebugData? {
    assets.getImportedSkeletonDebugFactsAdaptedToMesh(for: resource)
}

private func getOrLoadSkeletonDebugData(_ resource: RenderMeshResource) -> GltfSkeletonDebugLoader.SkeletonDebugData? {
    if let imported = makeImportedSkeletonDebugData(resource) { return imported }
    guard case .glb(let name) = resource else { return nil }
    return assets.getOrLoadSkeletonDebugData(resourceName: name)
}
```

### 修改后

统一入口直接调用 `AssetManager`，减少一层“名字不同、语义相同”的重复包装。

```swift
// 文件: GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift
// 函数: getOrLoadSkeletonDebugData(_:)
// 修改后: imported skeleton 直接走 AssetManager 的统一适配入口
private func getOrLoadSkeletonDebugData(_ resource: RenderMeshResource) -> GltfSkeletonDebugLoader.SkeletonDebugData? {
    if let imported = assets.getImportedSkeletonDebugFactsAdaptedToMesh(for: resource) { return imported }
    guard case .glb(let name) = resource else { return nil }
    return assets.getOrLoadSkeletonDebugData(resourceName: name)
}
```

## 5. GizmoController 删除注入式 skeleton 旧入口

### 修改前

`MotionEditorSkeletonGizmoController` 还保留 `.injected` 来源和 `setInjectedSkeletonDebugData(...)` 接口，这是 Phase 3/4 过渡期遗留的注入式入口。

```swift
// 文件: GameEngine_Ver_1/MotionEditorApp/Runtime/SkeletonEditing/MotionEditorSkeletonGizmoController.swift
// 作用域: MotionEditorSkeletonGizmoController.SkeletonSourceKey
// 修改前: source key 还允许 injected 这种过渡来源
private enum SkeletonSourceKey: Equatable {
    case injected
    case glb(String)
    case imported(RenderMeshResource)
}
```

```swift
// 文件: GameEngine_Ver_1/MotionEditorApp/Runtime/SkeletonEditing/MotionEditorSkeletonGizmoController.swift
// 函数: setInjectedSkeletonDebugData(_:lines:)
// 修改前: controller 还保留一条注入式 skeleton 装载路径
func setInjectedSkeletonDebugData(
    _ skeleton: GltfSkeletonDebugLoader.SkeletonDebugData?,
    lines: GltfSkeletonLoader.SkeletonLines?
) {
    cachedSkeletonSourceKey = (skeleton != nil || lines != nil) ? .injected : nil
    cachedSkeleton = skeleton
    cachedSkeletonLines = lines

    // Reset edit pose caches to match the injected skeleton.
    cachedExtraLocalRot = nil
    cachedBindLocalTRS = nil
    paletteJointMatricesModel = nil
}
```

### 修改后

现在 controller 只保留正式来源：

- `.glb(String)`
- `.imported(RenderMeshResource)`

```swift
// 文件: GameEngine_Ver_1/MotionEditorApp/Runtime/SkeletonEditing/MotionEditorSkeletonGizmoController.swift
// 作用域: MotionEditorSkeletonGizmoController.SkeletonSourceKey
// 修改后: source key 只保留正式加载来源
private enum SkeletonSourceKey: Equatable {
    case glb(String)
    case imported(RenderMeshResource)
}
```

## 结果

这次 `Phase 5` 收口后，边界进一步清晰：

- `MotionEditor` 正常帧路径不再保留明显的旧 runtime 私有骨架缓存
- FBX 导入阶段生成的 skeleton debug 只在导入流程内流转，不再悬挂成 runtime 成员真源
- `Renderer` / `GizmoController` 的 imported 骨架入口都只剩正式路径
- 旧的注入式 skeleton 接口被彻底移除

## 验证

本轮已完成：

- 对修改文件执行 `ReadLints`
- 全局搜索确认以下符号已无残留引用：
  - `fbxPreviewSkeletonLines`
  - `fbxGlobalSkeletonLinesModel`
  - `fbxGlobalSkeletonDebugData`
  - `fbxPreviewSkinByTempName`
  - `fbxActiveGizmoTempName`
  - `fbxSelectedTestPoseTempName`
  - `setInjectedSkeletonDebugData`
  - `.injected`
  - `makeImportedSkeletonDebugData`

本轮未完成：

- 实际 build / run 验证
- 手动运行时回归

原因：本机仍存在 `Metal Toolchain` 缺失的已知阻塞，尚未解除。
