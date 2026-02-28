---
name: asset_manager_phase2_split_resources
overview: 在已完成 MeshGPU 抽离的基础上，继续按 1-7 推进：把骨架/蒙皮/动画/碰撞等 glTF“分裂资源”统一改为 Data 解析入口并集中缓存到 AssetManager，同时提供全局可观测的缓存统计面板（菜单里显示）。注入方式采用你选定的 GameHostFrameContext 传递。
todos:
  - id: phaseA_ctx_assets
    content: 在 GameHostFrameContext/SceneOverlayUIContext/MenuScene.BuildContext 中增加 assets，并在 EngineRuntime/SceneStackGameInstance 注入。
    status: pending
  - id: phaseB_glb_blob_and_chunks_cache
    content: AssetManager 增加 GLB blob cache + GlbParser.Glb chunks cache，并提供统一 getOrLoadBlob/getOrLoadGlbChunks API + 计数器。
    status: pending
  - id: phaseC1_loader_data_entrypoints
    content: 为 SkeletonDebug/Skinning/Animation/CollisionProxy/SkeletonLines loaders 增加 Data/Glb 解析入口，移除 Bundle 强耦合（保留 resourceName 包装）。
    status: pending
  - id: phaseC2_assetmanager_derived_caches
    content: AssetManager 增加派生资源缓存与 API（skeletonDebug/skinning/skeletonLines/animations/nodeGraph/collisionProxies）。
    status: pending
  - id: phaseC3_consumer_migration
    content: 迁移 Renderer/Nier2BSkeletonViewerScene/RagdollPoseSystem/LocomotionAnimationSystem/Nier2BScene 等消费者改走 ctx.assets，并移除分散 cache。
    status: pending
  - id: phaseD_metrics_panel
    content: 实现 AssetManager.Stats，并在 MenuScene 增加 Assets 统计面板（DEBUG 下可选清缓存 action）。
    status: pending
isProject: false
---

## 范围与目标

- **目标**：继续实现你列的 1-7（可分阶段）：
  - (1) 所有 glTF 派生 loader 增加 `Data` 解析入口，解除 `Bundle.main` 强耦合
  - (2) AssetManager 增加 GLB 原始 `Data`（blob）缓存
  - (3) AssetManager 增加 `GlbParser.parse(data)` 结果缓存（JSON chunk + BIN chunk）
  - (4) 收敛 `SkeletonDebugData` / `SkinningData` 的 cache owner 到 AssetManager（移除 Renderer/World/loader 的分散缓存）
  - (5) 收敛动画 clips + nodeGraph 的缓存到 AssetManager（移除 `GltfAnimationLoader` static cache）
  - (6) 收敛碰撞代理 boxes 到 AssetManager
  - (7) 增加可观测性面板：cache 条目数/命中/失败/字节数估算等（菜单里）
- **注入方式（已确认）**：AssetManager 通过 `GameHostFrameContext` 向下传递（不做单例，不挂 World）。

## 阶段拆分（按风险/收益排序）

### Phase A（打通访问路径 + 统一 GLB 输入）

- 修改 `[GameEngine_Ver_1/Runtime/GameInstance.swift](GameEngine_Ver_1/Runtime/GameInstance.swift)`
  - `GameHostFrameContext` 新增 `assets: AssetManager`
- 修改 `[GameEngine_Ver_1/Runtime/EngineRuntime.swift](GameEngine_Ver_1/Runtime/EngineRuntime.swift)`
  - 在构造 `GameHostFrameContext` 时注入 `self.assets`
- 修改 UI 上下文以便显示统计：
  - `[GameEngine_Ver_1/Runtime/SceneStackGameInstance.swift](GameEngine_Ver_1/Runtime/SceneStackGameInstance.swift)`：构造 `SceneOverlayUIContext` 时携带 `assets`
  - `[GameEngine_Ver_1/Runtime/Scenes/MenuScene.swift](GameEngine_Ver_1/Runtime/Scenes/MenuScene.swift)`：`BuildContext` 增加 `assets`，后续 Phase D 用于展示 stats

### Phase B（1/2/3：Data 入口 + Blob/Chunks 缓存）

- 扩展 `[GameEngine_Ver_1/Assets/AssetManager.swift](GameEngine_Ver_1/Assets/AssetManager.swift)`：
  - 新增 **GLB blob cache**（key: 资源名+ext；value: `Data`）
  - 新增 **GLB chunks cache**（key: 资源名；value: `GlbParser.Glb`）
  - 统一入口：
    - `getOrLoadBlob(name:ext:) -> Data?`（走 `AssetLocator/AssetIO`）
    - `getOrLoadGlbChunks(resourceName:) -> GlbParser.Glb?`（内部基于 blob cache 调 `GlbParser.parse` 并缓存）
  - 记录命中/失败计数，为 Phase D stats 做准备

### Phase C（4/5/6：分裂资源集中缓存 + 消费者改造）

