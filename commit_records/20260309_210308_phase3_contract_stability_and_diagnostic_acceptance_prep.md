# 20260309_210308_phase3_contract_stability_and_diagnostic_acceptance_prep

## 背景

这次修改继续推进 `Phase 3` 的 `3 + 4`，目标不是再改导入真源，而是做两件事：

- 确认 `FBXSkinningExtractor.SkinningData` 的下游消费协议不变
- 把 `FBXSkinSource / FBXMeshSpaceDiag / FBXBindCompare / FBXImportSkelDiag` 收成更适合验收的统一日志入口

本轮只修改了：

- `GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift`

## 1. 保持 `SkinningData` 下游消费协议不变

### 修改前

虽然 `FBXSkinningExtractor` 前面已经改成了新的 geometry bind 真源，但运行时还缺一层“验收收口”：

- `MotionEditor`
- `Renderer`
- `SkeletonGizmoController`

这些下游仍然各自消费：

- `jointBindGlobalsModel`
- `inverseBindMatrices`
- `jointMatricesRestPose`

但代码里还没有一个清晰的“协议未变、只补验收日志”的组织点。

```swift
// GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: importedSkeletonDebugData(...)
// 修改前: 运行时直接继续消费 FBXSkinningExtractor.SkinningData 的既有字段
// 功能注释: 这里已经说明下游协议是 jointBindGlobalsModel / inverseBindMatrices / jointMatricesRestPose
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
```

### 修改后

这一轮没有改 `SkinningData` 结构本身，也没有改下游字段契约；新增内容全部是围绕现有字段做验收摘要，不动消费协议。

```swift
// GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: fbxMeshSpaceBindCenterDelta(...), fbxBindCompareMaxDelta(...)
// 修改后: 继续只基于既有 SkinningData 字段做验收度量，不新增下游协议字段
private func fbxMeshSpaceBindCenterDelta(
    entry: FbxPreviewMeshEntry,
    skin: FBXSkinningExtractor.SkinningData
) -> SIMD3<Float>? {
    let meshLocalCenter = fbxAabbCenter(min: entry.boundsMin, max: entry.boundsMax)
    let bindLocalPos: [SIMD3<Float>] = skin.jointBindGlobalsModel.map { m in
        SIMD3<Float>(m.columns.3.x, m.columns.3.y, m.columns.3.z)
    }
    guard let bindLocalAabb = fbxAabbOfPoints(bindLocalPos) else { return nil }
    return fbxAabbCenter(min: bindLocalAabb.mn, max: bindLocalAabb.mx) - meshLocalCenter
}

private func fbxBindCompareMaxDelta(
    skin: FBXSkinningExtractor.SkinningData
) -> Float? {
    guard !fbxGlobalSkeletonRestGlobalsModel.isEmpty,
          fbxGlobalSkeletonRestGlobalsModel.count == skin.jointParents.count,
          skin.jointBindGlobalsModel.count == skin.jointParents.count else { return nil }
    var maxLen2: Float = 0
    for j in 0..<skin.jointParents.count {
        let projected = skin.meshInvBindGlobal * fbxGlobalSkeletonRestGlobalsModel[j]
        let projectedLocal = SIMD3<Float>(projected.columns.3.x, projected.columns.3.y, projected.columns.3.z)
        let bindLocal = SIMD3<Float>(
            skin.jointBindGlobalsModel[j].columns.3.x,
            skin.jointBindGlobalsModel[j].columns.3.y,
            skin.jointBindGlobalsModel[j].columns.3.z
        )
        maxLen2 = max(maxLen2, simd_length_squared(bindLocal - projectedLocal))
    }
    return sqrt(maxLen2)
}
```

## 2. 从 `FBXSkinSource` 中提取 geometry bind 来源，补到验收摘要

### 修改前

原来的 `FBXSkinSource` 日志虽然已经能打印完整诊断，但调用侧要自己去翻文本，不能直接得到“这次到底是 `poseGeometryModel` 还是 fallback”。

