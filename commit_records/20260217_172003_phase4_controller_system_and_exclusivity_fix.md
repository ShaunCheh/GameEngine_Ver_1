20260217_172003

## 变更目标（方案4 / Phase 4：控制器系统化 + 错误修复：Swift exclusivity 重叠访问）

Phase 3 已把角色动态体迁移到 World（`SphereBodyComponent + Transform + RenderableComponent`），但：
- WASD / Jump edge 仍在 `Nier2BScene.updateThirdPerson` 内直接读取输入并计算边沿
- fixed-step accumulator / PhysicsWorld solver 仍部分由 scene 持有（不利于 system 化）
- 在接入 `world.physics.solver` 后，出现了 Swift 编译错误：
  - `Overlapping accesses to 'world', but modification requires exclusive access`

本阶段（Phase 4）完成两件事：
- **方案实施**：新增 `ThirdPersonControllerComponent` 与 `ThirdPersonControllerSystem`，把 “输入意图 → controller → body.velocity” 迁移到 System，并把 jump edge 历史（prevPressedKeys）存进 World。
- **错误修复**：修复 `WorldPhysicsSystem.stepDynamicSphereBodies` 的 `inout` 重叠访问问题（Swift exclusivity）。

> 时间戳来自系统命令：`date +"%Y%m%d_%H%M%S"` → `20260217_172003`

## 文件变更清单

- **新增**
  - `GameEngine_Ver_1/World/ThirdPersonControllerStore.swift`
  - `GameEngine_Ver_1/Systems/ThirdPersonControllerSystem.swift`
- **修改**
  - `GameEngine_Ver_1/World/PhysicsStore.swift`
  - `GameEngine_Ver_1/Systems/WorldPhysicsSystem.swift`
  - `GameEngine_Ver_1/Runtime/Nier2BScene.swift`
  - `.cursor/plans/physics_world_system_refactor_6b02280e.plan.md`（Phase 4 todo 状态更新）

---

## 1) 新增 ThirdPersonControllerComponent：controller + jump edge 历史进 World

### Before

```swift
// File: GameEngine_Ver_1/World/ThirdPersonControllerStore.swift
// Before: （文件不存在）
```

### After

```swift
// File: GameEngine_Ver_1/World/ThirdPersonControllerStore.swift
// Type: ThirdPersonControllerComponent
// Purpose (Phase 4):
// - controller 参数/状态进入 World
// - prevPressedKeys 用于 Jump 的 edge-trigger（避免 scene 持有 prevPressedKeys 做 gameplay）

struct ThirdPersonControllerComponent {
    var controller: ThirdPersonCharacterController = .init()
    var prevPressedKeys: Set<Int> = []
    var enabled: Bool = true
}
```

---

## 2) 新增 ThirdPersonControllerSystem：InputSnapshot → Intent → body.velocity

### Before

```swift
// File: GameEngine_Ver_1/Systems/ThirdPersonControllerSystem.swift
// Before: （文件不存在）
```

### After

```swift
// File: GameEngine_Ver_1/Systems/ThirdPersonControllerSystem.swift
// Type: ThirdPersonControllerSystem
// Function: computeIntent(world:input:entity:)
// Purpose:
// - 从 InputSystem.InputSnapshot 计算 moveInput（WASD）与 jumpPressedEdge（Space edge）
// - edge 历史保存在 world.physics.thirdPersonControllers[entity].prevPressedKeys

enum ThirdPersonControllerSystem {
    struct Intent {
        var moveInput: SIMD2<Float>
        var jumpPressedEdge: Bool
    }

    static func computeIntent(world: inout World, input: InputSystem.InputSnapshot, entity: EntityId) -> Intent {
        // Reads input, compares against prevPressedKeys stored in World, then updates prevPressedKeys.
        // Returns intent used by fixed-step loop.
    }
}
```

