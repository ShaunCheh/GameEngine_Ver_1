# 20260309_162411_phase0_imported_skeleton_asset_facts_and_compile_fix

## 概要

本次记录覆盖两部分修改：

- `Phase 0`：在 `SharedHost/Assets` 下新增最小中性 facts 类型，仅服务 `MotionEditor` 的 `mesh + skeleton + skinning`
- 编译错误修复：移除 `ImportedSkeletonAssetFacts` 对 `Equatable` 的不成立声明，消除协议不满足错误

本次修改**没有**引入以下内容：

- animation clips
- node graph
- collision proxy / trigger volume
- ragdoll / gameplay 数据

## 修改文件

- `GameEngine_Ver_1/SharedHost/Assets/ImportedSkeletonAssetFacts.swift`

## 变更一：Phase 0 新增最小 imported skeleton facts 类型

### 修改前

修改前，该文件不存在，还没有为 imported skeletal asset 提供独立的最小中性事实模型。

### 修改后

新增了最小类型集合，约束第一阶段范围，只承接：

- 资产身份
- 资产级 skeleton debug facts
- mesh entry 元数据
- per-mesh skinning facts

```swift
// File: GameEngine_Ver_1/SharedHost/Assets/ImportedSkeletonAssetFacts.swift
// Types: ImportedSkeletonAssetHandle / ImportedSkeletonAssetMeshEntry / ImportedMeshSkinningFacts / ImportedSkeletonAssetFacts
import simd

/// Phase 0 scope fence for imported skeletal assets used by MotionEditor.
struct ImportedSkeletonAssetHandle: Hashable, Equatable, CustomStringConvertible {
    var rawValue: String

    var description: String { rawValue }
}

/// Neutral skeleton facts name for imported assets.
typealias ImportedSkeletonDebugFacts = GltfSkeletonDebugLoader.SkeletonDebugData

/// Core per-mesh skinning payload for imported assets.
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
```

### 功能说明

- `ImportedSkeletonAssetHandle`
  - 为 imported skeletal asset 提供最小中性身份
- `ImportedSkeletonAssetMeshEntry`
  - 记录 mesh 名称、`RenderMeshResource`、`geometryId`、`modelId`、`modelGlobal`
- `ImportedMeshSkinningFacts`
  - 为单个 mesh 挂接 `FBXSkinningExtractor.SkinningData`
- `ImportedSkeletonAssetFacts`
  - 聚合资产级 skeleton facts、mesh entry 列表和每个 mesh 的 skinning facts

## 变更二：修复 `ImportedSkeletonAssetFacts` 的 `Equatable` 编译错误

### 编译报错

```sh
# Compiler output: GameEngine_Ver_1/SharedHost/Assets/ImportedSkeletonAssetFacts.swift
/Users/shaun/Library/Mobile Documents/com~apple~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/SharedHost/Assets/ImportedSkeletonAssetFacts.swift:58:8 Type 'ImportedSkeletonAssetFacts' does not conform to protocol 'Equatable'
```

### 问题原因

`ImportedSkeletonAssetFacts` 初版声明了 `Equatable`，但其字段里包含：

- `ImportedSkeletonDebugFacts = GltfSkeletonDebugLoader.SkeletonDebugData`

而 `GltfSkeletonDebugLoader.SkeletonDebugData` 当前没有声明 `Equatable`，因此 Swift 无法为 `ImportedSkeletonAssetFacts` 自动合成 `Equatable` 实现。

### 修改前

```swift
// File: GameEngine_Ver_1/SharedHost/Assets/ImportedSkeletonAssetFacts.swift
// Type: ImportedSkeletonAssetFacts
struct ImportedSkeletonAssetFacts: Equatable {
    var handle: ImportedSkeletonAssetHandle
    var skeletonDebug: ImportedSkeletonDebugFacts
    var meshEntries: [ImportedSkeletonAssetMeshEntry]
    var skinningByMeshResource: [RenderMeshResource: ImportedMeshSkinningFacts]

    func meshEntry(for resource: RenderMeshResource) -> ImportedSkeletonAssetMeshEntry? {
        meshEntries.first { $0.meshResource == resource }
    }

    func skinningFacts(for resource: RenderMeshResource) -> ImportedMeshSkinningFacts? {
        skinningByMeshResource[resource]
    }
}
```

### 修改后

```swift
// File: GameEngine_Ver_1/SharedHost/Assets/ImportedSkeletonAssetFacts.swift
// Type: ImportedSkeletonAssetFacts
struct ImportedSkeletonAssetFacts {
    var handle: ImportedSkeletonAssetHandle
    var skeletonDebug: ImportedSkeletonDebugFacts
    var meshEntries: [ImportedSkeletonAssetMeshEntry]
    var skinningByMeshResource: [RenderMeshResource: ImportedMeshSkinningFacts]

    func meshEntry(for resource: RenderMeshResource) -> ImportedSkeletonAssetMeshEntry? {
        meshEntries.first { $0.meshResource == resource }
    }

    func skinningFacts(for resource: RenderMeshResource) -> ImportedMeshSkinningFacts? {
        skinningByMeshResource[resource]
    }
}
```

### 修复策略说明

本次采用的是**最小修复**：

- 去掉 `ImportedSkeletonAssetFacts` 的 `Equatable` 声明
- 不去修改 `GltfSkeletonDebugLoader.SkeletonDebugData`

这样做的原因是：

- 当前 `Phase 0` 的目标只是定义最小中性 facts 类型
- 还没有进入需要对这类对象做值比较的阶段
- 不应为了这一层类型声明，把改动扩散到现有 `glTF skeleton debug` 路径

## 本次结果

- `Phase 0` 最小 imported skeleton facts 类型已落地
- 编译错误已通过最小范围修复消除
- 当前新增模型继续保持“只服务 `mesh + skeleton + skinning`”的边界，没有提前引入动画相关抽象
