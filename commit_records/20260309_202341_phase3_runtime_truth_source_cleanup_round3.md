# 20260309_202341_phase3_runtime_truth_source_cleanup_round3

## 背景

这次修改继续收尾 `Phase 3`，重点不是新增表现，而是继续把 `MotionEditorPhase1Runtime` 的 skeleton/skinning 运行时主链从“旧 runtime 私有缓存 + 过渡状态”收敛到“`ImportedSkeletonAssetFacts + AssetManager`”。

本轮只修改了：

- `GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift`

## 1. 明确哪些缓存只允许用于导入期 / 诊断期 / 临时可视化

### 修改前

字段命名和注释仍然容易让人误判这些数据可以继续参与正常帧路径：

```swift
// 文件: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: 成员字段定义
// 说明: 修改前，这些字段仍被描述成常规 Phase 2 / Phase 3 运行时状态
private var fbxPreviewSkeletonLines: [RenderLineVertex] = []
// Phase 2 skeleton (global, stable): used for a single world-space debug skeleton that does NOT depend on which mesh is selected.
private var fbxGlobalSkeletonLinesModel: GltfSkeletonLoader.SkeletonLines? = nil
// Phase 2 skeleton globals (MODEL space) for optional debug axis highlight.
private var fbxGlobalSkeletonRestGlobalsModel: [simd_float4x4] = []
private var fbxGlobalSkeletonDebugData: GltfSkeletonDebugLoader.SkeletonDebugData? = nil
private var fbxGlobalTestPoseGlobals: [simd_float4x4]? = nil
private var fbxSelectedTestPosePaletteModel: [simd_float4x4]? = nil
private var fbxSelectedTestPoseTempName: String? = nil
// Phase 3: FBX skinning (per preview mesh resource name).
private var fbxPreviewSkinByTempName: [String: FBXSkinningExtractor.SkinningData] = [:]
private var fbxPreviewSkinSourceDiagByTempName: [String: [String]] = [:]
private var fbxPreviewSkeletonDebugByTempName: [String: GltfSkeletonDebugLoader.SkeletonDebugData] = [:]
private var fbxPreviewSkeletonLinesByTempName: [String: GltfSkeletonLoader.SkeletonLines] = [:]
```

### 修改后

这次先从“语义收口”开始，把字段职责明确下来，并直接删除两层已经不该继续存在的过渡缓存：

```swift
// 文件: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: 成员字段定义
// 说明: 修改后，旧字段被明确降级为导入期/诊断期/过渡 fallback；两层过渡缓存被移除
private var fbxPreviewSkeletonLines: [RenderLineVertex] = []
// Phase 2 skeleton (global, stable): retained only for import-time diagnostics / transition fallback.
private var fbxGlobalSkeletonLinesModel: GltfSkeletonLoader.SkeletonLines? = nil
// Phase 2 skeleton globals (MODEL space): retained only for diagnostics while Phase 3 is being closed out.
private var fbxGlobalSkeletonRestGlobalsModel: [simd_float4x4] = []
// Retained only for import-time diagnostics / transition fallback; normal frame paths should prefer imported facts.
private var fbxGlobalSkeletonDebugData: GltfSkeletonDebugLoader.SkeletonDebugData? = nil
private var fbxGlobalTestPoseGlobals: [simd_float4x4]? = nil
private var fbxSelectedTestPosePaletteModel: [simd_float4x4]? = nil
private var fbxSelectedTestPoseTempName: String? = nil
// Phase 3 transitional caches:
// - only for import-time registration, diagnostics, and temporary post-import visualization
// - normal frame paths should query imported facts via AssetManager
private var fbxPreviewSkinByTempName: [String: FBXSkinningExtractor.SkinningData] = [:]
private var fbxPreviewSkinSourceDiagByTempName: [String: [String]] = [:]
```

## 2. 给统一 facts 补齐 skeleton debug / lines / globals helper

### 修改前

运行时虽然已经有 `importedSkinning(...)`，但 skeleton debug 相关信息仍然散落在旧状态字段里：

```swift
// 文件: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: importedSkinning(...)
// 说明: 修改前，只有 mesh -> skinning helper，没有 asset skeleton debug/lines/globals helper
private func importedSkinning(
    for resource: RenderMeshResource,
    assets: AssetManager
) -> FBXSkinningExtractor.SkinningData? {
    currentImportedSkeletonAsset(assets: assets)?.skinningFacts(for: resource)?.skinning
        ?? assets.getImportedMeshSkinningFacts(for: resource)?.skinning
}
```

### 修改后

这次把 asset-level skeleton debug 的三个常用入口补齐，后续 `tick(ctx:)` 和 `makeFrame(...)` 可以直接依赖统一 facts 派生：

