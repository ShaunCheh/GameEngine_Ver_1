20260217_165704

## 变更目标（方案4 / Phase 3：动态体系统化：SphereBodyComponent + 回写 Transform）

Phase 1/2 已完成：
- 静态碰撞体（`groundZ0 + aabb`）迁移到 `World.physics.staticColliders`
- `PhysicsDebugDrawSystem` 让 AABB 线框可见（debug lines）

本阶段（Phase 3）把第三人称角色的 **动态 sphere body** 从 `Nier2BScene` 私有字段迁移到 World：
- 角色动态体作为 `characterEntity`：`SphereBodyComponent(PhysicsSphereBody)` + `Transform` + `RenderableComponent`
- 新增 `WorldPhysicsSystem.stepDynamicSphereBodies(...)`：复用现有 `PhysicsWorld.step(body:dt:)`，并把 `body.position` 回写到 `world.transforms`
- `Nier2BScene` 渲染位置不再双写：`objectPosition/objectOrientation` 直接读取/写入 `world.transforms[characterEntity]`
- `renderItems` 改为统一从 `World.renderables + World.transforms` gather（`RenderGatherSystem`）

> 时间戳来自系统命令：`date +"%Y%m%d_%H%M%S"` → `20260217_165704`

## 文件变更清单

- **修改**
  - `GameEngine_Ver_1/Systems/WorldPhysicsSystem.swift`
  - `GameEngine_Ver_1/Runtime/Nier2BScene.swift`
  - `.cursor/plans/physics_world_system_refactor_6b02280e.plan.md`（更新 Phase 3 todo 状态）

---

## 1) WorldPhysicsSystem：新增“动态 sphere bodies 步进 + 回写 Transform”

### Before

```swift
// File: GameEngine_Ver_1/Systems/WorldPhysicsSystem.swift
// Type: WorldPhysicsSystem
// Function: step(world:)
// Before: Phase 1 stub，仅负责从 World 组件生成 staticCollidersOrdered（不步进动态体）。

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

### After

```swift
// File: GameEngine_Ver_1/Systems/WorldPhysicsSystem.swift
// Type: WorldPhysicsSystem
// Function: stepDynamicSphereBodies(world:physicsWorld:dt:)
// Purpose (Phase 3):
// - 复用既有求解器 `PhysicsWorld.step(body:dt:)`（算法不变）
// - 步进 world.physics.sphereBodies 中的所有 dynamic sphere body
// - 把 body.position 回写到 world.transforms（渲染单一真源）

enum WorldPhysicsSystem {
    static func stepDynamicSphereBodies(world: inout World, physicsWorld: inout PhysicsWorld, dt: Float) {
        if dt <= 0 { return }

        // Ensure the solver has the latest static colliders.
        if world.physics.staticCollidersOrdered.isEmpty, !world.physics.staticColliders.isEmpty {
            step(world: &world)
        }
        if !world.physics.staticCollidersOrdered.isEmpty {
            physicsWorld.staticColliders = world.physics.staticCollidersOrdered
        }

        for id in world.entities {
            guard var comp = world.physics.sphereBodies[id] else { continue }
            physicsWorld.step(body: &comp.body, dt: dt)
            world.physics.sphereBodies[id] = comp

            var t = world.transforms[id] ?? .identity
            t.position = comp.body.position
            world.transforms[id] = t
        }
    }
}
```

---

## 2) Nier2BScene：角色 body → World；渲染 transform 跟随 World

### 2.1 新增 characterEntity；移除 scene-local thirdCharacterBody

#### Before

```swift
// File: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Section: fields
// Before: thirdCharacterBody 属于 scene 私有字段（非 World 数据）。

private let cameraEntity: EntityId

private var thirdPhysicsWorld = PhysicsWorld()
private var thirdCharacterBody = PhysicsSphereBody(position: SIMD3<Float>(0, 0, 0), radius: 0.25)
private var thirdController = ThirdPersonCharacterController()
```

#### After

```swift
// File: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Section: fields
// After: characterEntity 作为 World 中的动态体实体；scene 不再持有 thirdCharacterBody。

private let cameraEntity: EntityId
private let characterEntity: EntityId

private var thirdPhysicsWorld = PhysicsWorld()
private var thirdController = ThirdPersonCharacterController()
```

---

### 2.2 objectPosition / objectOrientation：从 stored vars 改为读取/写入 world.transforms

#### Before

```swift
// File: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Section: Scene objects
// Before: 渲染位置与朝向为 scene 私有字段（与物理 body 分离，需要手动同步）。

private var objectPosition = SIMD3<Float>(0, 0, 0)
private var objectOrientation = simd_quatf(angle: 0, axis: SIMD3<Float>(0, 1, 0))
```

#### After

```swift
// File: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Section: Scene objects
// After:
// - 位置/旋转的真源变为 world.transforms[characterEntity]
// - 当 orbit 模式下“瞬移”（修改 objectPosition）时，同步更新 sphere body（避免切回 thirdPerson 时状态不一致）

private var objectPosition: SIMD3<Float> {
    get { world.transforms[characterEntity]?.position ?? .zero }
    set {
        var t = world.transforms[characterEntity] ?? .identity
        t.position = newValue
        world.transforms[characterEntity] = t

        if var sb = world.physics.sphereBodies[characterEntity] {
            sb.body.position = newValue
            sb.body.velocity = .zero
            world.physics.sphereBodies[characterEntity] = sb
        }
    }
}

