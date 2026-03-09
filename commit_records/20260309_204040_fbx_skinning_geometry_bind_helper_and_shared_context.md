# 20260309_204040_fbx_skinning_geometry_bind_helper_and_shared_context

## 背景

这次修改继续推进 `Phase 3` 的 `1 + 2`：

- 在 `FBXSkinningExtractor` 中把 `geometryModelId / geometryBindGlobal` 的解析收成正式 helper
- 把导入主链和 diagnostics 主链统一到同一套图解析与 bind 解析链路

本轮只修改了：

- `GameEngine_Ver_1/SharedHost/Importers/FBX/FBXSkinningExtractor.swift`

## 1. 抽出共享的图解析上下文，避免主链和 diagnostics 各自重复拼装

### 修改前

`extractSkinning(...)` 和 `makeBindingDiagnostics(...)` 都各自重新解析一遍：

- `Model -> name`
- `Deformer -> node`
- `OO Connections`
- `Geometry -> Skin`
- `Skin -> Cluster`

这样的问题是：

- 同一份 FBX 图结构被解析两遍
- 真正的 bind 真源已经往 `geometryBindGlobal` 收了，但 diagnostics 侧仍然有自己的一套重复推导

```swift
// GameEngine_Ver_1/SharedHost/Importers/FBX/FBXSkinningExtractor.swift
// 函数: extractSkinning(...)
// 修改前: 主链内联构建 deformerById / toListByFrom / fromListByTo
// 功能注释: 这里直接在主链里拼装图结构，后面的 diagnostics 也有一份几乎重复的代码
let deformers = objects.children(named: "Deformer")
guard !deformers.isEmpty else { throw ExtractError.noDeformers }

var deformerById: [Int64: DeformerNode] = [:]
deformerById.reserveCapacity(deformers.count)
for d in deformers {
    guard let id = firstInt64(d.properties) else { continue }
    let name = sanitizeName(firstString(d.properties) ?? "Deformer(\\(id))")
    let type = secondString(d.properties) ?? ""
    deformerById[id] = DeformerNode(id: id, name: name, type: type, node: d)
}

var toListByFrom: [Int64: [Int64]] = [:]
toListByFrom.reserveCapacity(conns.children.count)
var fromListByTo: [Int64: [Int64]] = [:]
fromListByTo.reserveCapacity(conns.children.count)
for c in conns.children {
    guard c.name == "C" else { continue }
    guard let conn = parseConnection(c), conn.kind == "OO" else { continue }
    toListByFrom[conn.fromId, default: []].append(conn.toId)
    fromListByTo[conn.toId, default: []].append(conn.fromId)
}
```

```swift
// GameEngine_Ver_1/SharedHost/Importers/FBX/FBXSkinningExtractor.swift
// 函数: makeBindingDiagnostics(...)
// 修改前: diagnostics 再重复拼一套 modelNameById / deformerById / OO adjacency
// 功能注释: 这会导致日志路径和正式导入路径容易逐渐漂移
let models = objects.children(named: "Model")
let deformers = objects.children(named: "Deformer")
var modelNameById: [Int64: String] = [:]
modelNameById.reserveCapacity(models.count)
for m in models {
    guard let id = firstInt64(m.properties) else { continue }
    let name = sanitizeName(firstString(m.properties) ?? "Model(\\(id))")
    let type = secondString(m.properties) ?? ""
    modelNameById[id] = type.isEmpty ? name : "\\(name):\\(type)"
}

var deformerById: [Int64: DeformerNode] = [:]
deformerById.reserveCapacity(deformers.count)
// ... 后面继续重复解析 Connections 与 cluster/joint 对应关系 ...
```

### 修改后

新增了共享上下文 `SkinningGraphContext` 和一组共享 helper，让主链和 diagnostics 使用同一套图解析结果：

