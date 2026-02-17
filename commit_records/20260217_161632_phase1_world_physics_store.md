20260217_161632

## 变更目标（方案4 / Phase 1：把静态碰撞体数据搬进 World）

当前第三人称物理的静态碰撞体（地面 `groundZ0` + AABB 障碍物）原本是 `Nier2BScene` 内部手写数组：

- 难以复用到其它 scene/target
- 难以与“渲染实体（World + Transform + Renderable）”形成同源数据

本阶段只做**最小改造**（不改现有求解器 `PhysicsWorld` 算法）：

- 新增 `World.physics: PhysicsStore`
- 用 entity + `StaticColliderComponent` 在 World 中声明静态碰撞体
- 用 `WorldPhysicsSystem` 把静态碰撞体按 `world.entities` 创建顺序确定性 gather 成 `staticCollidersOrdered`
- `Nier2BScene` 仍使用旧的 `thirdPhysicsWorld: PhysicsWorld`，但其 `staticColliders` 改为来自 World（数据源迁移）

> 时间戳来自系统命令：`date +"%Y%m%d_%H%M%S"` → `20260217_161632`

## 文件变更清单

- **修改**
  - `GameEngine_Ver_1/World/World.swift`
  - `GameEngine_Ver_1/Runtime/Nier2BScene.swift`
- **新增**
  - `GameEngine_Ver_1/World/PhysicsStore.swift`
  - `GameEngine_Ver_1/Systems/WorldPhysicsSystem.swift`

---

## 1) World 增加 physics store

### Before

```swift
// File: GameEngine_Ver_1/World/World.swift
// Type: World
// Before: World 已有 cameras/lighting/debugDraw，但没有 physics。
var cameras: CameraStore = .init()
var lighting: LightingStore = .init()
var debugDraw: DebugDrawStore = .init()
```

### After

```swift
// File: GameEngine_Ver_1/World/World.swift
// Type: World
// After: 增加 world.physics，作为物理组件存储（Phase 1 地基）。
var cameras: CameraStore = .init()
var lighting: LightingStore = .init()
var debugDraw: DebugDrawStore = .init()
var physics: PhysicsStore = .init()
```

---

## 2) 新增 PhysicsStore（组件 + 系统输出）

### Before

```swift
// File: GameEngine_Ver_1/World/PhysicsStore.swift
// Before: （文件不存在）
```

### After

```swift
// File: GameEngine_Ver_1/World/PhysicsStore.swift
// Types: StaticColliderComponent / SphereBodyComponent / PhysicsStore
// Purpose:
// - Phase 1：把 scene-local staticColliders 搬到 World
// - Phase 3：SphereBodyComponent 作为动态体的数据形状预留（本阶段不步进/不回写 Transform）
// - staticCollidersOrdered 是系统输出：按 world.entities 创建顺序确定性排序的 colliders 列表

struct StaticColliderComponent: Equatable {
    var collider: PhysicsStaticCollider
    init(_ collider: PhysicsStaticCollider) { self.collider = collider }
}

struct SphereBodyComponent: Equatable {
    var body: PhysicsSphereBody
    init(_ body: PhysicsSphereBody) { self.body = body }
}

struct PhysicsStore {
    var staticColliders: [EntityId: StaticColliderComponent] = [:]
    var sphereBodies: [EntityId: SphereBodyComponent] = [:]
    var staticCollidersOrdered: [PhysicsStaticCollider] = []
}
```

---

## 3) 新增 WorldPhysicsSystem（Phase 1 stub）

### Before

```swift
// File: GameEngine_Ver_1/Systems/WorldPhysicsSystem.swift
// Before: （文件不存在）
```

### After

```swift
// File: GameEngine_Ver_1/Systems/WorldPhysicsSystem.swift
// Type: WorldPhysicsSystem
// Function: step(world:)
// Purpose:
// - Phase 1：从 world.physics.staticColliders 生成有序列表 staticCollidersOrdered
// - 顺序保证：按 world.entities 创建顺序稳定输出（确定性）
// - 保持现有求解器 PhysicsWorld 不变；后续 Phase 3 才会把 stepping 也迁移到系统内

enum WorldPhysicsSystem {
    static func step(world: inout World) {
        var out: [PhysicsStaticCollider] = []
        out.reserveCapacity(world.physics.staticColliders.count)

        for id in world.entities {
            guard let c = world.physics.staticColliders[id]?.collider else { continue }
            out.append(c)
        }

        world.physics.staticCollidersOrdered = out
    }
}
```

---

## 4) Nier2BScene：静态碰撞体从“手写数组”迁移为“World 数据源”

### Before（直接在 scene 内写死）

```swift
// File: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Function: init()
// Before: 静态碰撞体作为 scene-local 数组赋值给 thirdPhysicsWorld。

thirdPhysicsWorld.staticColliders = [
    .groundZ0,
    .aabb(.init(min: SIMD3<Float>(0.8, -0.2, 0.0),
                max: SIMD3<Float>(1.4, 0.6, 1.0))),
    .aabb(.init(min: SIMD3<Float>(-1.8, 1.0, 0.0),
                max: SIMD3<Float>(-1.0, 1.8, 1.0))),
]
```

### After（先在 World 里声明 collider entities，再由系统输出列表）

```swift
// File: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Function: init()
// After:
// - 用 entity + StaticColliderComponent 声明静态碰撞体
// - 调用 WorldPhysicsSystem.step(world:&w) 生成 ordered 列表
// - thirdPhysicsWorld.staticColliders 改为读取 world.physics.staticCollidersOrdered

do {
    let ground = w.createEntity()
    w.physics.staticColliders[ground] = StaticColliderComponent(.groundZ0)

    let box1 = w.createEntity()
    w.physics.staticColliders[box1] = StaticColliderComponent(.aabb(.init(
        min: SIMD3<Float>(0.8, -0.2, 0.0),
        max: SIMD3<Float>(1.4, 0.6, 1.0)
    )))

    let box2 = w.createEntity()
    w.physics.staticColliders[box2] = StaticColliderComponent(.aabb(.init(
        min: SIMD3<Float>(-1.8, 1.0, 0.0),
        max: SIMD3<Float>(-1.0, 1.8, 1.0)
    )))

    WorldPhysicsSystem.step(world: &w)
}

thirdPhysicsWorld.staticColliders = world.physics.staticCollidersOrdered
```

---

## 行为说明（本阶段不改变的部分）

- **求解器未修改**：仍由 `PhysicsWorld.step(body:dt:)` 做 gravity+integrate+groundZ0+AABB。
- **动态体仍是 scene-local**：`thirdCharacterBody/thirdPhysicsWorld/thirdController` 仍在 `Nier2BScene` 内；Phase 3/4 才会把 stepping 与 controller 也迁入系统，并回写 `world.transforms`。
- **地面/障碍物碰撞行为应保持一致**：同一组 colliders 只是从“手写数组”变为“World 数据源 + 系统输出列表”。\n