```swift
// GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: fbxLogCachedSkinSourceDiag(...)
// 修改前: 这里只是把 FBXSkinSource 原始行整批打印出去，没有给验收提供可直接消费的摘要字段
private func fbxLogCachedSkinSourceDiag(
    tools: MotionEditorToolState,
    entry: FbxPreviewMeshEntry,
    tag: String
) {
    guard let lines = fbxPreviewSkinSourceDiagByTempName[entry.name], !lines.isEmpty else {
        tools.appendFbxImportLogLine("[FBXSkinSource] tag=\(tag) res=\(entry.name) geoId=\(entry.geometryId) diag=none")
        return
    }
    tools.appendFbxImportLogLine("[FBXSkinSource] tag=\(tag) res=\(entry.name) geoId=\(entry.geometryId) lines=\(lines.count)")
    for line in lines {
        tools.appendFbxImportLogLine("[FBXSkinSource] tag=\(tag) res=\(entry.name) \(line)")
    }
}
```

### 修改后

新增 `fbxGeometryBindSource(...)`，直接从已有 `FBXSkinSource` 文本里抽出 `geometryBindSource=` 对应的 token，供后续验收摘要使用：

```swift
// GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: fbxGeometryBindSource(...)
// 修改后: 从现有 FBXSkinSource 文本里提取 geometryBindSource，避免人工翻日志
private func fbxGeometryBindSource(for entry: FbxPreviewMeshEntry) -> String? {
    guard let lines = fbxPreviewSkinSourceDiagByTempName[entry.name] else { return nil }
    for line in lines {
        guard let range = line.range(of: "geometryBindSource=") else { continue }
        let suffix = line[range.upperBound...]
        if let token = suffix.split(separator: " ").first, !token.isEmpty {
            return String(token)
        }
    }
    return nil
}
```

## 3. 新增 `FBXPhase3Diag`，把四类诊断压成一条验收摘要

### 修改前

之前的验收日志是分散的：

- `FBXSkinSource`
- `FBXMeshSpaceDiag`
- `FBXBindCompare`
- `FBXImportSkelDiag`

虽然信息全，但切 mesh 验收时需要人工来回对多类日志。

```swift
// GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: fbxLogMeshSpaceDiag(...), fbxLogImportedPreviewAlignmentDiag(...), fbxLogPhase2VsPhase3BindDiag(...)
// 修改前: 验收信息散落在多类日志里，没有统一的 summary line
// [FBXMeshSpaceDiag] ...
// [FBXImportSkelDiag] ...
// [FBXBindCompare] ...
// [FBXSkinSource] ...
```

### 修改后

新增 `fbxLogPhase3AcceptanceSummary(...)`，把当前最关键的验收字段收成一条 `FBXPhase3Diag`：

- `bindSource`
- `bindCenterDelta`
- `bindCenterDeltaLen`
- `bindCompareMaxDelta`
- `zeroW`
- `missingBind`

```swift
// GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: fbxLogPhase3AcceptanceSummary(...)
// 修改后: 用一条汇总日志承接 Phase 3 验收关注点
private func fbxLogPhase3AcceptanceSummary(
    tools: MotionEditorToolState,
    entry: FbxPreviewMeshEntry,
    skin: FBXSkinningExtractor.SkinningData,
    tag: String
) {
    let bindSource = fbxGeometryBindSource(for: entry) ?? "unknown"
    let centerDelta = fbxMeshSpaceBindCenterDelta(entry: entry, skin: skin) ?? .zero
    let centerDeltaLen = simd_length(centerDelta)
    let maxBindDelta = fbxBindCompareMaxDelta(skin: skin)
    let maxBindDeltaText = maxBindDelta.map { String(format: "%.3f", Double($0)) } ?? "unavailable"
    let bindCompareState = (maxBindDelta != nil) ? "ok" : "unavailable"
    tools.appendFbxImportLogLine(
        "[FBXPhase3Diag] tag=\(tag) res=\(entry.name) geoId=\(entry.geometryId) bindSource=\(bindSource) bindCenterDelta=\(fbxFmtVec3(centerDelta)) bindCenterDeltaLen=\(String(format: "%.3f", Double(centerDeltaLen))) bindCompareMaxDelta=\(maxBindDeltaText) bindCompare=\(bindCompareState) zeroW=\(skin.verticesZeroWeight) missingBind=\(skin.jointsMissingClusterBind)"
    )
}
```

## 4. 把四类旧诊断收成一个统一 bundle helper

### 修改前

`selectMesh` 和 `importAutoSelect` 两个关键入口，都在重复调用 4 类诊断：