```swift
// GameEngine_Ver_1/SharedHost/Importers/FBX/FBXSkinningExtractor.swift
// 函数: SkinningGraphContext, buildSkinningGraphContext(...), skinIds(...), clusterIds(...), linkedJointInfo(...)
// 修改后: 把图结构、名字表、连接表、placement 收成共享解析上下文
private struct SkinningGraphContext {
    var modelNameById: [Int64: String]
    var deformerById: [Int64: DeformerNode]
    var toListByFrom: [Int64: [Int64]]
    var fromListByTo: [Int64: [Int64]]
    var placement: FBXModelPlacementExtractor.Placement?
}

private static func buildSkinningGraphContext(
    objects: FBXNode,
    conns: FBXNode,
    doc: FBXDocument
) -> SkinningGraphContext {
    // 功能注释: 统一收敛 Model 名字、Deformer 表、OO 连接图、placement fallback
    // 这样 extractSkinning 与 makeBindingDiagnostics 共用同一份图解析结果
    // ... 省略中间构建细节 ...
    return SkinningGraphContext(
        modelNameById: modelNameById,
        deformerById: deformerById,
        toListByFrom: toListByFrom,
        fromListByTo: fromListByTo,
        placement: try? FBXModelPlacementExtractor.extractPlacement(doc: doc)
    )
}

private static func skinIds(
    for geometryId: Int64,
    context: SkinningGraphContext
) -> [Int64] { /* ... */ }

private static func clusterIds(
    for skinId: Int64,
    context: SkinningGraphContext
) -> [Int64] { /* ... */ }

private static func linkedJointInfo(
    clusterId: Int64,
    jointIndexByModelId: [Int64: Int],
    context: SkinningGraphContext
) -> (modelId: Int64, jointIndex: Int)? { /* ... */ }
```

## 2. 把 `geometryModelId / geometryBindGlobal` 真正收成 formal helper

### 修改前

虽然文件里已经有 `GeometryBindResolution` 的形状，但 diagnostics 和主链没有完整共用一套 formal helper 输入，`geometryModelId` 的解析也还是更偏“就地推导”。

```swift
// GameEngine_Ver_1/SharedHost/Importers/FBX/FBXSkinningExtractor.swift
// 函数: makeBindingDiagnostics(...)
// 修改前: geometryModelId 在 diagnostics 侧还是自己从连接图里直接挑
let geometryModelId: Int64? = ((toListByFrom[geometryId] ?? []) + (fromListByTo[geometryId] ?? [])).first {
    modelNameById[$0] != nil
}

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
```

### 修改后

现在 `resolveGeometryModelId(...)` 和 `resolveGeometryBindGlobal(...)` 都正式只吃共享上下文：

- `geometryModelId` 优先用 `placement.modelIdByGeometryId`
- `geometryBindGlobal` 优先用 `Pose[geometryModelId]`
- 然后才退到 `placement.modelGlobalById`
- 最后才退到 `legacyFirstClusterTransformFallback`

```swift
// GameEngine_Ver_1/SharedHost/Importers/FBX/FBXSkinningExtractor.swift
// 函数: resolveGeometryModelId(...), resolveGeometryBindGlobal(...)
// 修改后: geometry bind 解析正式统一为 Pose -> placement -> legacy cluster transform fallback
private static func resolveGeometryModelId(
    geometryId: Int64,
    context: SkinningGraphContext
) -> Int64? {
    if let modelId = context.placement?.modelIdByGeometryId[geometryId] {
        return modelId
    }
    let modelIds = Set(context.modelNameById.keys)
    return ((context.toListByFrom[geometryId] ?? []) + (context.fromListByTo[geometryId] ?? [])).first { modelIds.contains($0) }
}

private static func resolveGeometryBindGlobal(
    geometryId: Int64,
    context: SkinningGraphContext,
    poseMatrixByNodeId: [Int64: simd_float4x4],
    clusterIds: [Int64],
    layout: MatrixLayout
) throws -> GeometryBindResolution {
    let geometryModelId = resolveGeometryModelId(geometryId: geometryId, context: context)
    if let geometryModelId, let pose = poseMatrixByNodeId[geometryModelId] {
        return GeometryBindResolution(
            geometryModelId: geometryModelId,
            geometryBindGlobal: pose,
            source: "poseGeometryModel"
        )
    }
    if let geometryModelId,
       let modelGlobal = context.placement?.modelGlobalById[geometryModelId] {
        return GeometryBindResolution(
            geometryModelId: geometryModelId,
            geometryBindGlobal: modelGlobal,
            source: "placementModelGlobalFallback"
        )
    }
    for cid in clusterIds {
        guard let meshBindArr = context.deformerById[cid]?.node.firstChild(named: "Transform").flatMap(firstArrayDoubleOrFloat),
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

## 3. `extractSkinning(...)` 主链改成完全走共享 helper

### 修改前

`extractSkinning(...)` 虽然已经不再直接把 `first Cluster.Transform` 当主链真源，但它自己仍然重复维护一套：

- deformer 图解析
- geometry -> skin / skin -> cluster 查询
- cluster -> joint 映射
- 局部 `linkBindError(...)`

```swift
// GameEngine_Ver_1/SharedHost/Importers/FBX/FBXSkinningExtractor.swift
// 函数: extractSkinning(...)
// 修改前: 主链仍保留一大段局部图解析和局部 helper
var layout: MatrixLayout? = nil

