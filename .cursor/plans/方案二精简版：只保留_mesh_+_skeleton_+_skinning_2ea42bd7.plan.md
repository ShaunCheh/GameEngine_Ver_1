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

### 1. 先定义最小事实层

在 `SharedHost/Assets` 新增最小中性类型，只覆盖：

- skeleton debug
- per-mesh skinning
- mesh entry 列表与 placement

这里不引入 animation / node graph 字段，避免第一阶段抽象过度。

### 2. 让 `AssetManager` 支持“导入的骨骼资产”注册

在 `[AssetManager.swift](/Users/shaun/Library/Mobile Documents/com~apple~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/SharedHost/Assets/AssetManager.swift)` 中新增内存注册入口，让 `MotionEditor` 导入 FBX 后把这些事实统一注册进去，而不是散落在 runtime 的 `ByTempName` 字典里。

### 3. 让 `Renderer` 不再只认 `.glb`

在 `[Renderer.swift](/Users/shaun/Library/Mobile Documents/com~apple~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift)` 中，把下面三条路径改成走统一 facts：

- rest pose skinning
- skeleton debug draw
- picking / gizmo

这样 `.fbxTemp` 或新的 imported mesh handle 就能直接获得和 `fbx-nier.glb` 一样的骨架调试能力。

### 4. 收敛 `MotionEditorPhase1Runtime`

把 `[MotionEditorPhase1Runtime.swift](/Users/shaun/Library/Mobile Documents/com~apple~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift)` 里这些临时状态删掉或下沉到统一 facts：

- `fbxPreviewSkinByTempName`
- `fbxPreviewSkeletonDebugByTempName`
- `fbxPreviewSkeletonLinesByTempName`
- `fbxGlobalSkeletonDebugData`
- `fbxSelectedTestPosePaletteModel`

runtime 只保留：

- 交互状态
- 选中 mesh / joint
- 当前编辑 pose
- 每帧 derived palette

### 5. 把 `GizmoController` 从“注入式兼容”收敛到“统一 facts 消费”

`[MotionEditorSkeletonGizmoController.swift](/Users/shaun/Library/Mobile Documents/com~apple~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/MotionEditorApp/Runtime/SkeletonEditing/MotionEditorSkeletonGizmoController.swift)` 里现在的 `setInjectedSkeletonDebugData(...)` 可以先保留兼容，但第一阶段目标应该是让它直接消费统一 skeleton facts，而不是继续把 FBX 当特殊分支。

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