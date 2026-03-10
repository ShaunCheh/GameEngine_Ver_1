---
name: FBX与GLB运行时归一
overview: 将 `FBX` 与 `glb` 在导入后统一收敛到同一套运行时 skeletal asset facts，先完成 `mesh/skeleton/skinning` 的正式归一，再逐步迁移 `Renderer`、`MotionEditor` 与 `GameApp/Simulation` 的消费路径。
todos:
  - id: phase0-contract-freeze
    content: 冻结统一运行时 skeletal asset 合同与空间语义
    status: pending
  - id: phase1-skinning-facts
    content: 先统一 GLB/FBX 的 per-mesh skinning facts
    status: pending
  - id: phase2-asset-registry
    content: 让 GLB 也进入统一 skeletal asset registry
    status: pending
  - id: phase3-renderer-motioneditor
    content: 迁移 Renderer/MotionEditor/Gizmo 到统一 facts 入口
    status: pending
  - id: phase4-editor-state
    content: 清理 MotionEditor 的 FBX 专用运行时状态
    status: pending
  - id: phase5-simulation
    content: 迁移 GameApp/Simulation 的 GLB 专用消费者
    status: pending
  - id: phase6-freeze-regression
    content: 回归、冻结边界并清理过渡 API
    status: pending
isProject: false
---

# FBX/GLB 运行时归一分阶段计划

## 目标

让 `FBX` 与 `glb` 在进入引擎后都收敛到同一套运行时表示：

- 统一的 `skeletal asset` 身份
- 统一的 `mesh entries`
- 统一的 `skeleton facts`
- 统一的 `per-mesh skinning facts`
- `Renderer` / `MotionEditor` / `GameApp/Simulation` 只认统一 facts，不再区分“这是 glb 原生”还是“这是 imported FBX”

本计划按“先统一合同，再统一资产入口，再统一消费方，最后清理旧路径”的顺序推进，避免再次引入空间真源混乱。

```mermaid
flowchart LR
    fbxImport["FBX导入"] --> unifiedAsset["RuntimeSkeletalAssetFacts"]
    glbLoad["GLB加载"] --> unifiedAsset
    unifiedAsset --> rendererUse["Renderer"]
    unifiedAsset --> editorUse["MotionEditor"]
    unifiedAsset --> simUse["GameAppSimulation"]
```



## 当前现状

当前代码已经完成了“消费层部分归一”，但还没有完成“资产层完全归一”：

- `Renderer` 已经统一从 `RenderMeshResource` 取 mesh，并对 imported path 增加了 facts adapter。
  - [Renderer.swift](/Users/shaun/Library/Mobile Documents/com~~apple~~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift)
- `FBX` 已经能注册成 `ImportedSkeletonAssetFacts`，并通过 `AssetManager` 提供 imported facts。
  - [ImportedSkeletonAssetFacts.swift](/Users/shaun/Library/Mobile Documents/com~~apple~~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/SharedHost/Assets/ImportedSkeletonAssetFacts.swift)
  - [AssetManager.swift](/Users/shaun/Library/Mobile Documents/com~~apple~~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/SharedHost/Assets/AssetManager.swift)
- `MotionEditorSkeletonGizmoController` 已能同时消费 `glb` 与 imported facts。
  - [MotionEditorSkeletonGizmoController.swift](/Users/shaun/Library/Mobile Documents/com~~apple~~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/MotionEditorApp/Runtime/SkeletonEditing/MotionEditorSkeletonGizmoController.swift)
- 但 `glb` 仍是“按 `resourceName` 分散加载 skeleton/skinning/animations/nodeGraph”，而不是统一 asset。
  - [GltfSkinningLoader.swift](/Users/shaun/Library/Mobile Documents/com~~apple~~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/SharedHost/Gltf/GltfSkinningLoader.swift)
  - [GltfSkeletonDebugLoader.swift](/Users/shaun/Library/Mobile Documents/com~~apple~~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/SharedHost/Gltf/GltfSkeletonDebugLoader.swift)
- `GameApp/Simulation` 仍大量直接持有 `glbResourceName: String` 并依赖 glb 专用 API。
  - [LocomotionAnimationSystem.swift](/Users/shaun/Library/Mobile Documents/com~~apple~~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/GameApp/Simulation/Systems/LocomotionAnimationSystem.swift)
  - [RagdollBuildSystem.swift](/Users/shaun/Library/Mobile Documents/com~~apple~~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/GameApp/Simulation/Systems/RagdollBuildSystem.swift)
  - [RagdollPoseSystem.swift](/Users/shaun/Library/Mobile Documents/com~~apple~~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/GameApp/Simulation/Systems/RagdollPoseSystem.swift)