```swift
// GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: tick(ctx:)
// 修改前: selectMesh 入口重复逐条调用多类诊断
fbxLogImportedPreviewAlignmentDiag(
    tools: ctx.tools,
    entry: e,
    skin: skin,
    palette: nil,
    tag: "selectMesh"
)
fbxLogCachedSkinSourceDiag(
    tools: ctx.tools,
    entry: e,
    tag: "selectMesh"
)
fbxLogMeshSpaceDiag(
    tools: ctx.tools,
    entry: e,
    skin: skin,
    tag: "selectMesh"
)
fbxLogPhase2VsPhase3BindDiag(
    tools: ctx.tools,
    entry: e,
    skin: skin,
    tag: "selectMesh"
)
```

### 修改后

新增 `fbxLogImportedSkinDiagnostics(...)`，把旧 4 类日志和新的 `FBXPhase3Diag` 一次性打齐：

```swift
// GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: fbxLogImportedSkinDiagnostics(...)
// 修改后: 统一封装 imported skin 的全部验收日志
private func fbxLogImportedSkinDiagnostics(
    tools: MotionEditorToolState,
    entry: FbxPreviewMeshEntry,
    skin: FBXSkinningExtractor.SkinningData,
    palette: [simd_float4x4]?,
    tag: String
) {
    fbxLogImportedPreviewAlignmentDiag(
        tools: tools,
        entry: entry,
        skin: skin,
        palette: palette,
        tag: tag
    )
    fbxLogCachedSkinSourceDiag(
        tools: tools,
        entry: entry,
        tag: tag
    )
    fbxLogMeshSpaceDiag(
        tools: tools,
        entry: entry,
        skin: skin,
        tag: tag
    )
    fbxLogPhase2VsPhase3BindDiag(
        tools: tools,
        entry: entry,
        skin: skin,
        tag: tag
    )
    fbxLogPhase3AcceptanceSummary(
        tools: tools,
        entry: entry,
        skin: skin,
        tag: tag
    )
}
```

## 5. 把统一验收日志挂到 `selectMesh` 和 `importAutoSelect`

### 修改前

两处入口都在重复调用旧诊断组合：

```swift
// GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: tick(ctx:)
// 修改前: selectMesh 入口直接手动拼一组旧诊断
fbxLogImportedPreviewAlignmentDiag(...)
fbxLogCachedSkinSourceDiag(...)
fbxLogMeshSpaceDiag(...)
fbxLogPhase2VsPhase3BindDiag(...)
```

```swift
// GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: runFbxImportA2_2A(...)
// 修改前: importAutoSelect 入口也重复手动拼一组旧诊断
fbxLogImportedPreviewAlignmentDiag(...)
fbxLogCachedSkinSourceDiag(...)
fbxLogMeshSpaceDiag(...)
fbxLogPhase2VsPhase3BindDiag(...)
```

### 修改后

现在两处入口都统一切到 `fbxLogImportedSkinDiagnostics(...)`：

```swift
// GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: tick(ctx:)
// 修改后: selectMesh 入口改成统一 diagnostics bundle
fbxLogImportedSkinDiagnostics(
    tools: ctx.tools,
    entry: e,
    skin: skin,
    palette: nil,
    tag: "selectMesh"
)
```

```swift
// GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: runFbxImportA2_2A(...)
// 修改后: importAutoSelect 入口改成统一 diagnostics bundle
fbxLogImportedSkinDiagnostics(
    tools: tools,
    entry: selectedEntry,
    skin: selectedSkin,
    palette: nil,
    tag: "importAutoSelect"
)
```

## 验证

- 已对 `GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift` 运行 `ReadLints`
- 结果：没有新增 lint 错误
- 代码级确认结果：
  - `SkinningData` 下游消费协议未变，仍然消费 `jointBindGlobalsModel / inverseBindMatrices / jointMatricesRestPose`
  - `FBXPhase3Diag` 已接到 `selectMesh` 与 `importAutoSelect` 两个关键验收入口
  - `FBXSkinSource / FBXMeshSpaceDiag / FBXBindCompare / FBXImportSkelDiag` 仍然保留，未被删掉，只是新增统一 bundle

## 当前结论

这轮修改完成了 `Phase 3` 的“协议稳定性确认 + 验收日志预备”：

- 没有改 `SkinningData` 协议
- 补齐了更适合人工验收的 `FBXPhase3Diag`
- 把关键入口的诊断调用统一收口
- 还差真实运行 A2，才能把 `verify-with-diagnostics` 和最终手动回归彻底关掉
