---
name: 方案二精简版：只保留 Mesh + Skeleton + Skinning
overview: 把方案二收缩为 MotionEditor 优先的最小闭环：统一 FBX/GLB 的 mesh+skeleton+skinning 事实，但暂时不抽象动画、node graph、collision proxy、ragdoll。目标只是让导入 FBX 后骨骼可编辑，mesh 能随骨骼变形。
todos:
  - id: minimal-neutral-facts
    content: 只定义最小中性事实：mesh 列表、placement、skeleton debug、per-mesh skinning；暂不定义 animation/nodeGraph facts。
    status: pending
  - id: assetmanager-minimal-registry
    content: 在 AssetManager 中增加 MotionEditor 可用的内存 skeletal asset 注册/查询能力，仅服务 mesh+skeleton+skinning。
    status: pending
  - id: renderer-skeleton-facts
    content: 让 Renderer 的 rest-pose、debug skeleton、picking/gizmo 能通过统一 skeleton/skinning facts 工作，不再只认 .glb。
    status: pending
  - id: motioneditor-fbx-minimal-migration
    content: 把 MotionEditor 的 FBX 导入结果收敛为统一 facts，删除 runtime 内按 tempName 分散缓存的骨架/蒙皮拼装状态。
    status: pending
  - id: defer-animation-gameapp
    content: 明确推迟动画、node graph、LocomotionAnimationSystem、Ragdoll 系统和 glbResourceName 业务命名迁移。
    status: pending
isProject: false
---

# 方案二精简版：只保留 Mesh + Skeleton + Skinning

## 可以直接砍掉的部分

如果你现在的真实目标只是：

- 导入 FBX 后能看到 mesh
- 能看到骨骼
- 拖骨骼时 mesh 跟着变

那下面这些都可以整体后移，不必进入第一阶段：

- 动画 clip 抽取
- `NodeGraph` 抽象
- `GltfAnimationLoader` 对齐
- `LocomotionAnimationSystem` 迁移
- `AnimationStore` / `glbResourceName` 动画侧改名
- `RagdollBuildSystem` / `RagdollPoseSystem` 适配
- collision proxy / trigger volume 统一化

原因是当前“手动编辑骨骼姿态 -> 重建 palette -> 驱动 mesh 变形”这条链，本身**不依赖动画数据**。现有 `[MotionEditorSkeletonGizmoController.swift](/Users/shaun/Library/Mobile Documents/com~apple~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/MotionEditorApp/Runtime/SkeletonEditing/MotionEditorSkeletonGizmoController.swift)` 已经证明了这一点：它只依赖

- `jointParents`
- `jointBindGlobalsModel`
- `inverseBindMatrices`

就能从 bind local + extra rotation 重建 palette。

同时，当前 FBX 导入链也已经具备这三类核心产物：

- mesh：`FBXMeshExtractor`
- skeleton：`FBXSkeletonExtractor`
- skinning：`FBXSkinningExtractor`

所以第一阶段根本不需要把动画也抽进统一层。

## 第一阶段应该保留什么

只保留四类事实：

- mesh 列表
- mesh placement
- skeleton debug facts
- per-mesh skinning facts

更具体地说，最小统一模型只需要覆盖：

- 一个资产级 skeleton
- 多个 mesh entry
- 每个 mesh 对应一份 skinning
- 可供 renderer / gizmo / picking 共用的 skeletonDebug

这意味着你甚至可以暂时**不抽象完整的 `SkinnedAsset`**，而只先在 `[AssetManager.swift](/Users/shaun/Library/Mobile Documents/com~apple~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/SharedHost/Assets/AssetManager.swift)` 增加一组最小注册/查询接口，服务 `MotionEditor`：

- 注册 imported mesh 列表
- 注册 imported skeletonDebug
- 注册 imported per-mesh skinning
- 查询某个 mesh 对应的 skeleton/skinning facts

## 哪些代码现在就不用动

这些文件可以明确延期：

- `[GltfAnimationLoader.swift](/Users/shaun/Library/Mobile Documents/com~apple~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/SharedHost/Gltf/GltfAnimationLoader.swift)`
- `[AnimationStore.swift](/Users/shaun/Library/Mobile Documents/com~apple~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/GameApp/Simulation/World/AnimationStore.swift)`
- `[LocomotionAnimationSystem.swift](/Users/shaun/Library/Mobile Documents/com~apple~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/GameApp/Simulation/Systems/LocomotionAnimationSystem.swift)`
- `[RagdollBuildSystem.swift](/Users/shaun/Library/Mobile Documents/com~apple~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/GameApp/Simulation/Systems/RagdollBuildSystem.swift)`
- `[RagdollPoseSystem.swift](/Users/shaun/Library/Mobile Documents/com~apple~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/GameApp/Simulation/Systems/RagdollPoseSystem.swift)`
- `[GltfCollisionProxyLoader.swift](/Users/shaun/Library/Mobile Documents/com~apple~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/SharedHost/Gltf/GltfCollisionProxyLoader.swift)`
- `[GltfTriggerVolumeLoader.swift](/Users/shaun/Library/Mobile Documents/com~apple~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/SharedHost/Gltf/GltfTriggerVolumeLoader.swift)`

