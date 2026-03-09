# 20260309_181815_fbx_skinned_preview_mesh_switch_skeleton_misalignment_root_cause_and_fix

## 概要

本次记录覆盖以下内容：

- `skinned preview` 开启后，切换不同 FBX preview mesh 会导致骨骼整体错位的原因
- 为定位根因而逐步添加的几轮日志，以及每轮日志缩小问题范围的过程
- `bind matrix`、`cluster`、`Geometry space / bind-global space / mesh local skinning space` 等概念的梳理
- 最终在 `FBXSkinningExtractor` 上实施的根因修复

本次修改的目标不是在 `Renderer` 里补一个偏移量，而是从导入阶段修正：

- `meshInvBindGlobal`
- `jointBindGlobalsModel`
- `inverseBindMatrices`

使它们建立在**整张 mesh 的正确公共 bind 基准**之上，而不是错误地建立在 `first Cluster.Transform` 之上。

## 涉及文件

- `GameEngine_Ver_1/SharedHost/Importers/FBX/FBXSkinningExtractor.swift`
- `GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift`

---

## 问题现象

现象集中出现在 `MotionEditor` 的 FBX 预览路径里：

- `skinned=false` 时，mesh 本身能正常显示
- 一旦开启 `skinned preview`，mesh 会进入 `.restPose` skinning 路径
- 此时切换不同 preview mesh，骨架会相对 mesh 整体漂移，表现为“脚跑到头附近”“骨架整体上浮/后仰/平移”

这说明问题不在“静态 mesh 显示”，而在“mesh 与骨骼进入同一套 skinning 空间”的那一步。

---

## 几次日志分析过程

### 第一次判断：不是 Renderer 显示层直接算错

最初先在 `MotionEditorPhase1Runtime` 中加入 `FBXImportSkelDiag` 与 `FBXBindCompare`，对比：

- mesh world AABB
- bind skeleton world AABB
- Phase 2 全局骨架投到 mesh local 后的结果
- Phase 3 `jointBindGlobalsModel`

当时的关键现象是：

- `FBXBindCompare deltaLocalAabb` 基本为 `0`
- `phase2ProjectedLocal == phase3BindLocal`

这说明：

- `Phase 2 全局骨架`
- `meshInvBindGlobal`
- `jointBindGlobalsModel`

这三者在**当前实现内部**是自洽的。

换句话说，不是 `Renderer` 单独把骨架画错了，而是“这套自洽结果本身建立在错误公共基准上”。

### 第二次判断：不是简单少乘了一个 `Cluster.Transform`

随后增加了 `FBXMeshSpaceDiag`，对比：

- `rawMeshLocalAabb`
- `bindLocalAabb`
- `rawMeshViaMeshBindGlobalAabb`
- `phase2SkeletonGlobalAabb`

关键观察是：

- 即使把原始 mesh 乘上 `meshBindGlobal = inverse(meshInvBindGlobal)`，它仍然不能贴近骨架的 bind/global 范围

这说明问题不是“顶点少乘了一个统一的 `meshBindGlobal`”这么简单。

### 第三次判断：不是 `Pose` 错，也不是 `TransformLink` 错

继续加了 `FBXSkinSource` 日志，逐个打印：

- `geometryModelId`
- `cluster.Transform`
- `cluster.TransformLink`
- `Pose`
- `skeletonRest`
- `TransformAssociateModel`

关键结论是：

- `TransformLink == Pose == skeletonRest`
- `TransformAssociateModel == nil`
- `layout=columnMajor` 且误差为 `0`

这说明：

- 骨骼 bind/global 数据本身是对的
- `Pose` 和 `TransformLink` 是一致的
- 矩阵布局判定也没错

### 最终锁定：错在“公共 bind 基准”的选取

真正暴露根因的是：同一 `geometryId` 下，不同 cluster 的 `Transform` 根本不是一个固定值。

例如同一张 body mesh 下，不同骨头的 cluster 会出现完全不同的 `Transform` 平移/朝向。

这直接推翻了原有假设：

- 原假设：`first Cluster.Transform` 可以代表“整张 mesh 的公共 bind/global”
- 实际情况：`Cluster.Transform` 是 cluster 级别的数据，不是 geometry 级别的统一 bind 基准