```swift
// 文件: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: importedSkeletonDebug(...), importedSkeletonLines(...), importedSkeletonRestGlobals(...)
// 说明: 修改后，统一从 ImportedSkeletonAssetFacts 派生 skeleton debug / bind lines / bind globals
private func importedSkeletonDebug(assets: AssetManager) -> ImportedSkeletonDebugFacts? {
    currentImportedSkeletonAsset(assets: assets)?.skeletonDebug
}

private func importedSkeletonLines(assets: AssetManager) -> GltfSkeletonLoader.SkeletonLines? {
    guard let skel = importedSkeletonDebug(assets: assets),
          !skel.jointParents.isEmpty,
          skel.jointParents.count == skel.jointBindPositionsModel.count else { return nil }
    return GltfSkeletonLoader.SkeletonLines(
        jointParents: skel.jointParents,
        jointPositionsModel: skel.jointBindPositionsModel
    )
}

private func importedSkeletonRestGlobals(assets: AssetManager) -> [simd_float4x4] {
    importedSkeletonDebug(assets: assets)?.jointBindGlobalsModel ?? []
}
```

## 3. `tick(ctx:)` 的 global pose 注入与 joint 诊断改成走统一 facts

### 修改前

这里还保留着“优先 imported facts，否则 fallback 到旧全局缓存”的逻辑：

```swift
// 文件: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: tick(ctx:)
// 说明: 修改前，global skeleton debug 与 joint 诊断仍可能回退到旧 runtime 真源
let importedAssetSkeletonDebug = currentImportedSkeletonAsset(assets: ctx.assets)?.skeletonDebug
var importedAnimatedGlobals: [simd_float4x4]? = nil

if fbxPreviewSkinnedEnabled,
   fbxPreviewAutoTestPoseEnabled,
   let selected = selectedFbxPreviewContext,
   let skin = selectedImportedSkin,
   let globalDbg = importedAssetSkeletonDebug ?? fbxGlobalSkeletonDebugData {
    fbxGlobalPoseController.setInjectedSkeletonDebugData(globalDbg, lines: nil)
}

let j2Global: SIMD3<Float> = {
    guard let skel2 = fbxGlobalSkeletonLinesModel,
          skel2.jointPositionsModel.indices.contains(1) else { return SIMD3<Float>(0, 0, 0) }
    return skel2.jointPositionsModel[1]
}()
```

### 修改后

现在 `tick(ctx:)` 已经改成只从 imported facts 注入 global debug 数据，并且 joint 诊断也从统一 helper 取 bind lines：

```swift
// 文件: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: tick(ctx:)
// 说明: 修改后，global pose controller 与 joint 诊断统一依赖 imported facts
let importedAssetSkeletonDebug = importedSkeletonDebug(assets: ctx.assets)
var importedAnimatedGlobals: [simd_float4x4]? = nil

if fbxPreviewSkinnedEnabled,
   fbxPreviewAutoTestPoseEnabled,
   let selected = selectedFbxPreviewContext,
   let skin = selectedImportedSkin,
   let globalDbg = importedAssetSkeletonDebug {
    // 功能注释: 全局 test pose 控制器只接收统一 imported skeleton debug 数据
    fbxGlobalPoseController.setInjectedSkeletonDebugData(globalDbg, lines: nil)
}

let j2Global: SIMD3<Float> = {
    guard let skel2 = importedSkeletonLines(assets: ctx.assets),
          skel2.jointPositionsModel.indices.contains(1) else { return SIMD3<Float>(0, 0, 0) }
    return skel2.jointPositionsModel[1]
}()
```

## 4. `makeFrame(...)` 的骨架线 / test pose 轴 / rotation arm 基准改成即时派生

### 修改前

正常帧里的这些路径还直接读旧字段：

```swift
// 文件: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: makeFrame(...)
// 说明: 修改前，骨架 world lines、test pose axis、rotation arm 仍直接读旧全局骨架状态
let fbxGlobalSkeletonLinesWorld: [RenderLineVertex] = {
    guard let skel = fbxGlobalSkeletonLinesModel else { return [] }
    // ...
}()

let fbxTestPoseAxisHighlightWorld: [RenderLineVertex] = {
    guard fbxPreviewSkinnedEnabled, fbxPreviewAutoTestPoseEnabled else { return [] }
    guard let skel = fbxGlobalSkeletonLinesModel else { return [] }
    guard j < fbxGlobalSkeletonRestGlobalsModel.count else { return [] }
    let gm: simd_float4x4 = {
        if let g = fbxGlobalTestPoseGlobals, g.indices.contains(j) { return g[j] }
        return fbxGlobalSkeletonRestGlobalsModel[j]
    }()
    // ...
}()

let jointWorld: SIMD3<Float> = {
    if let g = fbxGlobalTestPoseGlobals, g.indices.contains(j) {
        let p = SIMD3<Float>(g[j].columns.3.x, g[j].columns.3.y, g[j].columns.3.z)
        return p * s
    }
    guard let skel = fbxGlobalSkeletonLinesModel, j >= 0, j < skel.jointPositionsModel.count else { return .zero }
    return skel.jointPositionsModel[j] * s
}()
```