换句话说，**GameApp 基本可以先不碰**，先把 MotionEditor 跑通。

## 第一阶段真正要改的核心文件

必改文件会明显缩小到这几处：

- `[AssetManager.swift](/Users/shaun/Library/Mobile Documents/com~apple~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/SharedHost/Assets/AssetManager.swift)`
- `[Renderer.swift](/Users/shaun/Library/Mobile Documents/com~apple~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift)`
- `[MotionEditorPhase1Runtime.swift](/Users/shaun/Library/Mobile Documents/com~apple~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift)`
- `[MotionEditorSkeletonGizmoController.swift](/Users/shaun/Library/Mobile Documents/com~apple~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/MotionEditorApp/Runtime/SkeletonEditing/MotionEditorSkeletonGizmoController.swift)`
- `[FBXSkeletonExtractor.swift](/Users/shaun/Library/Mobile Documents/com~apple~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/SharedHost/Importers/FBX/FBXSkeletonExtractor.swift)`
- `[FBXSkinningExtractor.swift](/Users/shaun/Library/Mobile Documents/com~apple~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/SharedHost/Importers/FBX/FBXSkinningExtractor.swift)`
- `[FBXModelPlacementExtractor.swift](/Users/shaun/Library/Mobile Documents/com~apple~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/SharedHost/Importers/FBX/FBXModelPlacementExtractor.swift)`

## 精简后的实施顺序

```mermaid
flowchart LR
    fbxImport["FBX导入"] --> meshExtract["Mesh提取"]
    fbxImport --> skeletonExtract["Skeleton提取"]
    fbxImport --> skinExtract["Skinning提取"]
    meshExtract --> assetRegistry["统一Facts注册"]
    skeletonExtract --> assetRegistry
    skinExtract --> assetRegistry
    assetRegistry --> rendererUse["Renderer消费"]
    assetRegistry --> gizmoUse["Gizmo消费"]
    assetRegistry --> runtimeUse["MotionEditorRuntime编排"]
```

### Phase 0：冻结范围，明确最小事实模型

#### 目标

- 第一阶段只解决 `MotionEditor` 的 FBX `mesh + skeleton + skinning`。
- 不进入动画、node graph、ragdoll、collision proxy。
- 不追求一次性统一 `GameApp` 的所有资产接口。

#### 需要产出的最小事实

- `ImportedSkeletonAssetHandle` 或等价中性资产身份。
- 资产级 skeleton debug facts。
- 每个 mesh 的：
  - `RenderMeshResource`
  - placement
  - per-mesh skinning facts
- 资产级 mesh 列表元数据：
  - `meshName`
  - `geometryId`
  - `modelId`
  - `modelGlobal`

#### 建议新增的最小类型

建议放在 `[SharedHost/Assets](/Users/shaun/Library/Mobile Documents/com~apple~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/SharedHost/Assets/)`：

- `ImportedSkeletonAssetHandle`
- `ImportedSkeletonAssetMeshEntry`
- `ImportedSkeletonAssetFacts`
- `ImportedMeshSkinningFacts`

建议字段尽量直接复用现有已验证的数据形状：

- skeleton facts 先对齐 `GltfSkeletonDebugLoader.SkeletonDebugData`
- mesh skinning facts 先对齐 `FBXSkinningExtractor.SkinningData`
- mesh GPU 数据继续沿用 `RenderMeshResource.fbxTemp(name:)`

#### 验收标准

- 第一阶段的新增类型中，不包含 animation / node graph / clip 字段。
- 代码评审时能明确看出：统一层只服务当前目标，不预埋一整套未来 schema。

### Phase 1：把 FBX 导入结果收敛成统一 Facts

#### 目标

让 `[MotionEditorPhase1Runtime.swift](/Users/shaun/Library/Mobile Documents/com~apple~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift)` 在导入 FBX 后，不再自己长期保存一堆按 `tempName` 分散的骨架/蒙皮缓存，而是把导入结果一次性注册进 `AssetManager`。

#### 主要改动

在 `[AssetManager.swift](/Users/shaun/Library/Mobile Documents/com~apple~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/SharedHost/Assets/AssetManager.swift)` 增加最小注册/查询接口：

