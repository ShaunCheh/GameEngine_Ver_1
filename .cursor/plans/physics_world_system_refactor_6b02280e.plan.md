---
name: physics_world_system_refactor
overview: 把当前仅存在于 `Nier2BScene` 的第三人称物理（groundZ0 + AABB + sphere body + controller）迁移到 World + Systems（方案4），让“地面/障碍物/角色”都通过创建实体+挂组件即可添加，并与渲染 Transform/Renderable 对齐。
todos:
  - id: phase1-physics-store
    content: Add `PhysicsStore` to `World` and define minimal collider/body components (reuse existing Physics types).
    status: completed
  - id: phase2-static-colliders-visible
    content: Migrate ground/obstacles to collider entities; add visual/debug draw (wireframe first, optional solid cubes).
    status: completed
  - id: phase3-dynamic-body-system
    content: Move character `PhysicsSphereBody` into World; implement fixed-step `WorldPhysicsSystem` and write back to `world.transforms`.
    status: completed
  - id: phase4-controller-system
    content: Implement `ThirdPersonControllerSystem` + input edge handling store; remove scene-local physics fields from `Nier2BScene`.
    status: completed
  - id: phase5-queries-events
    content: Add optional physics queries/events and richer debug draw for gameplay (limbs contacts etc.).
    status: completed
isProject: false
---

# 方案4：物理系统化（World + PhysicsSystem）分阶段改造计划

## 现状（用于对齐目标）

- 物理仅在 `Nier2BScene` 的第三人称路径中存在（scene-local state + 手写 staticColliders）
  - 位置：`GameEngine_Ver_1/Runtime/Nier2BScene.swift`
  - 求解器：`GameEngine_Ver_1/PhysicsWorld.swift`（gravity + integrate + groundZ0 + AABB）
  - 组件类型：`GameEngine_Ver_1/PhysicsTypes.swift`（`PhysicsStaticCollider`/`PhysicsSphereBody`）
  - 控制器：`GameEngine_Ver_1/Runtime/ThirdPersonCharacterController.swift`
- 现在的 World 架构已经跑通 camera/lighting/grid（Stage B/C/D），模式是：
  - **World store** 持有组件与系统输出（例：`world.lighting.renderRig`、`world.debugDraw.lineBatches`）
  - **System.step(world:...)** 生成输出（例：`GameEngine_Ver_1/Systems/WorldLightingSystem.swift`、`GameEngine_Ver_1/Systems/DebugDrawSystem.swift`）

## 目标与约束（默认假设）

- **目标**
  - “地面/障碍方块/角色”都能通过 **创建 entity + 挂物理组件** 加入仿真
  - 物理系统回写 `world.transforms`，渲染通过 `RenderGatherSystem` 自动跟随
  - 与现有求解器能力一致：`groundZ0` + **轴对齐** AABB + 动态 sphere body
- **约束**
  - 初期不引入旋转盒/mesh collider/broadphase（后续可扩展）
  - 行为优先不回退：维持当前第三人称跳跃/落地/障碍阻挡手感（固定步进 120Hz 继续保留）

```mermaid
flowchart TD
  input[InputSnapshot] --> controllerSys[ThirdPersonControllerSystem]
  controllerSys --> bodyVel[world.physics.bodies velocity]
  bodyVel --> physicsSys[WorldPhysicsSystem fixedStep]
  physicsSys --> xform[world.transforms updated]
  xform --> renderGather[RenderGatherSystem]
  renderGather --> frame[RenderFrame]
  frame --> renderer[Renderer]

  worldColliders[world.physics.staticColliders] --> physicsSys
```



## Phase 1（地基）：把“物理数据”搬进 World（不改变算法）

- **新增 store**：`World.physics`
  - 文件：`GameEngine_Ver_1/World/World.swift`（新增 `var physics: PhysicsStore = .init()`）
  - 新文件：`GameEngine_Ver_1/World/PhysicsStore.swift`
- **组件设计（先最小）**
  - `StaticColliderComponent`: 先直接包现有 `PhysicsStaticCollider`（groundZ0/aabb）
  - `SphereBodyComponent`: 直接复用现有 `PhysicsSphereBody`
  - `PhysicsConfigComponent`（可选）：gravity、fixedDt、maxSteps 等
- **系统雏形**
  - 新文件：`GameEngine_Ver_1/Systems/WorldPhysicsSystem.swift`
  - 先只实现“从 World 组件构建 `PhysicsWorld.staticColliders` 列表”的逻辑（按 `world.entities` 确定性顺序）