因此当前实现虽然“内部自洽”，但它把整张 mesh 的 skinning local 空间建立在了一个错误的公共参考系上。

---

## 相关概念解析

### `bind matrix`

`bind matrix` 表示骨头在绑定姿态下的矩阵。

它用于回答一个问题：

- 顶点最初是如何被挂到骨骼上的

通常运行时更常直接使用它的逆矩阵，也就是 `inverseBindMatrix`。

### `cluster`

在 FBX 里，`cluster` 可以理解成“某个骨头对一批顶点的影响记录”。

它包含：

- 影响哪些顶点：`Indexes`
- 对应权重：`Weights`
- 这个骨头的绑定相关矩阵：`TransformLink`
- 以及另一个与 cluster 相关的 `Transform`

关键点是：

- `cluster` 是“单骨头影响记录”
- 不是“整张 mesh 的统一坐标系定义”

### `Geometry space`

这是 mesh 顶点最原始写入 `Vertices` 的空间。

对当前项目来说，就是：

- `FBXMeshExtractor.MeshData.positions`

### `bind/global space`

这是骨骼在 bind pose 下所处的全局参考空间。

对当前项目来说，对应：

- `TransformLink`
- `Pose`
- `skeletonRest`

### `mesh local skinning space`

这是运行时真正拿来做 skinning 的统一空间。

要求：

- 顶点在这个空间里
- joint bind/current pose 也在这个空间里

当前项目里，对应：

- `jointBindGlobalsModel`
- `inverseBindMatrices`
- `jointMatricesRestPose`

---

## 修改前：错误地把 `first Cluster.Transform` 当成公共 bind 基准

修改前，`FBXSkinningExtractor.extractSkinning()` 中的核心逻辑是：

- 读取每个 cluster 的 `Transform`
- 取**第一个** cluster 的 `Transform`
- 计算 `meshInvBase = inverse(meshBind)`
- 再用它把所有 `TransformLink` 投到 mesh local

这段实现的问题是：

- 它默认假设“第一个 cluster 的 `Transform`”可以代表整张 mesh
- 但后续日志证明这是假设错误

```swift
// File: GameEngine_Ver_1/SharedHost/Importers/FBX/FBXSkinningExtractor.swift
// Function: extractSkinning(doc:geometryId:skeleton:rigidMesh:)
// 功能说明：修改前错误地把首个 cluster.Transform 当成整张 mesh 的公共 bind 基准
guard let meshBindArr = node.firstChild(named: "Transform").flatMap(firstArrayDoubleOrFloat), meshBindArr.count >= 16 else {
    throw ExtractError.malformedCluster(clusterId: cid, reason: "missing Transform (mesh bind)")
}
guard let linkBindArr = node.firstChild(named: "TransformLink").flatMap(firstArrayDoubleOrFloat), linkBindArr.count >= 16 else {
    throw ExtractError.malformedCluster(clusterId: cid, reason: "missing TransformLink (joint bind)")
}

if layout == nil {
    let ref = skeleton.jointGlobalRest[jointIndex]
    let linkRow = mat4FromRowMajor16(linkBindArr)
    let linkCol = mat4FromColumnMajor16(linkBindArr)
    let errRow = linkBindError(linkRow, ref)
    let errCol = linkBindError(linkCol, ref)
    layout = (errCol < errRow) ? .columnMajor : .rowMajor
}

let meshBind: simd_float4x4 = {
    switch layout ?? .rowMajor {
    case .rowMajor: return mat4FromRowMajor16(meshBindArr)
    case .columnMajor: return mat4FromColumnMajor16(meshBindArr)
    }
}()
let linkBind: simd_float4x4 = {
    switch layout ?? .rowMajor {
    case .rowMajor: return mat4FromRowMajor16(linkBindArr)
    case .columnMajor: return mat4FromColumnMajor16(linkBindArr)
    }
}()

if meshInvBase == nil {
    meshBindBase = meshBind
    meshInvBase = simd_inverse(meshBind)
}

let meshInv = meshInvBase ?? simd_inverse(meshBind)
let jointBindModel = meshInv * linkBind
let invBindModel = simd_inverse(jointBindModel)
```