- 为 loader 增加 **纯解析**入口（只依赖 `Data`/`GlbParser.Glb`，不读 Bundle、不 cache）：
  - `[GameEngine_Ver_1/Gltf/GltfSkeletonDebugLoader.swift](GameEngine_Ver_1/Gltf/GltfSkeletonDebugLoader.swift)`
    - `loadSkeletonDebugDataFromGlb(data:debugName:)` 或 `loadSkeletonDebugDataFromGlb(glb:debugName:)`
  - `[GameEngine_Ver_1/Gltf/GltfSkinningLoader.swift](GameEngine_Ver_1/Gltf/GltfSkinningLoader.swift)`
    - `loadSkinningDataFromGlb(data:debugName:)`/`(glb:...)`
  - `[GameEngine_Ver_1/Gltf/GltfAnimationLoader.swift](GameEngine_Ver_1/Gltf/GltfAnimationLoader.swift)`
    - 增加 `parseAnimationsFromGlb(data:debugName:)` 和 `parseNodeGraphFromGlb(data:debugName:)`（或基于 `glb.json/bin`）
    - 保留现有 public API 但内部不再 static cache；cache 转交给 AssetManager
  - `[GameEngine_Ver_1/Gltf/GltfCollisionProxyLoader.swift](GameEngine_Ver_1/Gltf/GltfCollisionProxyLoader.swift)`
    - 增加 `loadBoxProxiesFromGlb(data:debugName:namePrefix:)`
  - 另外：`RagdollPoseSystem/LocomotionAnimationSystem` 使用的是 `[GameEngine_Ver_1/Gltf/GltfSkeletonLoader.swift](GameEngine_Ver_1/Gltf/GltfSkeletonLoader.swift)`，也需要同样增加 Data 入口，避免这条链路仍然重复读 Bundle。
- 在 AssetManager 中新增派生资源 API（并缓存）：
  - `getOrLoadSkeletonDebugData(glbName:) -> SkeletonDebugData?`
  - `getOrLoadSkinningData(glbName:) -> SkinningData?`
  - `getOrLoadSkeletonLines(glbName:) -> SkeletonLines?`
  - `getOrLoadAnimations(glbName:) -> [Clip]`（或对外暴露只读信息）
  - `getOrLoadNodeGraph(glbName:) -> NodeGraph?`
  - `getOrLoadCollisionProxies(glbName:namePrefix:) -> [BoxProxy]`
  - 这些 API 内部统一走 `getOrLoadGlbChunks`，保证 **GLB 只 parse 一次**。
- 改造消费者，移除分散 cache：
  - `[GameEngine_Ver_1/Rendering/Renderer.swift](GameEngine_Ver_1/Rendering/Renderer.swift)`
    - 删除 `skeletonDebugCache`，`getOrLoadSkeletonDebugData` 改为调用 `assets.getOrLoadSkeletonDebugData(...)`
    - `getOrLoadRestPoseJointMatrices` 优先从 AssetManager 的 skeletonDebug/skin 数据获取
  - `[GameEngine_Ver_1/Runtime/Scenes/Nier2BSkeletonViewerScene.swift](GameEngine_Ver_1/Runtime/Scenes/Nier2BSkeletonViewerScene.swift)`
    - 将 `cachedSkeletonDebugData = GltfSkeletonDebugLoader...` 改为走 `ctx.assets`（避免 viewer 额外 parse）
  - `[GameEngine_Ver_1/Systems/RagdollPoseSystem.swift](GameEngine_Ver_1/Systems/RagdollPoseSystem.swift)` 与 `[GameEngine_Ver_1/Systems/LocomotionAnimationSystem.swift](GameEngine_Ver_1/Systems/LocomotionAnimationSystem.swift)`
    - `step(...)` 增加参数 `assets: AssetManager`
    - 移除对 `world.ragdolls.cachedSkeletonLines/cachedSkinningData` 的依赖（这些 immutable 资源由 AssetManager 统一缓存）
    - 更新调用方（主要在 `[GameEngine_Ver_1/Runtime/Nier2BScene.swift](GameEngine_Ver_1/Runtime/Nier2BScene.swift)`）传入 `ctx.assets`
  - `[GameEngine_Ver_1/Runtime/Nier2BScene.swift](GameEngine_Ver_1/Runtime/Nier2BScene.swift)`
    - `GltfCollisionProxyLoader.loadBoxProxiesFromGlb(...)` 改为 `ctx.assets.getOrLoadCollisionProxies(...)`
    - 由于 `init()` 没有 ctx，计划改为 **首帧 lazy init**：在首次 `update(ctx:)` 时加载 proxies 并按当前逻辑选择 collision mode/填充组件

### Phase D（7：可观测性面板）

- 在 `[GameEngine_Ver_1/Assets/AssetManager.swift](GameEngine_Ver_1/Assets/AssetManager.swift)` 增加 `Stats`（只读快照）：
  - 条目数：blob/chunks/meshGpu/derived（skin/anim/etc）
  - 命中/未命中/失败黑名单计数
  - 估算字节数（至少对 Data/blob/chunks 做 `count` 汇总）
- 在 `[GameEngine_Ver_1/Runtime/Scenes/MenuScene.swift](GameEngine_Ver_1/Runtime/Scenes/MenuScene.swift)` 增加一个 `DebugMenuSection`（例如 order=5）：
  - 显示上述 stats（用现有 `.action/.toggle/.selectOne` 之外的“信息行”复用当前 UI：可用 `button` 做只读行）
  - 可选：增加一个“清空 Asset 缓存” action（只在 DEBUG 下开放）

## 风险与回归点

- **API 传播**：`GameHostFrameContext` / `SceneOverlayUIContext` 新增字段会触达少数构造点（集中在 `EngineRuntime` 和 `SceneStackGameInstance`），可控。
- **Nier2BScene init 行为**：碰撞代理从 init 改为首帧 lazy init 可能影响“第一帧”的 collision mode；计划中会确保切换逻辑可重复执行且不崩。

## 验证（你本地执行）

- 运行 `Nier2BScene` 与 `Nier2BSkeletonViewerScene`：
  - 模型/骨架/动画/碰撞 proxy 行为与之前一致
  - 打开菜单，能看到 Asset stats 条目在增长且命中计数符合预期
  - 同一 `fbx-nier.glb` 不会在多个系统里反复 `Data(contentsOf:)` + `GlbParser.parse`

