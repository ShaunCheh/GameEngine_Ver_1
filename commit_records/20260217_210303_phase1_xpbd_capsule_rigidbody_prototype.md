20260217_210303

## 变更目标（XPBD 布娃娃计划 / Phase 1：刚体原型（Z-up capsule，线性-only））

为后续 XPBD 关节约束（Phase 2）与 ragdoll 骨架（Phase 3）铺路，本阶段先做一个**最小刚体原型**：

- 新增 `PhysicsCapsuleBody`（Z-up 胶囊，线性-only：无角速度/惯量/旋转）
- 新增 `WorldXPBDPhysicsSystem`：固定步进 + 重力积分 + 与静态 collider（`groundZ0`/`aabb`）的投影式接触修正\n
- 回写 `world.transforms[entity].position` 以驱动渲染\n
- 扩展 `PhysicsDebugDrawSystem`：绘制 capsule wireframe（grounded/air 双色）+ 可选速度向量\n
- 在 `CubeDemoScene` / `Nier2BScene` 里生成一个 capsule entity 用于可视化验证\n

> 时间戳来自系统命令：`date +"%Y%m%d_%H%M%S"` → `20260217_210303`

## 文件变更清单

- **新增**
  - `GameEngine_Ver_1/Systems/WorldXPBDPhysicsSystem.swift`
- **修改**
  - `GameEngine_Ver_1/PhysicsTypes.swift`
  - `GameEngine_Ver_1/World/PhysicsStore.swift`
  - `GameEngine_Ver_1/Systems/PhysicsDebugDrawSystem.swift`
  - `GameEngine_Ver_1/Runtime/CubeDemoScene.swift`
  - `GameEngine_Ver_1/Runtime/Nier2BScene.swift`

---

## 1) PhysicsTypes：新增 PhysicsCapsuleBody（Z-up，线性-only）

### Before

```swift
// File: GameEngine_Ver_1/PhysicsTypes.swift
// Before: 只有 PhysicsSphereBody（角色球体）。
struct PhysicsSphereBody { /* ... */ }
```

### After

```swift
// File: GameEngine_Ver_1/PhysicsTypes.swift
// Type: PhysicsCapsuleBody
// Purpose:
// - Phase 1：作为“人形/骨骼刚体”的最小形状（capsule）原型\n
// - 仅线性积分：rotation/角速度/惯量在 Phase 2+ 再加入\n
// - 轴对齐世界 Z（Z-up），便于先把接触与步进跑通\n

struct PhysicsCapsuleBody: Equatable {
    var position: SIMD3<Float>   // capsule center
    var velocity: SIMD3<Float>
    var radius: Float
    var halfHeight: Float        // cylinder half height (excluding hemispheres)
    var isGrounded: Bool

    var bottomCenter: SIMD3<Float> { /* position.z - halfHeight */ }
    var topCenter: SIMD3<Float> { /* position.z + halfHeight */ }
}
```

---

## 2) PhysicsStore：新增 CapsuleBodyComponent + XPBD runtime 状态

### Before

```swift
// File: GameEngine_Ver_1/World/PhysicsStore.swift
// Type: PhysicsStore
// Before: 只有 sphereBodies（角色）与第三人称控制器等；无 capsule bodies，也无 XPBD stepping state。

struct PhysicsStore {
    var staticColliders: [EntityId: StaticColliderComponent] = [:]
    var sphereBodies: [EntityId: SphereBodyComponent] = [:]
    // ...
}
```

### After

```swift
// File: GameEngine_Ver_1/World/PhysicsStore.swift
// Types: CapsuleBodyComponent / PhysicsStore
// After:
// - capsuleBodies: XPBD 原型刚体集合\n
// - xpbd*：独立于旧 PhysicsWorld 求解器的 fixed-step runtime（Phase 1 原型用）

struct CapsuleBodyComponent: Equatable {
    var body: PhysicsCapsuleBody
}

struct PhysicsStore {
    var capsuleBodies: [EntityId: CapsuleBodyComponent] = [:]

    var xpbdGravity: SIMD3<Float> = SIMD3<Float>(0, 0, -9.8)
    var xpbdAccumulator: Float = 0
    var xpbdFixedDt: Float = 1.0 / 120.0
    var xpbdMaxSteps: Int = 32
}
```

---

## 3) 新增 WorldXPBDPhysicsSystem：固定步进 + 投影式接触（groundZ0 / AABB）