### 修改后

现在先从 imported facts 即时派生 `importedSkeletonLinesModel` / `importedSkeletonRestGlobalsModel`，再让后续所有正常帧可视化都读这套统一中间结果：

```swift
// 文件: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: makeFrame(...)
// 说明: 修改后，正常帧里的骨架调试数据统一从 imported facts 即时派生
let importedSkeletonLinesModel = importedSkeletonLines(assets: assets)
let importedSkeletonRestGlobalsModel = importedSkeletonRestGlobals(assets: assets)

let fbxGlobalSkeletonLinesWorld: [RenderLineVertex] = {
    guard let skel = importedSkeletonLinesModel else { return [] }
    // 功能注释: 全局骨架线直接使用 imported facts 派生的 bind positions
    // ...
}()

let fbxTestPoseAxisHighlightWorld: [RenderLineVertex] = {
    guard fbxPreviewSkinnedEnabled, fbxPreviewAutoTestPoseEnabled else { return [] }
    guard let skel = importedSkeletonLinesModel else { return [] }
    guard j < importedSkeletonRestGlobalsModel.count else { return [] }
    let gm: simd_float4x4 = {
        if let g = fbxGlobalTestPoseGlobals, g.indices.contains(j) { return g[j] }
        return importedSkeletonRestGlobalsModel[j]
    }()
    // ...
}()

let jointWorld: SIMD3<Float> = {
    if let g = fbxGlobalTestPoseGlobals, g.indices.contains(j) {
        let p = SIMD3<Float>(g[j].columns.3.x, g[j].columns.3.y, g[j].columns.3.z)
        return p * s
    }
    guard let skel = importedSkeletonLinesModel, j >= 0, j < skel.jointPositionsModel.count else { return .zero }
    return skel.jointPositionsModel[j] * s
}()
```

## 5. 导入注册不再让 `ByTempName` 缓存参与正式资产注册

### 修改前

之前虽然最终注册到了 `ImportedSkeletonAssetFacts`，但正式注册数据还是从 `fbxPreviewSkinByTempName` 回头再拼一次：

```swift
// 文件: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: runFbxImportA2_2A(...)
// 说明: 修改前，正式 imported asset 注册仍回头读取 ByTempName 缓存
var skinningByMeshResource: [RenderMeshResource: ImportedMeshSkinningFacts] = [:]
skinningByMeshResource.reserveCapacity(fbxPreviewSkinByTempName.count)
for e in fbxPreviewMeshes {
    let resource: RenderMeshResource = .fbxTemp(name: e.name)
    guard let skin = fbxPreviewSkinByTempName[e.name] else { continue }
    skinningByMeshResource[resource] = ImportedMeshSkinningFacts(
        meshResource: resource,
        geometryId: e.geometryId,
        skinning: skin
    )
}
```

### 修改后

现在在导入循环里就直接局部聚合 `ImportedMeshSkinningFacts`，导入完成后直接用于资产注册：

```swift
// 文件: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: runFbxImportA2_2A(...)
// 说明: 修改后，正式 imported asset 注册直接使用导入期局部聚合结果
var importedSkinningByMeshResource: [RenderMeshResource: ImportedMeshSkinningFacts] = [:]
importedSkinningByMeshResource.reserveCapacity(extractedAll.count)

if let skel = skelPhase2 {
    let (skinnedMesh, skin) = try FBXSkinningExtractor.extractSkinning(
        doc: doc,
        geometryId: sum.geometryId,
        skeleton: skel,
        rigidMesh: one.mesh
    )
    assets.setFbxTempSkinnedMesh(name: tempName, mesh: skinnedMesh)
    fbxPreviewSkinByTempName[tempName] = skin
    importedSkinningByMeshResource[.fbxTemp(name: tempName)] = ImportedMeshSkinningFacts(
        meshResource: .fbxTemp(name: tempName),
        geometryId: sum.geometryId,
        skinning: skin
    )
}

registeredSkinnedMeshCount = importedSkinningByMeshResource.count
assets.setImportedSkeletonAsset(
    ImportedSkeletonAssetFacts(
        handle: handle,
        skeletonDebug: skeletonDebug,
        meshEntries: meshEntries,
        skinningByMeshResource: importedSkinningByMeshResource
    )
)
```

## 6. 导入后即时骨架可视化也改成从 imported facts 现算

### 修改前