```swift
// File: GameEngine_Ver_1/Systems/ThirdPersonControllerSystem.swift
// Type: ThirdPersonControllerSystem
// Function: step(world:entity:moveInput:basisRightXY:basisForwardXY:jumpPressedEdge:dt:)
// Purpose:
// - 复用 ThirdPersonCharacterController.step(...)
// - 只修改 world.physics.sphereBodies[entity].body（速度/跳跃冲量），不直接改 Transform

static func step(
    world: inout World,
    entity: EntityId,
    moveInput: SIMD2<Float>,
    basisRightXY: SIMD3<Float>,
    basisForwardXY: SIMD3<Float>,
    jumpPressedEdge: Bool,
    dt: Float
) {
    // Updates SphereBodyComponent.body.velocity (and jump impulse when grounded).
}
```

---

## 3) PhysicsStore：把 fixed-step runtime state 与 solver 搬进 World

### Before

```swift
// File: GameEngine_Ver_1/World/PhysicsStore.swift
// Type: PhysicsStore
// Before: 仅持有 collider/body 组件与 ordered colliders 输出（无 solver/accumulator/controller store）。

struct PhysicsStore {
    var staticColliders: [EntityId: StaticColliderComponent] = [:]
    var sphereBodies: [EntityId: SphereBodyComponent] = [:]
    var staticCollidersOrdered: [PhysicsStaticCollider] = []
}
```

### After

```swift
// File: GameEngine_Ver_1/World/PhysicsStore.swift
// Type: PhysicsStore
// After (Phase 4):
// - thirdPersonControllers: controller component storage
// - solver/simAccumulator/simFixedDt/simMaxSteps: fixed-step runtime state 从 scene 迁移到 World

struct PhysicsStore {
    var staticColliders: [EntityId: StaticColliderComponent] = [:]
    var sphereBodies: [EntityId: SphereBodyComponent] = [:]
    var thirdPersonControllers: [EntityId: ThirdPersonControllerComponent] = [:]

    var staticCollidersOrdered: [PhysicsStaticCollider] = []

    var solver: PhysicsWorld = .init()
    var simAccumulator: Float = 0
    var simFixedDt: Float = 1.0 / 120.0
    var simMaxSteps: Int = 32
}
```

---

## 4) Nier2BScene：移除 scene-local 物理字段，改为系统驱动（Intent + fixed-step）

### 4.1 移除 scene-local solver/controller/accumulator 字段

#### Before

```swift
// File: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Section: fields
// Before: scene 持有求解器/控制器/accumulator（不利于系统化）。

private var thirdPhysicsWorld = PhysicsWorld()
private var thirdController = ThirdPersonCharacterController()
private var thirdSimAccumulator: Float = 0
private let thirdSimFixedDt: Float = 1.0 / 120.0
```

#### After

```swift
// File: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Section: fields
// After: solver + fixed-step accumulator + controller component 全部在 world.physics 中。
// (scene 只保留 camera rig / facing 等表现层逻辑)
```

---

### 4.2 init()：为 characterEntity 添加 ThirdPersonControllerComponent；把静态 collider 同步给 world.physics.solver

#### Before

```swift
// File: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Function: init()
// Before: 第三人称 controller component 不存在；staticColliders 写入 scene-local thirdPhysicsWorld。

thirdPhysicsWorld.staticColliders = world.physics.staticCollidersOrdered
```

#### After

```swift
// File: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Function: init()
// After:
// - characterEntity 挂 ThirdPersonControllerComponent
// - 静态 colliders 写入 world.physics.solver

w.physics.thirdPersonControllers[character] = ThirdPersonControllerComponent()
world.physics.solver.staticColliders = world.physics.staticCollidersOrdered
```

---

### 4.3 updateThirdPerson(...)：WASD + Jump edge 从 scene 迁移到系统；fixed-step 状态从 scene 迁移到 world.physics

#### Before