缺失 cluster bind 的 joint 也同样回退到了这套错误的基准上：

```swift
// File: GameEngine_Ver_1/SharedHost/Importers/FBX/FBXSkinningExtractor.swift
// Function: extractSkinning(doc:geometryId:skeleton:rigidMesh:)
// 功能说明：修改前缺失 bind 的 joint 也沿用首个 cluster.Transform 推导出的 meshInvBase
let meshInvFallback = meshInvBase ?? matrix_identity_float4x4
for j in 0..<jointCount where !didBind[j] {
    let restGlobal = skeleton.jointGlobalRest[j]
    let jointBindModel = meshInvFallback * restGlobal
    bindGlobals[j] = jointBindModel
    invBind[j] = simd_inverse(jointBindModel)
    didBind[j] = true
    jointsFilledFromSkeletonRest += 1
}
```

---

## 诊断日志：逐步把问题压缩到 bind 基准

为定位根因，在 `MotionEditorPhase1Runtime` 中陆续加入了三类日志：

- `FBXImportSkelDiag`
- `FBXMeshSpaceDiag`
- `FBXBindCompare`

它们分别负责：

- 对比 mesh / bind skeleton / animated skeleton 的 AABB
- 对比“原始 mesh 空间”和“通过 meshBindGlobal 变换后的空间”
- 对比 Phase 2 全局骨架投影与 Phase 3 mesh-local bind 的一致性

```swift
// File: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Functions: fbxLogImportedPreviewAlignmentDiag / fbxLogMeshSpaceDiag / fbxLogPhase2VsPhase3BindDiag
// 功能说明：日志用于确认问题究竟出在显示层、骨架全局层，还是 mesh-local bind 基准层
private func fbxLogMeshSpaceDiag(
    tools: MotionEditorToolState,
    entry: FbxPreviewMeshEntry,
    skin: FBXSkinningExtractor.SkinningData,
    tag: String
) {
    let meshLocalCorners = fbxBoundsCorners(min: entry.boundsMin, max: entry.boundsMax)
    let meshLocalCenter = fbxAabbCenter(min: entry.boundsMin, max: entry.boundsMax)
    let meshBindGlobal = simd_inverse(skin.meshInvBindGlobal)
    let modelMatrix = entry.modelGlobal * simd_float4x4.scaleUniform(fbxPreviewMeshScale)
    let modelWithMeshBind = modelMatrix * meshBindGlobal

    let bindLocalPos: [SIMD3<Float>] = skin.jointBindGlobalsModel.map { m in
        SIMD3<Float>(m.columns.3.x, m.columns.3.y, m.columns.3.z)
    }
    let bindLocalAabb = fbxAabbOfPoints(bindLocalPos)

    let meshBindGlobalPts = meshLocalCorners.map { fbxMulPoint(meshBindGlobal, $0) }
    let meshBindGlobalAabb = fbxAabbOfPoints(meshBindGlobalPts)

    let phase2GlobalPos: [SIMD3<Float>] = fbxGlobalSkeletonRestGlobalsModel.map { m in
        SIMD3<Float>(m.columns.3.x, m.columns.3.y, m.columns.3.z)
    }
    let phase2GlobalAabb = fbxAabbOfPoints(phase2GlobalPos)

    tools.appendFbxImportLogLine(
        "[FBXMeshSpaceDiag] rawMeshLocalAabb ..."
    )
    tools.appendFbxImportLogLine(
        "[FBXMeshSpaceDiag] bindLocalAabb ..."
    )
    tools.appendFbxImportLogLine(
        "[FBXMeshSpaceDiag] rawMeshViaMeshBindGlobalAabb ..."
    )
    tools.appendFbxImportLogLine(
        "[FBXMeshSpaceDiag] phase2SkeletonGlobalAabb ..."
    )
}
```

后来又加入 `FBXSkinSource`，把最底层的 cluster / pose 数据打印出来：