@inline(__always)
func linkBindError(_ m: simd_float4x4, _ ref: simd_float4x4) -> Double {
    // 功能注释: 这里是 extractSkinning 内联的局部版本，文件尾部其实还有一份同名静态 helper
    // ... 省略实现 ...
}

for cid in clusterIds {
    guard let dn = deformerById[cid] else { continue }
    let linked: [Int64] = ((toListByFrom[cid] ?? []) + (fromListByTo[cid] ?? []))
    guard let linkModelId = linked.first(where: { jointIndexByModelId[$0] != nil }),
          let jointIndex = jointIndexByModelId[linkModelId],
          let linkBindArr = dn.node.firstChild(named: "TransformLink").flatMap(firstArrayDoubleOrFloat),
          linkBindArr.count >= 16 else { continue }
    // ...
}
```

### 修改后

现在 `extractSkinning(...)` 开头就先构建 `context`，后续统一走共享 helper：

```swift
// GameEngine_Ver_1/SharedHost/Importers/FBX/FBXSkinningExtractor.swift
// 函数: extractSkinning(...)
// 修改后: 主链改为共享上下文 + 共享 geometry bind helper，局部 linkBindError 被移除
let context = buildSkinningGraphContext(objects: objects, conns: conns, doc: doc)
guard !context.deformerById.isEmpty else { throw ExtractError.noDeformers }

let skinIds = skinIds(for: geometryId, context: context)
guard let skinId = skinIds.first else { throw ExtractError.noSkinForGeometry(geoId: geometryId) }

let clusterIds = clusterIds(for: skinId, context: context)
guard !clusterIds.isEmpty else { throw ExtractError.noClustersForSkin(skinId: skinId) }

for cid in clusterIds {
    guard let dn = context.deformerById[cid],
          let info = linkedJointInfo(clusterId: cid, jointIndexByModelId: jointIndexByModelId, context: context),
          let linkBindArr = dn.node.firstChild(named: "TransformLink").flatMap(firstArrayDoubleOrFloat),
          linkBindArr.count >= 16 else { continue }
    let ref = skeleton.jointGlobalRest[info.jointIndex]
    let linkRow = mat4FromRowMajor16(linkBindArr)
    let linkCol = mat4FromColumnMajor16(linkBindArr)
    let errRow = linkBindError(linkRow, ref)
    let errCol = linkBindError(linkCol, ref)
    layout = (errCol < errRow) ? .columnMajor : .rowMajor
    break
}

let poseMatrixByNodeId = loadPoseMatrices(doc: doc, layout: resolvedLayout)
let geometryBind = try resolveGeometryBindGlobal(
    geometryId: geometryId,
    context: context,
    poseMatrixByNodeId: poseMatrixByNodeId,
    clusterIds: clusterIds,
    layout: resolvedLayout
)
```

## 4. 主链 bind 基准与 missing bind fallback 保持统一

### 修改前

这一块之前已经切到正确方向，但缺少“主链和 diagnostics 共用同一前置解析”的正式收口说明。

```swift
// GameEngine_Ver_1/SharedHost/Importers/FBX/FBXSkinningExtractor.swift
// 函数: extractSkinning(...)
// 修改前: joint bind 与 missing bind fallback 已经基于 meshInvBindGlobal，但其前置解析链仍未完全共享化
let meshInvBindGlobal = simd_inverse(geometryBind.geometryBindGlobal)

let jointBindModel = meshInvBindGlobal * linkBind
let invBindModel = simd_inverse(jointBindModel)

