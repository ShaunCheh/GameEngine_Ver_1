20260217_163048

## 变更目标（方案4 / Phase 2：让静态碰撞体“可见”）

Phase 1 已把静态碰撞体（`groundZ0` + `aabb`）迁移到 `World.physics.staticColliders`。

本阶段实现“最小可见化”（计划中的 **方案A**）：

- 新增 `PhysicsDebugDrawSystem`：把 `world.physics.staticColliders` 中的 **AABB** 生成线框（wireframe）并输出到现有 debug line 管线（`RenderLineBatch`）。
- 在 `CubeDemoScene` / `Nier2BScene` 的每帧 update 中接线：在 `DebugDrawSystem.step` 之后追加 `PhysicsDebugDrawSystem.step`。\n

> 时间戳来自系统命令：`date +"%Y%m%d_%H%M%S"` → `20260217_163048`

## 文件变更清单

- **新增**
  - `GameEngine_Ver_1/Systems/PhysicsDebugDrawSystem.swift`
- **修改**
  - `GameEngine_Ver_1/Runtime/CubeDemoScene.swift`
  - `GameEngine_Ver_1/Runtime/Nier2BScene.swift`
  - `.cursor/plans/physics_world_system_refactor_6b02280e.plan.md`（更新 Phase 1/2 todo 状态）\n

---

## 1) 新增 PhysicsDebugDrawSystem：AABB 线框 → RenderLineBatch

### Before

```swift
// File: GameEngine_Ver_1/Systems/PhysicsDebugDrawSystem.swift
// Before: （文件不存在）
```

### After

```swift
// File: GameEngine_Ver_1/Systems/PhysicsDebugDrawSystem.swift
// Type: PhysicsDebugDrawSystem
// Function: step(world:config:)
// Purpose:
// - Phase 2：把 World 中的静态 collider 画出来，方便验证“撞到的”和“看到的”一致
// - 当前仅绘制 AABB 线框；groundZ0 不绘制（避免与世界网格重复）
// - 输出：append 到 world.debugDraw.lineBatches（不覆盖网格/其它 debug lines）

enum PhysicsDebugDrawSystem {
    struct Config: Equatable {
        var enabled: Bool = true
        var aabbColor: SIMD3<Float> = SIMD3<Float>(0.85, 0.25, 0.25)
        var depthMode: RenderLineDepthMode = .depthTest
    }

    static func step(world: inout World, config: Config = .init()) {
        // Gather: stable by world.entities order
        // Build: 12 edges * 2 vertices per edge
        // Output: world.debugDraw.lineBatches.append(...)
    }
}
```

> 说明：默认 `depthMode = .depthTest`，因此线框会被 mesh 遮挡（与 Stage D 的网格一致的深度语义）。

---

## 2) CubeDemoScene：接线（每帧追加 physics debug draw）

### Before

```swift
// File: GameEngine_Ver_1/Runtime/CubeDemoScene.swift
// Function: update(input:viewportRectPxTopLeft:)
// Before: 只生成 lighting + grid debug draw。

WorldLightingSystem.step(world: &world)
DebugDrawSystem.step(world: &world)
updateViewMatrix()
```

### After

```swift
// File: GameEngine_Ver_1/Runtime/CubeDemoScene.swift
// Function: update(input:viewportRectPxTopLeft:)
// After: 在 DebugDrawSystem 之后追加 physics collider wireframes。

WorldLightingSystem.step(world: &world)
DebugDrawSystem.step(world: &world)
PhysicsDebugDrawSystem.step(world: &world)
updateViewMatrix()
```

---

## 3) Nier2BScene：接线（每帧追加 physics debug draw）

### Before

```swift
// File: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Function: update(input:viewportRectPxTopLeft:)
// Before: 只生成 lighting + grid debug draw。

WorldLightingSystem.step(world: &world)
DebugDrawSystem.step(world: &world)
updateViewMatrix()
```

### After

```swift
// File: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Function: update(input:viewportRectPxTopLeft:)
// After: 追加 physics collider wireframes（会把 Phase 1 的 AABB 障碍物画出来）。

WorldLightingSystem.step(world: &world)
DebugDrawSystem.step(world: &world)
PhysicsDebugDrawSystem.step(world: &world)
updateViewMatrix()
```

---

## 4) 计划文件：Phase 1/2 状态更新为 completed

### Before

```yaml
# File: .cursor/plans/physics_world_system_refactor_6b02280e.plan.md
# Section: frontmatter.todos
- id: phase1-physics-store
  status: pending
- id: phase2-static-colliders-visible
  status: pending
```

### After

```yaml
# File: .cursor/plans/physics_world_system_refactor_6b02280e.plan.md
# Section: frontmatter.todos
- id: phase1-physics-store
  status: completed
- id: phase2-static-colliders-visible
  status: completed
```

---

## 行为验收点（本阶段）

- 在 `Nier2BScene` 中，Phase 1 声明的两个 `.aabb(...)` 障碍物会以**红色线框方块**显示（groundZ0 不绘制，仍由世界 XY 网格表达）。\n
- 线框默认使用 `depthTest`：被模型遮挡时不会“透视画穿”。\n
- 仍未引入 solid cube 障碍物渲染（计划 Phase 2 方案B）；当前实现优先验证 collider 数据源与空间位置正确。\n