```swift
// File: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Function: fbxLogCachedSkinSourceDiag(tools:entry:tag:)
// 功能说明：把 extractor 层面的 cluster/pose/bind 来源诊断打印回 MotionEditor 日志面板
private func fbxLogCachedSkinSourceDiag(
    tools: MotionEditorToolState,
    entry: FbxPreviewMeshEntry,
    tag: String
) {
    guard let lines = fbxPreviewSkinSourceDiagByTempName[entry.name], !lines.isEmpty else {
        tools.appendFbxImportLogLine("[FBXSkinSource] tag=\\(tag) res=\\(entry.name) geoId=\\(entry.geometryId) diag=none")
        return
    }
    tools.appendFbxImportLogLine("[FBXSkinSource] tag=\\(tag) res=\\(entry.name) geoId=\\(entry.geometryId) lines=\\(lines.count)")
    for line in lines {
        tools.appendFbxImportLogLine("[FBXSkinSource] tag=\\(tag) res=\\(entry.name) \\(line)")
    }
}
```

最终，日志把问题压缩为一句话：

- `TransformLink / Pose / skeletonRest` 是对的
- `Cluster.Transform` 不是 geometry 级别的公共 bind 基准
- 真正错的是 `meshInvBindGlobal` 的来源

---

## 修改后：改用 geometryModel 对应的 bind/global 矩阵

最终修改的原则是：

- 保留顶点继续使用 `Geometry/Vertices` 的原始空间
- 不再使用 `first Cluster.Transform` 作为整张 mesh 的公共 bind 基准
- 改为解析 `geometryId -> geometryModelId -> geometryBindGlobal`
- 优先使用 `Pose[geometryModelId]`
- 如果拿不到，再回退到 `FBXModelPlacementExtractor.modelGlobalById`
- 最后才退回旧的 `first Cluster.Transform`

### 修改后核心结构

先新增正式的 geometry bind 解析结构和说明：

```swift
// File: GameEngine_Ver_1/SharedHost/Importers/FBX/FBXSkinningExtractor.swift
// Types: DeformerNode / GeometryBindResolution / SkinningData
// 功能说明：为 geometry 级别的 bind/global 解析提供正式结构，并把 meshInvBindGlobal 的语义从“首 cluster.Transform”改为“geometry 绑定基准”
private struct DeformerNode {
    var id: Int64
    var name: String
    var type: String // "Skin" / "Cluster" / etc
    var node: FBXNode
}

private struct GeometryBindResolution {
    var geometryModelId: Int64?
    var geometryBindGlobal: simd_float4x4
    var source: String
}

struct SkinningData: Equatable {
    var jointParents: [Int]
    /// Preferred source is the Geometry's bound `Model` pose/global matrix.
    /// Legacy fallback uses the first Cluster `Transform` only when no better
    /// geometry bind/global can be resolved from the FBX.
    var meshInvBindGlobal: simd_float4x4
    var jointBindGlobalsModel: [simd_float4x4]
    var inverseBindMatrices: [simd_float4x4]
    var jointMatricesRestPose: [simd_float4x4]
    // ... diagnostics ...
}
```

### 修改后核心计算

先从 `TransformLink` 判定矩阵布局，再解析 geometry bind 基准，最后统一把所有 joint bind 投到 mesh local：