## Phase 0：冻结统一合同与空间语义

### 目标

先把“统一运行时 skeletal asset 应该包含什么”定义清楚，避免后续边做边改空间语义。

### 主要工作

- 在 [ImportedSkeletonAssetFacts.swift](/Users/shaun/Library/Mobile Documents/com~~apple~~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/SharedHost/Assets/ImportedSkeletonAssetFacts.swift) 旁边或同文件内，整理并冻结目标合同草案：
  - `RuntimeSkeletalAssetFacts`
  - `RuntimeSkeletonFacts`
  - `RuntimeMeshSkinningFacts`
- 明确以下字段的空间语义：
  - `jointBindGlobalsModel`
  - `inverseBindMatrices`
  - `jointMatricesRestPose`
  - `meshInvBindGlobal` 或其等价桥接矩阵
- 明确哪些字段属于：
  - 运行时主合同
  - 仅导入期诊断元数据
- 约束“统一事实”的最小范围：本轮先覆盖 `mesh + skeleton + skinning`，动画/节点图/碰撞代理留到后续阶段。

### 验收

- 能用一页设计说明明确回答：
  - asset-level skeleton 在哪个空间
  - per-mesh skinning 在哪个空间
  - palette 从哪组 facts 推导
- `FBX` 与 `glb` 都能映射到这同一份字段定义，不需要为其中一种额外发明特例字段。

## Phase 1：统一 per-mesh skinning facts

### 目标

优先统一 `skinning` 合同，因为它决定 bind / inverse bind / palette / mesh-space bridge，是当前两条链路差异最大的根。

### 主要工作

- 重构 [GltfSkinningLoader.swift](/Users/shaun/Library/Mobile Documents/com~~apple~~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/SharedHost/Gltf/GltfSkinningLoader.swift) 输出，使其不再只是最小 GPU 包，而是对齐统一的 `RuntimeMeshSkinningFacts`。
- 重构 [FBXSkinningExtractor.swift](/Users/shaun/Library/Mobile Documents/com~~apple~~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/SharedHost/Importers/FBX/FBXSkinningExtractor.swift) 输出，使其直接对齐同一份 `RuntimeMeshSkinningFacts`。
- 消除当前“FBX 有 `meshInvBindGlobal` / `jointBindGlobalsModel`，GLB 没有等价正式字段”的不对称。
- 保持现有 `jointMatricesModel` 与 GPU skinned pipeline 消费契约不变，只替换 facts 生产层。

### 关键文件

- [GltfSkinningLoader.swift](/Users/shaun/Library/Mobile Documents/com~~apple~~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/SharedHost/Gltf/GltfSkinningLoader.swift)
- [FBXSkinningExtractor.swift](/Users/shaun/Library/Mobile Documents/com~~apple~~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/SharedHost/Importers/FBX/FBXSkinningExtractor.swift)
- [ImportedSkeletonAssetFacts.swift](/Users/shaun/Library/Mobile Documents/com~~apple~~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/SharedHost/Assets/ImportedSkeletonAssetFacts.swift)

### 验收

- 同一组断言同时适用于 `glb` 和 `FBX`：
  - `jointParents.count == inverseBindMatrices.count == jointMatricesRestPose.count`
  - 从 `jointMatricesRestPose * inverse(inverseBind)` 能恢复 bind global
- `Renderer` 仍能用旧的 `jointMatricesModel` 契约正确画出 skinned mesh。
- `FBX` 现有多 mesh、切 mesh、test pose 行为不回归。

## Phase 2：让 GLB 进入统一 skeletal asset registry

### 目标

把 `glb` 从“分散 loader + 分散 cache”提升为“和 imported FBX 一样的 asset-level skeletal facts”。

### 主要工作

- 在 [AssetManager.swift](/Users/shaun/Library/Mobile Documents/com~~apple~~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/SharedHost/Assets/AssetManager.swift) 中新增统一 skeletal asset registry / cache。
- 为 `glb` 增加构建 `RuntimeSkeletalAssetFacts` 的入口：
  - 从 `glb` 解析 mesh entries
  - 生成统一 `skeleton facts`
  - 生成每 mesh 的 `skinning facts`