- 注册一个 imported skeletal asset
- 查询某个 imported asset 的 skeleton facts
- 查询某个 imported mesh 对应的 skinning facts
- 查询某个 imported asset 的 mesh entry 列表

同时保留现有：

- `setFbxTempMesh(name:mesh:)`
- `setFbxTempSkinnedMesh(name:mesh:)`

也就是说，首轮不动 GPU mesh 的身份体系，只统一“骨架/蒙皮/mesh 元信息”。

#### MotionEditor 侧要做的事

在 FBX 导入函数里，把下面几块逻辑从 runtime 私有缓存迁移为统一注册：

- `FBXSkeletonExtractor` 输出 skeleton
- `FBXSkinningExtractor` 输出 per-mesh skinning
- `FBXModelPlacementExtractor` 输出 placement
- mesh list 元信息组装

#### 首轮不删、但要降级的状态

这些状态首轮可以保留一层兼容，但不再作为唯一事实源：

- `fbxPreviewMeshes`
- `fbxPreviewSelectedMeshIndex`
- `fbxPreviewMeshScale`

#### 首轮应停止扩张的状态

这些状态不再继续作为长期架构基础，应逐步下沉：

- `fbxPreviewSkinByTempName`
- `fbxPreviewSkeletonDebugByTempName`
- `fbxPreviewSkeletonLinesByTempName`
- `fbxGlobalSkeletonDebugData`
- `fbxGlobalSkeletonLinesModel`

#### 验收标准

- 导入一次 FBX 后，`MotionEditor` 能通过统一 facts 查询到：
  - 一个资产级 skeleton
  - N 个 mesh entry
  - 每个 mesh 的 skinning facts
- runtime 内不再需要同时维护“统一 facts”和“ByTempName 私有字典”两套真源。

### Phase 2：让 Renderer 通过统一 Facts 驱动骨架能力

#### 目标

让 `[Renderer.swift](/Users/shaun/Library/Mobile Documents/com~apple~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift)` 的骨架相关能力不再只认 `.glb`，而是通过统一 facts 查询。

#### 需要改的三条主路径

- rest pose skinning
- skeleton debug draw
- picking / gizmo

#### 当前根问题

现在 renderer 的骨架入口是 GLB-only：

```swift
// /Users/shaun/Library/Mobile Documents/com~apple~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift
private func getOrLoadSkeletonDebugData(_ resource: RenderMeshResource) -> GltfSkeletonDebugLoader.SkeletonDebugData? {
    guard case .glb(let name) = resource else { return nil }
    return assets.getOrLoadSkeletonDebugData(resourceName: name)
}
```

这导致 `.fbxTemp` 虽然能画 mesh，但天然拿不到：

- skeleton debug
- pickable bones
- renderer 内置 gizmo 支撑
- rest-pose fallback

#### 改造方式

首轮不强改 `RenderMeshResource` 大结构，建议引入一个“mesh -> imported asset handle”的最小映射能力，或者给 `RenderItem` 补一个可选 skeletal handle 字段。

目标是让 renderer 能回答两个问题：

- 这个 draw item 对应哪套 skeleton facts
- 这个 draw item 对应哪份 skinning facts

#### 验收标准

- 一个 imported FBX mesh 在 renderer 里可获得和 `fbx-nier.glb` 一样的：
  - rest pose 贴骨
  - skeleton debug
  - pick / gizmo
- runtime 不再需要自己用 `debugLineBatches` 兜底主骨架显示。

### Phase 3：收敛 MotionEditor Runtime 为“编排层”

#### 目标

把 `[MotionEditorPhase1Runtime.swift](/Users/shaun/Library/Mobile Documents/com~apple~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift)` 从“事实拼装层”收敛为“状态编排层”。

#### runtime 最终应该只保留

- orbit / 输入状态
- 当前导入资产句柄
- 选中 mesh / joint
- 当前 gizmo 编辑状态
- 当前显示参数：
  - shading
  - lighting
  - culling
  - scale
- 每帧 derived palette

#### runtime 应该删掉或显著弱化

- `fbxPreviewSkinByTempName`
- `fbxPreviewSkeletonDebugByTempName`
- `fbxPreviewSkeletonLinesByTempName`
- `fbxGlobalSkeletonDebugData`
- `fbxSelectedTestPosePaletteModel`
- `fbxSelectedTestPoseTempName`

#### 关键改动点

- “全局骨骼 pose -> 每个 mesh palette”的转换逻辑可以继续保留，但它应基于统一 facts 做派生，而不是基于 runtime 私有缓存做派生。
- `selected mesh only` 的限制要取消，改为：
  - 单一资产级 skeleton pose
  - 所有属于该资产的 mesh 都能得到自己的 palette