```swift
// File: GameEngine_Ver_1/SharedHost/Importers/FBX/FBXSkinningExtractor.swift
// Function: extractSkinning(doc:geometryId:skeleton:rigidMesh:)
// 功能说明：修改后先解析 geometry 级别 bind/global，再统一换算 jointBindGlobalsModel
for cid in clusterIds {
    guard let dn = deformerById[cid] else { continue }
    let linked: [Int64] = ((toListByFrom[cid] ?? []) + (fromListByTo[cid] ?? []))
    guard let linkModelId = linked.first(where: { jointIndexByModelId[$0] != nil }),
          let jointIndex = jointIndexByModelId[linkModelId],
          let linkBindArr = dn.node.firstChild(named: "TransformLink").flatMap(firstArrayDoubleOrFloat),
          linkBindArr.count >= 16 else { continue }
    let ref = skeleton.jointGlobalRest[jointIndex]
    let linkRow = mat4FromRowMajor16(linkBindArr)
    let linkCol = mat4FromColumnMajor16(linkBindArr)
    let errRow = linkBindError(linkRow, ref)
    let errCol = linkBindError(linkCol, ref)
    layout = (errCol < errRow) ? .columnMajor : .rowMajor
    break
}
let resolvedLayout = layout ?? .rowMajor
let geometryBind = try resolveGeometryBindGlobal(
    doc: doc,
    geometryId: geometryId,
    layout: resolvedLayout,
    clusterIds: clusterIds,
    deformerById: deformerById,
    toListByFrom: toListByFrom,
    fromListByTo: fromListByTo
)
let meshInvBindGlobal = simd_inverse(geometryBind.geometryBindGlobal)

for cid in clusterIds {
    // 省略 Cluster -> joint link 与 weights 收集代码
    guard let linkBindArr = node.firstChild(named: "TransformLink").flatMap(firstArrayDoubleOrFloat), linkBindArr.count >= 16 else {
        throw ExtractError.malformedCluster(clusterId: cid, reason: "missing TransformLink (joint bind)")
    }
    let linkBind: simd_float4x4 = {
        switch resolvedLayout {
        case .rowMajor: return mat4FromRowMajor16(linkBindArr)
        case .columnMajor: return mat4FromColumnMajor16(linkBindArr)
        }
    }()

    // 修改后：统一使用 geometry-wide bind basis
    let jointBindModel = meshInvBindGlobal * linkBind
    let invBindModel = simd_inverse(jointBindModel)
    bindGlobals[jointIndex] = jointBindModel
    invBind[jointIndex] = invBindModel
}
```

### 修改后 fallback 也统一到同一基准

这样即使某些 joint 没有 cluster bind，也不会再回退到错误的首 cluster 基准：

```swift
// File: GameEngine_Ver_1/SharedHost/Importers/FBX/FBXSkinningExtractor.swift
// Function: extractSkinning(doc:geometryId:skeleton:rigidMesh:)
// 功能说明：修改后缺失 bind 的 joint 也统一走 geometry bind 基准，而不是首 cluster.Transform
for j in 0..<jointCount where !didBind[j] {
    let restGlobal = skeleton.jointGlobalRest[j]
    let jointBindModel = meshInvBindGlobal * restGlobal
    bindGlobals[j] = jointBindModel
    invBind[j] = simd_inverse(jointBindModel)
    didBind[j] = true
    jointsFilledFromSkeletonRest += 1
}
```

### 修改后新增的正式 helper

新增了两个关键 helper：

- `resolveGeometryModelId`
- `resolveGeometryBindGlobal`

它们把之前只存在于诊断路径里的“geometry bind 解析”变成了正式导入逻辑的一部分。

```swift
// File: GameEngine_Ver_1/SharedHost/Importers/FBX/FBXSkinningExtractor.swift
// Functions: resolveGeometryModelId / resolveGeometryBindGlobal
// 功能说明：优先使用 geometryModel 对应 Pose 作为公共 bind 基准，不存在时再 fallback
private static func resolveGeometryModelId(
    doc: FBXDocument,
    geometryId: Int64,
    toListByFrom: [Int64: [Int64]],
    fromListByTo: [Int64: [Int64]]
) -> Int64? {
    if let placement = try? FBXModelPlacementExtractor.extractPlacement(doc: doc),
       let modelId = placement.modelIdByGeometryId[geometryId] {
        return modelId
    }
    guard let objects = doc.findFirst(path: ["Objects"]) else { return nil }
    let modelIds = Set(objects.children(named: "Model").compactMap { firstInt64($0.properties) })
    return ((toListByFrom[geometryId] ?? []) + (fromListByTo[geometryId] ?? [])).first { modelIds.contains($0) }
}

private static func resolveGeometryBindGlobal(
    doc: FBXDocument,
    geometryId: Int64,
    layout: MatrixLayout,
    clusterIds: [Int64],
    deformerById: [Int64: DeformerNode],
    toListByFrom: [Int64: [Int64]],
    fromListByTo: [Int64: [Int64]]
) throws -> GeometryBindResolution {
    let geometryModelId = resolveGeometryModelId(
        doc: doc,
        geometryId: geometryId,
        toListByFrom: toListByFrom,
        fromListByTo: fromListByTo
    )
    let poseMatrixByNodeId = loadPoseMatrices(doc: doc, layout: layout)
    if let geometryModelId, let pose = poseMatrixByNodeId[geometryModelId] {
        return GeometryBindResolution(
            geometryModelId: geometryModelId,
            geometryBindGlobal: pose,
            source: "poseGeometryModel"
        )
    }
    if let geometryModelId,
       let placement = try? FBXModelPlacementExtractor.extractPlacement(doc: doc),
       let modelGlobal = placement.modelGlobalById[geometryModelId] {
        return GeometryBindResolution(
            geometryModelId: geometryModelId,
            geometryBindGlobal: modelGlobal,
            source: "placementModelGlobalFallback"
        )
    }
    for cid in clusterIds {
        guard let meshBindArr = deformerById[cid]?.node.firstChild(named: "Transform").flatMap(firstArrayDoubleOrFloat),
              meshBindArr.count >= 16 else { continue }
        return GeometryBindResolution(
            geometryModelId: geometryModelId,
            geometryBindGlobal: decodeMatrix(meshBindArr, layout: layout),
            source: "legacyFirstClusterTransformFallback"
        )
    }
    throw ExtractError.malformedCluster(clusterId: clusterIds.first ?? -1, reason: "unable to resolve geometry bind/global for Geometry(\\(geometryId))")
}
```