- 保留现有 glTF loaders 作为底层解析器，但它们不再直接暴露给上层业务代码。
- 让 `ImportedSkeletonAssetFacts` 升级或迁移为真正的统一 runtime 模型，而不是“只服务 imported FBX”。

### 关键文件

- [AssetManager.swift](/Users/shaun/Library/Mobile Documents/com~~apple~~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/SharedHost/Assets/AssetManager.swift)
- [ImportedSkeletonAssetFacts.swift](/Users/shaun/Library/Mobile Documents/com~~apple~~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/SharedHost/Assets/ImportedSkeletonAssetFacts.swift)
- [GltfSkeletonDebugLoader.swift](/Users/shaun/Library/Mobile Documents/com~~apple~~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/SharedHost/Gltf/GltfSkeletonDebugLoader.swift)
- [GltfSkinningLoader.swift](/Users/shaun/Library/Mobile Documents/com~~apple~~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/SharedHost/Gltf/GltfSkinningLoader.swift)

### 验收

- 对同一个 `glb`，`AssetManager` 能返回统一 skeletal asset，而不是分别调用 `getOrLoadSkeletonDebugData` / `getOrLoadSkinningData`。
- 对 imported `FBX`，仍能返回同一类型的 skeletal asset。
- `glb` 与 `FBX` 在 `AssetManager` 层都具备：
  - asset identity
  - mesh entries
  - skeleton facts
  - per-mesh skinning facts

## Phase 3：迁移 Renderer / MotionEditor / Gizmo 到统一 facts 入口

### 目标

让消费侧不再区分 `glb` / imported 两套查询 API，而是只认统一 facts。

### 主要工作

- 改造 [Renderer.swift](/Users/shaun/Library/Mobile Documents/com~~apple~~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift)：
  - `getOrLoadSkeletonDebugData(_:)` 改为从统一 skeletal asset facts 取数
  - `getOrLoadRestPoseJointMatrices(_:)` 改为从统一 per-mesh skinning facts 取数
  - 删除 imported/glb 双路 fallback 分支
- 改造 [MotionEditorSkeletonGizmoController.swift](/Users/shaun/Library/Mobile Documents/com~~apple~~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/MotionEditorApp/Runtime/SkeletonEditing/MotionEditorSkeletonGizmoController.swift)：
  - 保留 `RenderMeshResource` 入口
  - 去掉 `resourceName: String` 的 glb 专用装载主路径
- 改造 [MotionEditorPhase1Runtime.swift](/Users/shaun/Library/Mobile Documents/com~~apple~~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift)：
  - `importedSkinning` / `importedSkeletonDebug` 这类 helper 改成统一 runtime facts helper
  - `fbxGlobalPoseController` / `fbxGizmoController` 只依赖统一 facts

### 验收

- `Renderer` 不再需要写 `if imported else if case .glb` 这类 skeleton/skinning 取数分支。
- `GizmoController` 对 `glb` 与 `FBX` 的装载方式一致。
- `MotionEditor` 中 `fbx-nier.glb` 与 imported `FBX` 的 hover / click / gizmo / mesh deformation 行为保持一致。

## Phase 4：统一 MotionEditor 的编辑器状态模型

### 目标

把 `MotionEditor` 里仍然残留的 `FBX` 专用运行时私有状态进一步压缩，收敛到“统一资产 + 编辑器 UI 状态”的关系。

### 主要工作

- 在 [MotionEditorPhase1Runtime.swift](/Users/shaun/Library/Mobile Documents/com~~apple~~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift) 中区分：
  - 运行时统一 facts
  - 编辑器 UI 状态
  - 仅诊断期缓存
- 将这些状态改成围绕统一 skeletal asset identity 组织，而不是围绕 `FBX` 特判组织：
  - 选择态
  - active mesh
  - test pose 驱动源
  - rotation-arm samples / diagnostics
- 保留 `fbxPreviewMeshes` 这种纯 UI 展示数据，但不再让其承担事实真源职责。

### 验收

- 在 `MotionEditor` 中切换 imported `FBX` / `glb`，编辑器逻辑只剩“当前选中了哪个 skeletal asset / 哪个 mesh entry”的差异。
- 不再存在“某组 runtime 私有缓存失效导致真源切回旧路径”的问题。
- 多 mesh 资产下，切 mesh 选择不会破坏当前 pose。

## Phase 5：迁移 GameApp / Simulation 的 GLB 专用消费者

### 目标

把“统一运行时表示”从 `MotionEditor` 扩展到 `GameApp/Simulation`，这是完成“引擎级归一”的关键阶段。