private var objectOrientation: simd_quatf {
    get { world.transforms[characterEntity]?.rotation ?? .init(angle: 0, axis: SIMD3<Float>(0, 0, 1)) }
    set {
        var t = world.transforms[characterEntity] ?? .identity
        t.rotation = simd_normalize(newValue)
        world.transforms[characterEntity] = t
    }
}
```

---

### 2.3 init()：创建 characterEntity（SphereBodyComponent + Transform + RenderableComponent）

#### Before

```swift
// File: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Function: init()
// Before:
// - World 中只有 camera/lighting/grid/staticColliders（Phase 1/2）
// - 动态体由 scene 字段 thirdCharacterBody 初始化并在 third-person 中步进
```

#### After

```swift
// File: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Function: init()
// After:
// - 新建 characterEntity：world.physics.sphereBodies + world.transforms + world.renderables
// - 渲染通过 RenderGatherSystem 从 World 统一 gather（与 CubeDemoScene 对齐）

let character = w.createEntity()
do {
    var body = PhysicsSphereBody(position: SIMD3<Float>(0, 0, 0), radius: 0.25)
    body.position.z = max(body.radius, body.position.z)
    body.velocity = .zero
    w.physics.sphereBodies[character] = SphereBodyComponent(body)
    w.transforms[character] = Transform(position: body.position)
    w.renderables[character] = RenderableComponent(
        mesh: objectMesh,
        shading: objectShading,
        debugDrawAxes: true,
        debugDrawSkeleton: true
    )
}

self.characterEntity = character
```

---

### 2.4 update(...): Orbit/Fly → ThirdPerson 时，同步 World sphere body + Transform

#### Before

```swift
// File: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Function: update(input:viewportRectPxTopLeft:)
// Section: mode switching (orbit/fly -> thirdPerson)
// Before: 直接写入 scene-local thirdCharacterBody（并依赖后续写回 objectPosition）。

thirdCharacterBody.position = objectPosition
thirdCharacterBody.position.z = max(thirdCharacterBody.radius, thirdCharacterBody.position.z)
thirdCharacterBody.velocity = .zero
```

#### After

```swift
// File: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Function: update(input:viewportRectPxTopLeft:)
// Section: mode switching (orbit/fly -> thirdPerson)
// After: 更新 World 中的 sphere body，并回写 Transform（保持渲染与物理一致）。

if var sb = world.physics.sphereBodies[characterEntity] {
    sb.body.position = objectPosition
    sb.body.position.z = max(sb.body.radius, sb.body.position.z)
    sb.body.velocity = .zero
    world.physics.sphereBodies[characterEntity] = sb

    var t = world.transforms[characterEntity] ?? .identity
    t.position = sb.body.position
    world.transforms[characterEntity] = t
}
```

---

### 2.5 updateThirdPerson(...): controller/physics 步进转为 World 驱动，并由系统回写 Transform

#### Before

```swift
// File: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Function: updateThirdPerson(input:dt:)
// Before:
// - controller/physics 直接操作 thirdCharacterBody
// - 最后手动 objectPosition = thirdCharacterBody.position 做渲染同步

thirdController.step(body: &thirdCharacterBody, /* ... */ dt: thirdSimFixedDt)
thirdPhysicsWorld.step(body: &thirdCharacterBody, dt: thirdSimFixedDt)
objectPosition = thirdCharacterBody.position
```

#### After

```swift
// File: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Function: updateThirdPerson(input:dt:)
// After:
// - controller 修改 world.physics.sphereBodies[characterEntity].body
// - 物理由 WorldPhysicsSystem 步进并回写 world.transforms（render 单一真源）

if var sb = world.physics.sphereBodies[characterEntity] {
    thirdController.step(body: &sb.body, /* ... */ dt: thirdSimFixedDt)
    world.physics.sphereBodies[characterEntity] = sb
}

WorldPhysicsSystem.stepDynamicSphereBodies(world: &world, physicsWorld: &thirdPhysicsWorld, dt: thirdSimFixedDt)
let bodyAfter = world.physics.sphereBodies[characterEntity]?.body

// 不再需要 objectPosition = body.position（因为 objectPosition 读取的是 world.transforms）
```

---

### 2.6 renderItems：从手写数组切到 RenderGatherSystem

#### Before

```swift
// File: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Property: renderItems
// Before: scene 手写 RenderItem（modelMatrix 来源于 scene-local objectPosition/objectOrientation）。

var renderItems: [RenderItem] {
    [
        RenderItem(mesh: objectMesh,
                   shading: objectShading,
                   modelMatrix: objectModelMatrix,
                   debugDrawAxes: true,
                   debugDrawSkeleton: true)
    ]
}
```

#### After

```swift
// File: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Property: renderItems
// After: 与 CubeDemoScene 对齐：统一从 World gather（renderables + transforms）。

var renderItems: [RenderItem] {
    RenderGatherSystem.gatherRenderItems(from: world)
}
```

---

## 3) 计划文件：Phase 3 状态更新为 completed

### Before

```yaml
# File: .cursor/plans/physics_world_system_refactor_6b02280e.plan.md
# Section: frontmatter.todos
- id: phase3-dynamic-body-system
  status: pending
```

### After

```yaml
# File: .cursor/plans/physics_world_system_refactor_6b02280e.plan.md
# Section: frontmatter.todos
- id: phase3-dynamic-body-system
  status: completed
```

---

## 行为验收点（本阶段）

- 第三人称模式下：角色 sphere body 仍按固定步长（`1/120`）步进、落地/跳跃/被 AABB 阻挡的逻辑保持（求解器仍是 `PhysicsWorld.step`）。
- 渲染位置来源统一为 `world.transforms[characterEntity]`（系统回写），不再依赖 `objectPosition = body.position` 的双写同步。
- 本阶段仍保留 `thirdPhysicsWorld/thirdController/thirdSimAccumulator` 在 `Nier2BScene` 内（Phase 4 再系统化输入与清理 scene-local 物理字段）。