### Phase 1 验收

- 能在 `Nier2BScene` 初始化时用 entity 方式声明静态 collider（地面 + 2 个 AABB），并生成相同的 `PhysicsWorld.staticColliders`（只是数据来源换了）

## Phase 2（静态可见）：让地面/障碍物既能撞也能看见（同源数据）

- **静态 collider 实体化**：在 `Nier2BScene.init()` 创建
  - `groundEntity`: `StaticColliderComponent(.groundZ0)`
  - `obstacleEntity`: `StaticColliderComponent(.aabb(...))`
- **渲染对齐（两条可选路径，先走 A 再补 B）**
  - A（最快、0 依赖 mesh 尺寸）：新增 `PhysicsDebugDrawSystem` 生成 AABB 线框到 `RenderLineBatch`（复用 Stage D 的 debug lines 管线）
  - B（更像“方块障碍物”）：创建 renderable cube entity，并把 AABB 映射为 `Transform.position/scale`（必要时先测一次 cube.obj bounds，给出统一换算）

### Phase 2 验收

- 屏幕上能看到障碍物（线框或实心方块），并且与碰撞位置一致

## Phase 3（动态体系统化）：把角色 body 从 scene 私有字段迁移到 World，并由系统回写 Transform

- **动态体组件化**
  - `characterEntity`：挂 `SphereBodyComponent(PhysicsSphereBody(...))` + `Transform` + `RenderableComponent(mesh: .glb(name:"fbx-nier"), ...)`
- **WorldPhysicsSystem 完整步进**
  - 按固定步长循环（沿用 `Nier2BScene` 现有 `thirdSimAccumulator/thirdSimFixedDt/maxSteps` 设计）
  - 对每个 dynamic sphere 调用现有 `PhysicsWorld.step(body:dt:)`
  - **回写**：`world.transforms[entity].position = body.position`
- **Nier2BScene 迁移策略**
  - 先保留现有第三人称相机/朝向代码，但把 `objectPosition` 的来源改为读取 `world.transforms[characterEntity]`

### Phase 3 验收

- 第三人称模式下，角色仍能落地/跳跃/被 AABB 阻挡
- 渲染位置完全由 `world.transforms` 驱动（不再双写 `objectPosition`）

## Phase 4（控制器系统化）：输入→意图→物理（scene 不再直接改 body）

- **新增 controller 组件与系统**
  - `ThirdPersonControllerComponent`（或仅存 controller config）
  - `ThirdPersonControllerSystem.step(world:input:dt:)`：复用 `ThirdPersonCharacterController.step(...)`，只改 `SphereBodyComponent.velocity`
- **输入边沿（Jump）处理迁移**
  - 现状用 `prevPressedKeys` 在 `Nier2BScene` 内做 edge
  - 方案：新增 `InputHistoryStore`（或在 physics/controller store 里保存上一帧 pressedKeys）供系统做 edge

### Phase 4 验收

- `Nier2BScene` 不再持有 `thirdController/thirdCharacterBody/thirdPhysicsWorld/thirdSimAccumulator`
- 角色移动/跳跃行为与现有一致

## Phase 5（清理与扩展点）：把“地面/障碍物”彻底变成可配置资产

- **可配置地面**
  - 扩展 collider：`groundZ(height:)`（替代固定 z=0）或把地面做成薄 AABB
- **查询与事件（为“手/脚/头碰到什么”铺路）**
  - `PhysicsQuerySystem`: overlapSphere / raycast / closestPoint
  - `CollisionEvents`: enter/stay/exit（按 entityId 产出）
- **debug 可视化**
  - collider wireframe / contact normals / grounded state

## 文件/系统落点（建议）

- World stores
  - `GameEngine_Ver_1/World/PhysicsStore.swift`（新增）
- Systems
  - `GameEngine_Ver_1/Systems/WorldPhysicsSystem.swift`（新增）
  - `GameEngine_Ver_1/Systems/ThirdPersonControllerSystem.swift`（新增）
  - `GameEngine_Ver_1/Systems/PhysicsDebugDrawSystem.swift`（可选新增，或扩展现有 `DebugDrawSystem`）
- Migration target
  - `GameEngine_Ver_1/Runtime/Nier2BScene.swift`（逐步删除 scene-local physics fields，改为 world 驱动）

## 交付方式（与现有 A-D 迁移风格一致）

- 每个 Phase 保持可运行
- 每次 Phase 完成后写入 `commit_records/`（你当前的工作流）