### 主要工作

- 改造以下系统，使其不再直接持有 `glbResourceName: String` 作为 skeletal asset 身份，而是持有统一 runtime asset reference：
  - [LocomotionAnimationSystem.swift](/Users/shaun/Library/Mobile Documents/com~~apple~~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/GameApp/Simulation/Systems/LocomotionAnimationSystem.swift)
  - [RagdollBuildSystem.swift](/Users/shaun/Library/Mobile Documents/com~~apple~~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/GameApp/Simulation/Systems/RagdollBuildSystem.swift)
  - [RagdollPoseSystem.swift](/Users/shaun/Library/Mobile Documents/com~~apple~~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/GameApp/Simulation/Systems/RagdollPoseSystem.swift)
- 迁移以下存储/组件：
  - [AnimationStore.swift](/Users/shaun/Library/Mobile Documents/com~~apple~~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/GameApp/Simulation/World/AnimationStore.swift)
  - [RagdollStore.swift](/Users/shaun/Library/Mobile Documents/com~~apple~~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/GameApp/Simulation/World/RagdollStore.swift)
- 视范围决定是否把 `animation clips` / `node graph` 也纳入统一 skeletal asset 的扩展部分；如果这轮仍只做 `mesh/skeleton/skinning`，则该阶段只完成接口抽象，不强行把动画链路做完。

### 验收

- Simulation 系统不再需要直接写 `assets.getOrLoadSkeletonDebugData(resourceName:)` / `assets.getOrLoadSkinningData(resourceName:)`。
- `glb` 角色仍能正常 locomotion / ragdoll。
- 若这轮不接 `FBX` 动画，则系统能明确区分：
  - 统一 skeletal asset facts 已统一
  - 动画扩展仍未接入 imported FBX

## Phase 6：回归、冻结边界、清理过渡 API

### 目标

在统一路径跑通后，删除旧 API 和过渡层，避免未来代码重新发散回“双真源”。

### 主要工作

- 删除或降级以下旧入口：
  - glb 专用的直接 skeleton/skinning 查询主路径
  - imported-only 的临时 adapter 命名
  - MotionEditor 内仍保留的格式特判 helper
- 在 [AssetManager.swift](/Users/shaun/Library/Mobile Documents/com~~apple~~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/SharedHost/Assets/AssetManager.swift) 中收口公开接口：
  - 保留统一 skeletal asset 查询入口
  - 把旧接口标记为兼容层或删除
- 做全链路回归，覆盖 `MotionEditor`、`Renderer`、`GameApp/Simulation`。

### 验收

- 搜索代码库时，不再出现成体系的 `glb path` / `imported path` 双套主链。
- `MotionEditor` 回归通过：
  - imported `FBX` 与 `fbx-nier.glb` 都能显示 mesh/skeleton
  - joint 可选中
  - gizmo 可拖拽
  - mesh 正确随骨骼变形
  - 多 mesh 切换不破坏 pose
- `GameApp/Simulation` 回归通过：
  - `glb` 既有场景行为不回归
  - 若本轮已接统一动画扩展，则对应行为也通过
- 明确保留的延期项只剩真正未纳入本轮范围的内容。

## 各阶段依赖关系

- `Phase 0` 必须先做，否则后续还会反复改空间语义。
- `Phase 1` 是最关键的技术基础，因为 `skinning` 决定 palette 与空间桥接。
- `Phase 2` 完成后，`glb` 和 `FBX` 才真正拥有同一种资产表示。
- `Phase 3` 才能让 `Renderer` / `MotionEditor` 真正脱离格式分支。
- `Phase 4` 解决编辑器状态模型的历史负担。
- `Phase 5` 把统一范围从 `MotionEditor` 扩到 `GameApp/Simulation`。
- `Phase 6` 负责冻结边界，防止后续回退到双轨模型。

## 建议执行批次

为了降低风险，建议按 3 个大批次执行：

1. 批次 A：`Phase 0 + Phase 1`
  - 先把统一合同和 skinning 基础打稳
2. 批次 B：`Phase 2 + Phase 3 + Phase 4`
  - 完成 `MotionEditor` / `Renderer` 侧的完整归一
3. 批次 C：`Phase 5 + Phase 6`
  - 再把统一模型推入 `GameApp/Simulation` 并清理旧 API

如果本轮目标严格限定在 `MotionEditor`，可以先停在 `Phase 4`；如果目标是“引擎/runtime 里最终都用同一个东西表示”，则需要继续做到 `Phase 6`。