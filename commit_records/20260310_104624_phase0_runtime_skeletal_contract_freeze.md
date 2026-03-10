# 20260310_104624_phase0_runtime_skeletal_contract_freeze

## 背景

这次修改对应 `FBX/glb` 在 `MotionEditor` 内运行时归一方案的 `Phase 0`。

目标不是改运行时行为，而是先把后续归一要对齐的运行时合同和空间语义正式冻结下来，避免后面继续边做边改字段含义。

本轮只修改了：

- `GameEngine_Ver_1/SharedHost/Assets/ImportedSkeletonAssetFacts.swift`

## 时间戳来源

```bash
# command: date +"%Y%m%d_%H%M%S"
date +"%Y%m%d_%H%M%S"
```

执行结果：`20260310_104624`

## 修改 1：在现有 imported facts 旁边补齐目标 runtime 合同类型

### 修改前

文件里只有当前 imported `FBX` 路径正在使用的最小结构：

- `ImportedSkeletonAssetHandle`
- `ImportedSkeletonAssetMeshEntry`
- `ImportedMeshSkinningFacts`
- `ImportedSkeletonAssetFacts`

也就是说，代码里还没有一份“目标运行时统一合同”的正式类型定义，后续归一仍停留在设计层面。

```swift
// GameEngine_Ver_1/SharedHost/Assets/ImportedSkeletonAssetFacts.swift
// scope: top-level type definitions
// 修改前：只有 imported FBX 当前路径使用的最小资产结构，还没有目标 runtime 合同类型
import simd

struct ImportedSkeletonAssetHandle: Hashable, Equatable, CustomStringConvertible {
    var rawValue: String

    var description: String { rawValue }
}

typealias ImportedSkeletonDebugFacts = GltfSkeletonDebugLoader.SkeletonDebugData
typealias ImportedMeshSkinningCore = FBXSkinningExtractor.SkinningData

struct ImportedSkeletonAssetMeshEntry: Equatable {
    var meshName: String
    var meshResource: RenderMeshResource
    var geometryId: Int64
    var modelId: Int64?
    var modelName: String?
    var modelGlobal: simd_float4x4
}

struct ImportedMeshSkinningFacts: Equatable {
    var meshResource: RenderMeshResource
    var geometryId: Int64
    var skinning: ImportedMeshSkinningCore
}

struct ImportedSkeletonAssetFacts {
    var handle: ImportedSkeletonAssetHandle
    var skeletonDebug: ImportedSkeletonDebugFacts
    var meshEntries: [ImportedSkeletonAssetMeshEntry]
    var skinningByMeshResource: [RenderMeshResource: ImportedMeshSkinningFacts]
}
```

### 修改后

在同一文件中新增了 5 个目标合同类型：

- `RuntimeSkeletalAssetHandle`
- `RuntimeSkeletonFacts`
- `RuntimeMeshSkinningFacts`
- `RuntimeSkeletalAssetMeshEntry`
- `RuntimeSkeletalAssetFacts`

这样后续 `Phase 1+` 就可以围绕正式类型推进，而不是继续把“统一合同”隐含在注释和讨论里。

```swift
// GameEngine_Ver_1/SharedHost/Assets/ImportedSkeletonAssetFacts.swift
// scope: top-level type definitions
// 修改后：补齐 MotionEditor 侧目标 runtime skeletal asset 合同
import simd

typealias RuntimeSkeletalAssetHandle = ImportedSkeletonAssetHandle

struct RuntimeSkeletonFacts: Equatable {
    var jointNodes: [Int]
    var jointParents: [Int]
    var jointBindPositionsModel: [SIMD3<Float>]
    var jointBindGlobalsModel: [simd_float4x4]
}

struct RuntimeMeshSkinningFacts: Equatable {
    var jointParents: [Int]
    var assetToMeshBindTransform: simd_float4x4
    var jointBindGlobalsModel: [simd_float4x4]
    var inverseBindMatrices: [simd_float4x4]
    var jointMatricesRestPose: [simd_float4x4]
}

struct RuntimeSkeletalAssetMeshEntry: Equatable {
    var meshName: String
    var meshResource: RenderMeshResource
    var modelGlobal: simd_float4x4
}

struct RuntimeSkeletalAssetFacts: Equatable {
    var handle: RuntimeSkeletalAssetHandle
    var skeleton: RuntimeSkeletonFacts
    var meshEntries: [RuntimeSkeletalAssetMeshEntry]
    var skinningByMeshResource: [RenderMeshResource: RuntimeMeshSkinningFacts]
}
```

