20260217_172739

## 变更目标（方案4 / Phase 5：查询/事件扩展点 + 更丰富的物理 DebugDraw）

在 Phase 4 结束后，第三人称的“控制器 + 固定步进 + 求解器”已经进入 `World.physics`。

本阶段补齐两个面向玩法/调试的扩展点：
- **PhysicsQuerySystem**：提供最小但实用的查询 API（raycast / overlapSphere / closestPoint），并返回 collider 的 `EntityId`，便于把命中映射回实体与组件。
- **事件与可视化增强**
  - `WorldPhysicsSystem.stepDynamicSphereBodies` 输出 grounded 状态变化事件（enter/exit 简化版）
  - `PhysicsDebugDrawSystem` 新增：动态 sphere wireframe（grounded/air 不同颜色）+ 速度向量

> 时间戳来自系统命令：`date +"%Y%m%d_%H%M%S"` → `20260217_172739`

## 文件变更清单

- **新增**
  - `GameEngine_Ver_1/Systems/PhysicsQuerySystem.swift`
- **修改**
  - `GameEngine_Ver_1/Systems/PhysicsDebugDrawSystem.swift`
  - `GameEngine_Ver_1/Systems/WorldPhysicsSystem.swift`
  - `GameEngine_Ver_1/World/PhysicsStore.swift`
  - `.cursor/plans/physics_world_system_refactor_6b02280e.plan.md`（Phase 5 todo 状态更新）

---

## 1) 新增 PhysicsQuerySystem：raycast / overlapSphere / closestPoint（返回 collider EntityId）

### Before

```swift
// File: GameEngine_Ver_1/Systems/PhysicsQuerySystem.swift
// Before: （文件不存在）
```

### After

```swift
// File: GameEngine_Ver_1/Systems/PhysicsQuerySystem.swift
// Type: PhysicsQuerySystem
// Purpose (Phase 5):
// - 对 `world.physics.staticColliders` 做查询
// - 返回 collider 的 EntityId，方便玩法层做“命中的是哪个实体”
//
// APIs:
// - raycastStatic(world:origin:dir:maxDistance:) -> RaycastHit?
// - overlapSphereStatic(world:center:radius:) -> [OverlapHit]
// - closestPointOnStatic(world:p:) -> ClosestPointResult?

enum PhysicsQuerySystem {
    struct RaycastHit {
        var colliderEntity: EntityId
        var t: Float
        var position: SIMD3<Float>
        var normal: SIMD3<Float>
    }

    static func raycastStatic(world: World, origin: SIMD3<Float>, dir: SIMD3<Float>, maxDistance: Float = 1_000) -> RaycastHit? {
        // groundZ0 + AABB slabs
    }
}
```

---

## 2) PhysicsStore：新增最小事件形状（grounded transition）

### Before

```swift
// File: GameEngine_Ver_1/World/PhysicsStore.swift
// Type: PhysicsStore
// Before: 无事件输出字段。

struct PhysicsStore {
    // Components...
    var solver: PhysicsWorld = .init()
    var simAccumulator: Float = 0
    var simFixedDt: Float = 1.0 / 120.0
    var simMaxSteps: Int = 32
}
```

### After

```swift
// File: GameEngine_Ver_1/World/PhysicsStore.swift
// Type: PhysicsGroundedEvent / PhysicsStore
// After (Phase 5):
// - groundedPrev: 上一状态缓存
// - groundedEvents: 本次 step 中的 grounded 状态变化（enter/exit）

struct PhysicsGroundedEvent {
    var entity: EntityId
    var isGrounded: Bool
}

struct PhysicsStore {
    // ...
    var groundedPrev: [EntityId: Bool] = [:]
    var groundedEvents: [PhysicsGroundedEvent] = []
}
```

---

## 3) WorldPhysicsSystem：在动态体步进时发出 grounded transition events

### Before

```swift
// File: GameEngine_Ver_1/Systems/WorldPhysicsSystem.swift
// Function: stepDynamicSphereBodies(world:dt:)
// Before: 只步进 sphere bodies + 回写 Transform；不输出事件。

static func stepDynamicSphereBodies(world: inout World, dt: Float) {
    // ... step ...
}
```

### After

```swift
// File: GameEngine_Ver_1/Systems/WorldPhysicsSystem.swift
// Function: stepDynamicSphereBodies(world:dt:)
// After (Phase 5):
// - 每次 step 先清空 groundedEvents（keepingCapacity）
// - 每个 sphere body 比较 prevGrounded 与当前 body.isGrounded
// - 变化则 append PhysicsGroundedEvent，并更新 groundedPrev

static func stepDynamicSphereBodies(world: inout World, dt: Float) {
    world.physics.groundedEvents.removeAll(keepingCapacity: true)
    // ...
    if comp.body.isGrounded != prevGrounded {
        world.physics.groundedEvents.append(.init(entity: id, isGrounded: comp.body.isGrounded))
    }
    world.physics.groundedPrev[id] = comp.body.isGrounded
}
```

---

## 4) PhysicsDebugDrawSystem：新增动态 sphere wireframe + velocity 向量

### Before

```swift
// File: GameEngine_Ver_1/Systems/PhysicsDebugDrawSystem.swift
// Function: step(world:config:)
// Before: 仅绘制 static AABB 线框。

struct Config {
    var enabled: Bool = true
    var aabbColor: SIMD3<Float> = SIMD3<Float>(0.85, 0.25, 0.25)
    var depthMode: RenderLineDepthMode = .depthTest
}
```

### After

```swift
// File: GameEngine_Ver_1/Systems/PhysicsDebugDrawSystem.swift
// Function: step(world:config:)
// After (Phase 5):
// - dynamicSphereEnabled: 画 sphere 的 3 个大圆线框（XY/XZ/YZ）
// - grounded/air 用不同颜色（通过 body.isGrounded）
// - velocityEnabled: 画速度向量（position -> position + velocity * velocityScale）

struct Config {
    var enabled: Bool = true
    var aabbColor: SIMD3<Float> = SIMD3<Float>(0.85, 0.25, 0.25)
    var dynamicSphereEnabled: Bool = true
    var sphereColorGrounded: SIMD3<Float> = SIMD3<Float>(0.2, 0.85, 0.2)
    var sphereColorAir: SIMD3<Float> = SIMD3<Float>(0.9, 0.75, 0.2)
    var velocityEnabled: Bool = true
    var velocityColor: SIMD3<Float> = SIMD3<Float>(0.2, 0.6, 1.0)
    var velocityScale: Float = 0.15
    var sphereSegments: Int = 24
    var depthMode: RenderLineDepthMode = .depthTest
}
```

---

## 5) 计划文件：Phase 5 状态更新为 completed

### Before

```yaml
# File: .cursor/plans/physics_world_system_refactor_6b02280e.plan.md
# Section: frontmatter.todos
- id: phase5-queries-events
  status: pending
```

### After

```yaml
# File: .cursor/plans/physics_world_system_refactor_6b02280e.plan.md
# Section: frontmatter.todos
- id: phase5-queries-events
  status: completed
```

