---
name: Game触发区域顶部提示
overview: 在 Game（非 Motion Editor）里实现数据驱动触发区域（方案5）+ 统一触发系统（方案2）：角色靠近/进入区域时，在屏幕顶部显示不同文字。
todos:
  - id: trigger-store
    content: 新增 TriggerStore/TriggerVolumeComponent/TriggerState，并接入 World 生命周期清理
    status: pending
  - id: trigger-system
    content: 新增 TriggerSystem：near/inside 判定、状态机更新、选择 HUD 文案输出
    status: pending
  - id: gltf-trigger-loader
    content: 新增 GltfTriggerVolumeLoader：读取 TRG_* 节点生成 world-space AABB（无则回退默认）
    status: pending
  - id: nier2bscene-hud
    content: 在 Nier2BScene 中创建触发器实体、每帧调用 TriggerSystem、用 RenderUIBuilder 在顶部显示文字
    status: pending
isProject: false
---

# Game 触发区域顶部提示（方案5+方案2）

## 现状落点（用于对齐架构）

- UI 叠加层由 `SceneStackGameInstance.tickFrame(...)` 统一合并：ImmediateUI + SceneOverlay + VirtualControls，最终写入 `RenderFrame.ui`（见 `GameEngine_Ver_1/GameApp/Runtime/SceneStackGameInstance.swift`）。
- Scene 侧可通过实现 `GameScene.buildOverlayUI(ctx:)` 返回自绘 `RenderUIDrawList`（`RenderUIBuilder`）在屏幕像素坐标系绘制文字（见 `GameEngine_Ver_1/SharedHost/Rendering/RenderUIBuilder.swift`）。
- `Nier2BScene` 是 Game 的主世界场景（`GameEngine_Ver_1/GameApp/Runtime/Nier2BScene.swift`），最适合作为本次功能接入点。
- glTF 约定式数据读取已有先例：`GltfCollisionProxyLoader` 通过节点名前缀（`COL_`）从 glb 抽取盒子代理（见 `GameEngine_Ver_1/SharedHost/Gltf/GltfCollisionProxyLoader.swift`）。

## 目标行为（按你的选择默认）

- **靠近**：角色点到触发器 AABB 表面的距离 \le 1.2\text{m} 时，顶部显示“靠近区域”。
- **进入**：角色点在触发器 AABB 内部时，顶部显示“进入区域”（优先级高于靠近）。

## 设计（系统化拆分）

- **数据（方案5）**：定义 `TRG_`* 约定的触发区域描述（AABB + 两段文案 + nearDistance + priority 等）。
  - 先按你选项：**代码里创建一个默认触发区域**用于验证。
  - 同时落地 glb loader：当资源里存在 `TRG_`* 节点时自动生成触发器实体；没有则回退到代码默认（保证管线完整）。
- **系统（方案2）**：新增 `TriggerSystem.step(...)`，每帧根据角色 `world.transforms[character].position` 更新触发器状态（near/inside），并输出“当前应显示的 HUD 文案”。
- **表现（HUD）**：在 `Nier2BScene.buildOverlayUI(ctx:)` 中用 `RenderUIBuilder` 把文案画在屏幕顶部安全区下方（居中 + 半透明底）。

## 关键文件与改动点（只动 Game 相关模块）

- 新增（Simulation/World）触发组件与存储：
  - `GameEngine_Ver_1/GameApp/Simulation/World/TriggerStore.swift`
  - 内容：`TriggerVolumeComponent`（world-space AABB、nearDistance、nearText、enterText、priority）、`TriggerState`（isNear/isInside）、`TriggerStore`（components + runtime states）。
- 修改 `GameEngine_Ver_1/GameApp/Simulation/World/World.swift`
  - 增加 `var triggers: TriggerStore = .init()`
  - 在 `destroyEntity(_:)` 里清理触发相关组件/状态。
- 新增（Simulation/Systems）触发系统：
  - `GameEngine_Ver_1/GameApp/Simulation/Systems/TriggerSystem.swift`
  - 纯函数/小系统：
    - 输入：`world`、`characterEntity`、当前角色位置
    - 逻辑：点到 AABB 距离、inside 判定、状态更新、选择最终 HUD 文案（enter 覆盖 near，priority 决定多触发器冲突）
    - 输出：`String?`（当前顶部文案）
- 新增（SharedHost/Gltf）数据驱动 loader（与 `COL_` 风格一致）：
  - `GameEngine_Ver_1/SharedHost/Gltf/GltfTriggerVolumeLoader.swift`
  - 读取 `TRG_` 前缀节点 + mesh POSITION bounds + node global transform，生成 world-space AABB + name。
- 修改 `GameEngine_Ver_1/GameApp/Runtime/Nier2BScene.swift`
  - 在 `init()` 或 `ensureDerivedAssetsInitializedIfNeeded(...)` 中：
    - 尝试用 `GltfTriggerVolumeLoader` 生成触发器实体（若未来你把 TRG_* 放进某个 glb）。
    - 若结果为空：创建 1 个默认触发器实体（AABB 放在角色起点附近，方便验证）。
  - 在 `update(...)` 的末尾（确保本帧位置已写回 `world.transforms`）调用 `TriggerSystem.step(...)`，把结果存到 `Nier2BScene` 的一个 `hudTopMessage: String?` 状态。
  - 实现/覆盖 `buildOverlayUI(ctx:)`：
    - 若 `hudTopMessage != nil`：用 `RenderUIBuilder` 在屏幕顶部（考虑 `safeAreaInsets.top` 和 `display.scale`）绘制居中文字（带背景）。

## 验证方式（不依赖 Motion Editor）

- 运行 Game 主世界（`Nier2BGameInstance` -> `Nier2BScene`）。
- 用第三人称移动角色接近/进入默认 AABB：顶部出现“靠近区域/进入区域”。
- 后续你只需在资源里加 `TRG_`* 节点即可驱动更多触发区域，无需再写 if/else。