导入完成后，立即显示 bind-pose skeleton 的逻辑仍依赖两层已经多余的缓存：

```swift
// 文件: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: runFbxImportA2_2A(...)
// 说明: 修改前，导入后即时骨架显示依赖 fbxPreviewSkeletonLinesByTempName
let bindPos: [SIMD3<Float>] = skin.jointBindGlobalsModel.map { m in
    SIMD3<Float>(m.columns.3.x, m.columns.3.y, m.columns.3.z)
}
fbxPreviewSkeletonLinesByTempName[tempName] = GltfSkeletonLoader.SkeletonLines(
    jointParents: skin.jointParents,
    jointPositionsModel: bindPos
)
fbxPreviewSkeletonDebugByTempName[tempName] = GltfSkeletonDebugLoader.SkeletonDebugData(
    jointNodes: Array(0..<skin.jointParents.count),
    jointParents: skin.jointParents,
    jointBindPositionsModel: bindPos,
    jointBindGlobalsModel: skin.jointBindGlobalsModel,
    inverseBindMatrices: skin.inverseBindMatrices,
    jointMatricesRestPose: skin.jointMatricesRestPose
)

if let bindLines = fbxPreviewSkeletonLinesByTempName[name] {
    // ...
}
```

### 修改后

这两层缓存已删除；导入完成后需要显示 bind-pose skeleton 时，直接从刚注册好的 imported skinning facts 现算：

```swift
// 文件: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: runFbxImportA2_2A(...)
// 说明: 修改后，导入后即时骨架显示直接从 imported facts / imported skinning 派生
tools.appendFbxImportLogLine("[FBXSkin] skinnedMeshes=\(registeredSkinnedMeshCount)/\(fbxPreviewMeshes.count)")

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
        // 功能注释: 这里继续把 mesh MODEL 空间 bind skeleton 转成 WORLD line batch，保证导入结束后立即可见
        let modelMatrix = e.modelGlobal * simd_float4x4.scaleUniform(fbxPreviewMeshScale)
        var vtx: [RenderLineVertex] = []
        vtx.reserveCapacity(bindLines.jointParents.count * 2)
        for j in 0..<bindLines.jointParents.count {
            let p = bindLines.jointParents[j]
            if p < 0 || p >= bindLines.jointPositionsModel.count { continue }
            let wp = fbxMulPoint(modelMatrix, bindLines.jointPositionsModel[p])
            let wj = fbxMulPoint(modelMatrix, bindLines.jointPositionsModel[j])
            vtx.append(RenderLineVertex(positionWorld: wp, color: SIMD3<Float>(0.15, 0.95, 0.35)))
            vtx.append(RenderLineVertex(positionWorld: wj, color: SIMD3<Float>(0.15, 0.95, 0.35)))
        }
        fbxPreviewSkeletonLines = vtx
    }
}
```

## 7. Phase 2 fallback 判定也改成看正式 imported asset

### 修改前

是否回退到 Phase 2 skeleton lines，仍然取决于 `fbxPreviewSkinByTempName.isEmpty`：

```swift
// 文件: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: runFbxImportA2_2A(...)
// 说明: 修改前，fallback 判定仍读 ByTempName 缓存
if fbxPreviewSkinByTempName.isEmpty {
    fbxPreviewSkeletonLines = lines
}
```

### 修改后

现在 fallback 判定改成看已注册的 imported asset 是否真的没有 skinning 数据：

```swift
// 文件: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: runFbxImportA2_2A(...)
// 说明: 修改后，fallback 判定基于正式 imported asset 的 skinningByMeshResource
if currentImportedSkeletonAsset(assets: assets)?.skinningByMeshResource.isEmpty ?? true {
    fbxPreviewSkeletonLines = lines
}
```

## 验证

- 已对 `GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift` 运行 `ReadLints`
- 结果：没有新增 lint 错误
- 已完成代码级回归检查：`tick(ctx:)` / `makeFrame(...)` 主链不再读取 `fbxPreviewSkeletonDebugByTempName`、`fbxPreviewSkeletonLinesByTempName`，正式 imported asset 注册也不再回头消费 `fbxPreviewSkinByTempName`
- 还未完成运行时手动回归：`切 mesh`、`拖骨骼`、`test pose`

## 当前结论

这轮修改之后，`Phase 3` 在 `MotionEditorPhase1Runtime` 里的主链又往前收了一步：

- 正常帧路径进一步统一到 `ImportedSkeletonAssetFacts + AssetManager`
- `ByTempName` 相关私有缓存只剩导入当下暂存与诊断材料用途
- 两层多余的 skeleton debug/lines 过渡缓存已经删除
- 还差最后一轮真实运行验证，才能给出“Phase 3 收尾完成”的最终验收结论