```swift
// File: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Function: updateThirdPerson(input:dt:)
// Before:
// - scene 直接读取 pressedKeys 生成 moveInput
// - scene 通过 prevPressedKeys 做 jump edge
// - fixed-step accumulator/step dt 在 scene 字段里维护

var moveInput = SIMD2<Float>(0, 0)
let jumpPressedEdge = input.pressedKeys.contains(49) && !prevPressedKeys.contains(49)

thirdSimAccumulator += dt
while thirdSimAccumulator >= thirdSimFixedDt {
    // thirdController.step(...)
    // thirdPhysicsWorld.step(...)
    thirdSimAccumulator -= thirdSimFixedDt
}
```

#### After

```swift
// File: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Function: updateThirdPerson(input:dt:)
// After:
// - intent 由 ThirdPersonControllerSystem.computeIntent(...) 计算（并更新 World 内 prevPressedKeys）
// - fixed-step accumulator/fixedDt/maxSteps 使用 world.physics 中的 runtime state
// - controller step 由 ThirdPersonControllerSystem.step(...) 驱动

let intent = ThirdPersonControllerSystem.computeIntent(world: &world, input: input, entity: characterEntity)
let moveInput = intent.moveInput
let jumpPressedEdge = intent.jumpPressedEdge

world.physics.simAccumulator += dt
let fixedDt = world.physics.simFixedDt
let maxSteps = world.physics.simMaxSteps

var jumpPending = jumpPressedEdge
while world.physics.simAccumulator >= fixedDt {
    ThirdPersonControllerSystem.step(/* world:&world, entity:characterEntity, ... */, jumpPressedEdge: jumpPending, dt: fixedDt)
    jumpPending = false
    WorldPhysicsSystem.stepDynamicSphereBodies(world: &world, dt: fixedDt)
    world.physics.simAccumulator -= fixedDt
}
```

---

## 5) 错误修复：Swift exclusivity（重叠 inout 访问 world 与其子属性）

### 5.1 报错现场（Before）

当 `Nier2BScene` 这么调用时，会触发 Swift 的“独占访问”检查：

```swift
// File: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Function: updateThirdPerson(input:dt:)
// Error:
// /.../Nier2BScene.swift:581:63 Overlapping accesses to 'world', but modification requires exclusive access

WorldPhysicsSystem.stepDynamicSphereBodies(world: &world, physicsWorld: &world.physics.solver, dt: fixedDt)
```

原因：
- `&world` 需要对整个 `world` 的独占写访问
- 同时再传 `&world.physics.solver`（`world` 的子属性）也需要写访问
- 两个 `inout` 写访问潜在重叠 → 编译器拒绝

### 5.2 修复方式（After）

改为 **只传 `&world`**，让系统内部把 `world.physics.solver` 作为单一真源（先拷贝到局部变量，步进完写回）：

```swift
// File: GameEngine_Ver_1/Systems/WorldPhysicsSystem.swift
// Function: stepDynamicSphereBodies(world:dt:)
// Fix:
// - 不再接受 `inout PhysicsWorld`
// - 只通过 `world.physics.solver` 读写 solver，避免 `inout` 重叠

static func stepDynamicSphereBodies(world: inout World, dt: Float) {
    var physicsWorld = world.physics.solver
    // ... step bodies using physicsWorld ...
    world.physics.solver = physicsWorld
}
```

同时更新调用点：

```swift
// File: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Function: updateThirdPerson(input:dt:)

WorldPhysicsSystem.stepDynamicSphereBodies(world: &world, dt: fixedDt)
```

---

## 6) 计划文件：Phase 4 状态更新为 completed

### Before

```yaml
# File: .cursor/plans/physics_world_system_refactor_6b02280e.plan.md
# Section: frontmatter.todos
- id: phase4-controller-system
  status: pending
```

### After

```yaml
# File: .cursor/plans/physics_world_system_refactor_6b02280e.plan.md
# Section: frontmatter.todos
- id: phase4-controller-system
  status: completed
```