### Before

```swift
// File: GameEngine_Ver_1/Systems/WorldXPBDPhysicsSystem.swift
// Before: （文件不存在）
```

### After

```swift
// File: GameEngine_Ver_1/Systems/WorldXPBDPhysicsSystem.swift
// Type: WorldXPBDPhysicsSystem
// Functions: step(world:dt:) / substep(world:dt:)
// Purpose (Phase 1):
// - 固定步进 accumulator（world.physics.xpbdAccumulator）\n
// - capsuleBodies: gravity + integrate + positional projection contacts\n
// - contact targets: world.physics.staticCollidersOrdered（groundZ0 + aabb）\n
// - 回写 world.transforms[id].position\n

enum WorldXPBDPhysicsSystem {
    static func step(world: inout World, dt: Float) { /* fixed-step loop */ }
    static func substep(world: inout World, dt: Float) { /* integrate + contact projection */ }
}
```

> 说明：Phase 1 的 capsule-vs-AABB 使用“沿胶囊轴采样 3 个 sphere（bottom/mid/top）取最大 penetration”的近似，先验证 stepping/contacts 管线可用；更精确的 capsule 接触与旋转将在后续 Phase 引入。

---

## 4) PhysicsDebugDrawSystem：新增 capsule wireframe + velocity 向量

### Before

```swift
// File: GameEngine_Ver_1/Systems/PhysicsDebugDrawSystem.swift
// Function: step(world:config:)
// Before: 只绘制 sphereBodies（wireframe）与 static AABB。
struct Config {
    var dynamicSphereEnabled: Bool = true
}
```

### After

```swift
// File: GameEngine_Ver_1/Systems/PhysicsDebugDrawSystem.swift
// Function: step(world:config:)
// After:
// - dynamicCapsuleEnabled：绘制 capsule（两端 sphere wireframe + 4 条竖向连接线）\n
// - grounded/air 使用不同颜色\n

struct Config {
    var dynamicCapsuleEnabled: Bool = true
    var capsuleColorGrounded: SIMD3<Float> = SIMD3<Float>(0.25, 0.85, 0.85)
    var capsuleColorAir: SIMD3<Float> = SIMD3<Float>(0.85, 0.35, 0.85)
}
```

---

## 5) 场景接线：生成 capsule entity 并每帧 step

### 5.1 CubeDemoScene：无角色控制器场景下验证 XPBD capsule 掉落/碰撞

#### Before

```swift
// File: GameEngine_Ver_1/Runtime/CubeDemoScene.swift
// Function: update(...)
WorldLightingSystem.step(world: &world)
DebugDrawSystem.step(world: &world)
PhysicsDebugDrawSystem.step(world: &world)
```

#### After

```swift
// File: GameEngine_Ver_1/Runtime/CubeDemoScene.swift
// Function: init()
// After: 创建一个 capsuleBodies 实体（从 z=2 掉落）。

w.physics.capsuleBodies[capsule] = CapsuleBodyComponent(.init(position: SIMD3<Float>(0,0,2), radius: 0.22, halfHeight: 0.35))
```

```swift
// File: GameEngine_Ver_1/Runtime/CubeDemoScene.swift
// Function: update(...)
// After: 每帧 step XPBD（暂用常量 dt=1/60 便于快速验证）。

WorldLightingSystem.step(world: &world)
WorldXPBDPhysicsSystem.step(world: &world, dt: 1.0 / 60.0)
DebugDrawSystem.step(world: &world)
PhysicsDebugDrawSystem.step(world: &world)
```

### 5.2 Nier2BScene：在主场景中额外生成 capsule，并在 update 中 step

```swift
// File: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Function: init()
// After: 创建 capsuleBodies 实体（从 z=2.2 掉落），用于验证与 AABB/groundZ0 的一致性。
```

```swift
// File: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Function: update(...)
// After: 每帧调用 WorldXPBDPhysicsSystem.step(world:dt:)（不依赖 cameraMode）。

WorldXPBDPhysicsSystem.step(world: &world, dt: dt)
```

---

## 行为验收点（本阶段）

- 屏幕中能看到 capsule wireframe（空中/落地颜色变化）\n
- capsule 能下落到 groundZ0 并停住，或被 AABB 阻挡\n
- capsule 的位置由 `world.transforms` 驱动（系统回写）\n