## 修改 2：把空间语义直接写进类型注释

### 修改前

旧结构能表达数据，但还没有把“asset-level skeleton 空间”和“per-mesh skinning 空间”的边界写死。

这会导致后续实现时继续出现：

- 哪个字段是 asset/global skeleton space
- 哪个字段是 mesh MODEL space
- 哪个矩阵负责 asset skeleton 到 mesh bind space 的桥接

这些问题只能靠上下文推断。

```swift
// GameEngine_Ver_1/SharedHost/Assets/ImportedSkeletonAssetFacts.swift
// scope: type comments around imported structures
// 修改前：只描述 imported facts 的最小用途，没有冻结统一 runtime 空间语义
/// Minimal imported skeletal asset facts for the Phase 0/1 MotionEditor path.
///
/// The model is intentionally small:
/// - one asset-level skeleton
/// - many mesh entries
/// - one skinning payload per mesh
struct ImportedSkeletonAssetFacts {
    var handle: ImportedSkeletonAssetHandle
    var skeletonDebug: ImportedSkeletonDebugFacts
    var meshEntries: [ImportedSkeletonAssetMeshEntry]
    var skinningByMeshResource: [RenderMeshResource: ImportedMeshSkinningFacts]
}
```

### 修改后

新类型的注释里，直接把运行时空间合同写清楚了：

- `RuntimeSkeletonFacts` 是 **asset bind/model space**
- `RuntimeMeshSkinningFacts` 是 **mesh MODEL space**
- `assetToMeshBindTransform` 负责 asset skeleton 到 mesh bind space 的转换
- 当前 `FBX` 路径中该字段就是 `meshInvBindGlobal`
- 当前 `glb` 目标语义中该字段应为单位矩阵

```swift
// GameEngine_Ver_1/SharedHost/Assets/ImportedSkeletonAssetFacts.swift
// scope: comments for RuntimeSkeletonFacts / RuntimeMeshSkinningFacts
// 修改后：显式冻结 asset-level skeleton 与 per-mesh skinning 的空间语义
/// Asset-level skeleton facts shared by all meshes of one skeletal asset.
///
/// Space contract:
/// - `jointBindPositionsModel` / `jointBindGlobalsModel` live in the ASSET bind/model space.
/// - This is the common skeleton truth before any per-mesh bind-space adaptation is applied.
/// - Per-mesh GPU skinning must not consume these facts directly when the mesh lives in a
///   different bind/model space; it must first go through `RuntimeMeshSkinningFacts`.
struct RuntimeSkeletonFacts: Equatable {
    var jointNodes: [Int]
    var jointParents: [Int]
    var jointBindPositionsModel: [SIMD3<Float>]
    var jointBindGlobalsModel: [simd_float4x4]
}

/// Per-mesh skinning facts that adapt one asset-level skeleton into the mesh MODEL space.
///
/// Space contract:
/// - `assetToMeshBindTransform` converts an asset-level bind/global joint transform into the
///   current mesh MODEL bind space.
/// - For current FBX extraction this is exactly `meshInvBindGlobal`.
/// - For current GLB assets the expected value is identity because skeleton and mesh already
///   share the same MODEL space.
/// - `jointBindGlobalsModel`, `inverseBindMatrices`, and `jointMatricesRestPose` are all in
///   the mesh MODEL space that the GPU skinning path consumes.
struct RuntimeMeshSkinningFacts: Equatable {
    var jointParents: [Int]
    var assetToMeshBindTransform: simd_float4x4
    var jointBindGlobalsModel: [simd_float4x4]
    var inverseBindMatrices: [simd_float4x4]
    var jointMatricesRestPose: [simd_float4x4]
}
```

## 修改 3：把运行时主合同和导入期诊断字段分开

### 修改前

当前 `ImportedSkeletonAssetMeshEntry` 里混放了两类信息：

- 运行时真正需要消费的字段
- 仅用于导入关联和诊断的 `FBX` 源字段

```swift
// GameEngine_Ver_1/SharedHost/Assets/ImportedSkeletonAssetFacts.swift
// scope: ImportedSkeletonAssetMeshEntry
// 修改前：运行时字段与 FBX 源诊断字段混在同一结构里
struct ImportedSkeletonAssetMeshEntry: Equatable {
    var meshName: String
    var meshResource: RenderMeshResource
    var geometryId: Int64
    var modelId: Int64?
    var modelName: String?
    var modelGlobal: simd_float4x4
}
```