for j in 0..<jointCount where !didBind[j] {
    let restGlobal = skeleton.jointGlobalRest[j]
    let jointBindModel = meshInvBindGlobal * restGlobal
    bindGlobals[j] = jointBindModel
    invBind[j] = simd_inverse(jointBindModel)
}
```

### 修改后

这轮之后，这条链在实现上也正式稳定下来了：

```swift
// GameEngine_Ver_1/SharedHost/Importers/FBX/FBXSkinningExtractor.swift
// 函数: extractSkinning(...)
// 修改后: 公共 bind 基准固定为 geometryBindGlobal；Cluster.Transform 只剩 fallback/诊断用途
let meshInvBindGlobal = simd_inverse(geometryBind.geometryBindGlobal)

// 功能注释: 把 joint 的 bind/global 从 FBX 全局空间投到 mesh MODEL space
let jointBindModel = meshInvBindGlobal * linkBind
let invBindModel = simd_inverse(jointBindModel)

// 功能注释: 对缺失 cluster bind 的 joint，统一使用 skeleton rest global 经过同一 meshInvBindGlobal 转换
for j in 0..<jointCount where !didBind[j] {
    let restGlobal = skeleton.jointGlobalRest[j]
    let jointBindModel = meshInvBindGlobal * restGlobal
    bindGlobals[j] = jointBindModel
    invBind[j] = simd_inverse(jointBindModel)
}
```

## 5. diagnostics 路径也改成复用同一套 geometry bind 解析

### 修改前

`makeBindingDiagnostics(...)` 中用于挑重点 cluster、显示 model 名称、输出 geometry bind source 的逻辑，仍有多处直接依赖局部变量和旧签名 helper。

```swift
// GameEngine_Ver_1/SharedHost/Importers/FBX/FBXSkinningExtractor.swift
// 函数: makeBindingDiagnostics(...)
// 修改前: diagnostics 继续吃本地 deformerById / modelNameById / 旧 linkedJointInfo 调用方式
let geometryModelName = geometryModelId.flatMap { modelNameById[$0] } ?? "nil"

if let cid = clusterIds.first(where: { linkedJointInfo(clusterId: $0)?.modelId == targetModelId }),
   !interestingClusterIds.contains(cid) {
    interestingClusterIds.append(cid)
}

guard let meshBindArr = deformerById[cid]?.node.firstChild(named: "Transform").flatMap(firstArrayDoubleOrFloat),
      meshBindArr.count >= 16 else { continue }
```

### 修改后

现在 diagnostics 也统一改成依赖 `context`：

```swift
// GameEngine_Ver_1/SharedHost/Importers/FBX/FBXSkinningExtractor.swift
// 函数: makeBindingDiagnostics(...)
// 修改后: diagnostics 与 extractSkinning 共享同一套 model/deformer/connection/bind 解析上下文
let context = buildSkinningGraphContext(objects: objects, conns: conns, doc: doc)
let geometryModelId = resolveGeometryModelId(geometryId: geometryId, context: context)

let geometryModelName = geometryModelId.flatMap { context.modelNameById[$0] } ?? "nil"

if let cid = clusterIds.first(where: {
    linkedJointInfo(clusterId: $0, jointIndexByModelId: jointIndexByModelId, context: context)?.modelId == targetModelId
}),
   !interestingClusterIds.contains(cid) {
    interestingClusterIds.append(cid)
}

guard let meshBindArr = context.deformerById[cid]?.node.firstChild(named: "Transform").flatMap(firstArrayDoubleOrFloat),
      meshBindArr.count >= 16 else { continue }
```

## 验证

- 已对 `GameEngine_Ver_1/SharedHost/Importers/FBX/FBXSkinningExtractor.swift` 运行 `ReadLints`
- 结果：没有新增 lint 错误
- 代码级确认结果：
  - `meshInvBindGlobal = simd_inverse(geometryBind.geometryBindGlobal)`
  - `jointBindModel = meshInvBindGlobal * linkBind`
  - missing bind fallback 为 `meshInvBindGlobal * restGlobal`
  - `Cluster.Transform` 只保留为 `legacyFirstClusterTransformFallback`

## 当前结论

这轮修改把 `Phase 3` 的导入层 `1 + 2` 真正收口到了同一套 formal helper：

- `extractSkinning(...)` 和 `makeBindingDiagnostics(...)` 不再各自维护一份图解析
- `geometryModelId / geometryBindGlobal` 的解析链正式统一为 `Pose -> placement -> legacy Cluster.Transform`
- `Cluster.Transform` 不再是主链真源，只剩 fallback 与诊断用途
- `SkinningData` 消费协议未变，后续可以直接继续做 `3 + 4`