### 修改后诊断摘要

`FBXSkinSource` 的 summary 也升级了，现在会明确告诉当前 geometry bind 的来源：

```swift
// File: GameEngine_Ver_1/SharedHost/Importers/FBX/FBXSkinningExtractor.swift
// Function: makeBindingDiagnostics(doc:geometryId:skeleton:maxClusters:)
// 功能说明：修改后诊断摘要会直接打印 geometryBindSource 与选中的 geometryBind 矩阵
let poseMatrixByNodeId = loadPoseMatrices(doc: doc, layout: layout)
let geometryBind = try? resolveGeometryBindGlobal(
    doc: doc,
    geometryId: geometryId,
    layout: layout,
    clusterIds: clusterIds,
    deformerById: deformerById,
    toListByFrom: toListByFrom,
    fromListByTo: fromListByTo
)

lines.append(
    "summary geoId=\\(geometryId) geometryModelId=... geometryBindSource=\\(geometryBind?.source ?? \"unresolved\") ..."
)
if let geometryBind {
    lines.append("geometryBind selected{\\(fmtMatBasisAndT(geometryBind.geometryBindGlobal))}")
}
if let firstMeshBind {
    lines.append("clusterMeshBind first{\\(fmtMatBasisAndT(firstMeshBind))}")
    if let geometryBind {
        lines.append(
            "clusterMeshBindVsGeometryBind delta{\\(fmtMatDelta(firstMeshBind, geometryBind.geometryBindGlobal))}"
        )
    }
}
```

---

## 设计结果与预期效果

改完后，系统的含义变成：

- 顶点仍然在 `Geometry` 原始空间
- 骨骼 bind pose 仍然来自 `TransformLink / Pose / skeletonRest`
- 但它们现在会被统一投到**同一个 geometry 级别的正确公共 bind 基准**上

因此预期效果是：

- `skinned preview` 打开后，rest pose 下 mesh 与骨骼重新对齐
- 切换不同 preview mesh 时，不再因为“首 cluster.Transform 不同”而切换到另一套错误参考系
- `FBXBindCompare` 仍然应该保持接近 `0`
- `FBXMeshSpaceDiag` 中 `bindLocalAabb` 应该开始更接近 `rawMeshLocalAabb`
- `FBXSkinSource` 的 summary 会优先显示 `geometryBindSource=poseGeometryModel`

---

## 当前状态

本次只做了根因修复与诊断升级，没有做以下事情：

- 没有删除现有日志
- 没有修改 `Renderer` 的消费协议
- 没有提交 git commit

如果后续验证中仍存在个别 FBX 异常，则下一步应优先检查：

- `Pose[geometryModelId]` 是否缺失
- `placement.modelGlobalById` 作为 fallback 时是否受 `PreRotation / PostRotation / Geometric*` 影响
- 特殊 FBX 是否存在多重 `Geometry -> Model` 绑定