#### 验收标准

- 选中某个 joint 后拖拽，属于该 FBX 资产的所有相关 mesh 都同步变形。
- 切换 mesh 选择，不会导致骨架事实丢失或 mesh 恢复成刚体预览。

### Phase 4：收敛 GizmoController 到统一 Skeleton Facts

#### 目标

让 `[MotionEditorSkeletonGizmoController.swift](/Users/shaun/Library/Mobile Documents/com~apple~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/MotionEditorApp/Runtime/SkeletonEditing/MotionEditorSkeletonGizmoController.swift)` 不再依赖“外部临时注入的 FBX 特判数据”，而是消费统一 skeleton facts。

#### 现状

当前有一个明显的兼容接口：

```swift
// /Users/shaun/Library/Mobile Documents/com~apple~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/MotionEditorApp/Runtime/SkeletonEditing/MotionEditorSkeletonGizmoController.swift
func setInjectedSkeletonDebugData(
    _ skeleton: GltfSkeletonDebugLoader.SkeletonDebugData?,
    lines: GltfSkeletonLoader.SkeletonLines?
)
```

它可以保留一段时间，但不应继续成为正式主路径。

#### 改造方向

- gizmo controller 首轮直接吃统一 skeleton facts
- `setInjectedSkeletonDebugData(...)` 只保留为过渡兼容层
- palette 重建继续沿用当前成熟逻辑：
  - bind locals
  - extra local rotations
  - rebuild global animated
  - `global * inverseBind`

#### 验收标准

- gizmo controller 对 GLB 和 imported FBX 的用法一致。
- 切换不同 imported asset 时，controller 的缓存初始化和清理边界清晰。

### Phase 5：清理、回归、冻结边界

#### 清理项

- 删除已经被统一 facts 替代的 runtime 私有缓存。
- 清理 renderer 里与 `.glb` 强绑定的骨架分支。
- 清理“只有选中 mesh 才 skin”的过渡逻辑。

#### 回归测试清单

- `fbx-nier.glb` 原有显示不回归。
- 导入 FBX 后，未开启编辑时：
  - mesh 正常显示
  - skeleton 正常显示
- 开启骨骼编辑时：
  - joint 可选中
  - gizmo 可拖拽
  - mesh 跟着骨骼变形
- 多 mesh FBX：
  - 不是只有选中 mesh 才会被骨骼驱动
  - 切换 mesh 选择不会破坏当前 pose

#### 明确冻结的延期项

这一轮完成后，以下内容仍然不做：

- animation clips
- node graph
- `LocomotionAnimationSystem`
- `RagdollBuildSystem`
- `RagdollPoseSystem`
- collision proxy / trigger volume

## 阶段之间的依赖关系

- Phase 0 是边界冻结，没有它后面容易继续扩需求。
- Phase 1 产出统一 facts 注册能力，是后续所有阶段基础。
- Phase 2 解决 renderer 骨架入口，是“真正看起来像 `fbx-nier.glb`”的关键。
- Phase 3 解决 runtime 状态收敛，是避免后续代码继续发散的关键。
- Phase 4 解决 gizmo 统一，是把编辑能力正式接到新路径。
- Phase 5 才能安全删除过渡逻辑。

## 建议执行批次

为了降低风险，建议拆成 3 个实际执行批次：

- 批次 A：
  - Phase 0
  - Phase 1
- 批次 B：
  - Phase 2
  - Phase 3
- 批次 C：
  - Phase 4
  - Phase 5

这样每个批次都有明确可见成果：

- 批次 A：统一 facts 能注册、能查询
- 批次 B：renderer 与 runtime 改走新路径，mesh/skeleton 开始真正统一
- 批次 C：gizmo 收口，删除过渡层

## 简化后的收益

这样收缩后，第一阶段的复杂度会下降非常多：

- 不需要碰动画系统
- 不需要碰游戏播放逻辑
- 不需要碰 ragdoll
- 不需要设计完整 asset schema
- 不需要统一所有 `glbResourceName` 命名

真正要解决的核心只剩一句话：

- 把 `MotionEditor` 当前 runtime 内手工拼装的 FBX mesh+skeleton+skinning，提升成 `AssetManager + Renderer + Gizmo` 共用的最小统一事实层

## 后续可延期的第二阶段

等第一阶段稳定后，再继续补：

- animation clips
- node graph
- GameApp 动画系统迁移
- ragdoll 系统迁移
- collision proxy / trigger volume 统一化

这更符合你现在的真实目标，也更接近“先把根问题打通，再扩面”的节奏。