### 修改后

这次没有删除旧字段，但新增了 `RuntimeSkeletalAssetMeshEntry`，专门只保留运行时主合同需要的内容：

- `meshName`
- `meshResource`
- `modelGlobal`

这样后续可以在不破坏现有 imported 路径的前提下，逐步把 `geometryId/modelId/modelName` 降级为导入期元数据。

```swift
// GameEngine_Ver_1/SharedHost/Assets/ImportedSkeletonAssetFacts.swift
// scope: RuntimeSkeletalAssetMeshEntry
// 修改后：运行时 mesh entry 只保留主合同字段，源格式诊断字段不进入正式合同
struct RuntimeSkeletalAssetMeshEntry: Equatable {
    var meshName: String
    var meshResource: RenderMeshResource
    var modelGlobal: simd_float4x4
}
```

## 修改 4：增加从当前 imported 结构到目标 runtime 合同的桥接转换

### 修改前

虽然 imported 结构已经能承载当前 `FBX` 运行时链路，但还没有一个显式入口，能把它投影成将来统一后的 runtime 合同。

也就是说，类型定义有了之后，如果没有桥接层，后面每个阶段仍然可能各自手写转换逻辑。

### 修改后

新增了一组转换扩展，把当前 imported 结构映射到目标 runtime 合同：

- `RuntimeSkeletonFacts.init(debugFacts:)`
- `RuntimeMeshSkinningFacts.init(importedSkinning:)`
- `RuntimeSkeletalAssetMeshEntry.init(importedEntry:)`
- `RuntimeSkeletalAssetFacts.init(imported:)`

```swift
// GameEngine_Ver_1/SharedHost/Assets/ImportedSkeletonAssetFacts.swift
// scope: conversion extensions
// 修改后：提供 imported facts 到目标 runtime 合同的正式桥接入口
extension RuntimeSkeletonFacts {
    init(debugFacts: ImportedSkeletonDebugFacts) {
        self.init(
            jointNodes: debugFacts.jointNodes,
            jointParents: debugFacts.jointParents,
            jointBindPositionsModel: debugFacts.jointBindPositionsModel,
            jointBindGlobalsModel: debugFacts.jointBindGlobalsModel
        )
    }
}

extension RuntimeMeshSkinningFacts {
    init(importedSkinning: ImportedMeshSkinningCore) {
        self.init(
            jointParents: importedSkinning.jointParents,
            assetToMeshBindTransform: importedSkinning.meshInvBindGlobal,
            jointBindGlobalsModel: importedSkinning.jointBindGlobalsModel,
            inverseBindMatrices: importedSkinning.inverseBindMatrices,
            jointMatricesRestPose: importedSkinning.jointMatricesRestPose
        )
    }
}

extension RuntimeSkeletalAssetFacts {
    init(imported: ImportedSkeletonAssetFacts) {
        self.init(
            handle: imported.handle,
            skeleton: RuntimeSkeletonFacts(debugFacts: imported.skeletonDebug),
            meshEntries: imported.meshEntries.map(RuntimeSkeletalAssetMeshEntry.init(importedEntry:)),
            skinningByMeshResource: imported.skinningByMeshResource.mapValues {
                RuntimeMeshSkinningFacts(importedSkinning: $0.skinning)
            }
        )
    }
}
```

## 结果

这次 `Phase 0` 完成后，`MotionEditor` 侧关于 `FBX/glb` 运行时归一的边界被正式钉住了：

- 有了明确的目标 runtime skeletal asset 合同
- 有了明确的空间语义
- 有了 imported facts 到目标合同的桥接入口
- 但还没有改任何实际运行时消费路径

也就是说，这一步是“冻结合同”，不是“切主链”。

## 验证

本轮已完成：

- 读取实际 `git diff` 对齐修改内容
- 对 `GameEngine_Ver_1/SharedHost/Assets/ImportedSkeletonAssetFacts.swift` 执行 `ReadLints`

结果：

- 无新增 lint 错误

本轮未做：

- 运行时行为验证
- `Renderer` / `MotionEditor` 主链切换

原因：

- 这些属于后续 `Phase 1+` 的实施范围，不属于本次 `Phase 0`
