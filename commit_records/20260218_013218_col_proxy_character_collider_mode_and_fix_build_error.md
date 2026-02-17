20260218_013218_col_proxy_character_collider_mode_and_fix_build_error

## Summary

- **Goal**: 把角色动态碰撞体从“固定 sphere”切换为由 GLB 中作者提供的 `COL_*` 盒子代理组成的 **compound OBB**（`COL` 是什么形状，动态碰撞体就是什么形状，且位置与 `COL` 保持一致）。
- **Implementation**:
  - 新增 `CollisionProxyCharacterComponent` 存储代理盒（MODEL space corners）+ 速度/grounded。
  - 新增 2 个系统：`ProxyCharacterControllerSystem`（移动/跳跃） + `CollisionProxyCharacterSystem`（重力积分 + SAT/MTV 分离）。
  - `Nier2BScene` 启动时若 `fbx-nier.glb` 存在 `COL_*`，默认进入 COL 模式；否则回退到 sphere。
- **Also fixed**: 编译错误 `Cannot find 'bodyAfter' in scope`（重构后 `bodyAfter` 变量被移除，但相机 follow 仍引用它）。

## Changes (before/after)

### 1) World: 新增角色 COL 代理碰撞组件存储

- **File**: `GameEngine_Ver_1/World/PhysicsStore.swift`
- **Type**: `CollisionProxyCharacterComponent`（new）
- **Also**: `PhysicsStore.collisionProxyCharacters`（new store）

**After (new)**

```36:78:GameEngine_Ver_1/World/PhysicsStore.swift
/// Dynamic character body represented as a compound of author-provided OBB boxes (`COL_*` proxies).
///
/// Intended use:
/// - Collision proxies are defined in the character's GLB as nodes/meshes with a name prefix (e.g. `COL_foot`).
/// - The character root entity owns the motion state (position/rotation) in `world.transforms[entity]`.
/// - This component stores velocity + grounded state + the proxy geometry (in MODEL space).
struct CollisionProxyCharacterComponent: Equatable {
    /// Proxies in MODEL space (before applying the character's `Transform.matrix`).
    var proxiesModel: [GltfCollisionProxyLoader.BoxProxy]
    /// Character linear velocity in WORLD space.
    var velocity: SIMD3<Float>
    /// Derived each step by collision solver.
    var isGrounded: Bool
    /// Number of solver iterations for collision projection.
    var solverIterations: Int
    // ...
}
```

```71:102:GameEngine_Ver_1/World/PhysicsStore.swift
struct PhysicsStore {
    // Components
    var staticColliders: [EntityId: StaticColliderComponent] = [:]
    var sphereBodies: [EntityId: SphereBodyComponent] = [:]
    var capsuleBodies: [EntityId: CapsuleBodyComponent] = [:]
    var collisionProxyCharacters: [EntityId: CollisionProxyCharacterComponent] = [:]
    var thirdPersonControllers: [EntityId: ThirdPersonControllerComponent] = [:]
    // ...
}
```

- **File**: `GameEngine_Ver_1/World/World.swift`
- **Function**: `World.destroyEntity(_:)`

**After (best-effort cleanup)**

```99:114:GameEngine_Ver_1/World/World.swift
    mutating func destroyEntity(_ id: EntityId) {
        transforms[id] = nil
        renderables[id] = nil
        ragdolls.ragdolls[id] = nil

        // Physics components (best-effort cleanup).
        physics.staticColliders[id] = nil
        physics.sphereBodies[id] = nil
        physics.capsuleBodies[id] = nil
        physics.collisionProxyCharacters[id] = nil
        physics.thirdPersonControllers[id] = nil
        physics.groundedPrev[id] = nil
        // ...
    }
```

### 2) 新增系统：COL 代理角色控制 + SAT/MTV 碰撞分离

#### 2.1 `CollisionProxyCharacterSystem`: 重力积分 + 对地面/AABB 的投影分离

- **File**: `GameEngine_Ver_1/Systems/CollisionProxyCharacterSystem.swift` (new)
- **Function**: `CollisionProxyCharacterSystem.step(world:entity:dt:)`

**After (new)**

```9:45:GameEngine_Ver_1/Systems/CollisionProxyCharacterSystem.swift
enum CollisionProxyCharacterSystem {
    static func step(world: inout World, entity: EntityId, dt: Float) {
        if dt <= 0 { return }
        guard var comp = world.physics.collisionProxyCharacters[entity] else { return }

        // Root pose (WORLD).
        var t = world.transforms[entity] ?? .identity
        let prevPos = t.position

        // Integrate (gravity + velocity).
        comp.isGrounded = false
        // Use the World's legacy gravity source (same as sphere solver) to avoid coupling to XPBD/ragdoll toggles.
        comp.velocity += world.physics.solver.gravity * dt
        t.position += comp.velocity * dt

        // Project out collisions (iterative).
        let iters = max(1, comp.solverIterations)
        for _ in 0..<iters {
            // Ground plane and AABB colliders.
            for sc in (world.physics.staticCollidersOrdered.isEmpty
                       ? buildStaticCollidersOrdered(world: world)
                       : world.physics.staticCollidersOrdered) {
                switch sc {
                case .groundZ0:
                    resolveCompoundVsGroundZ0(transform: &t, proxiesModel: comp.proxiesModel, grounded: &comp.isGrounded)
                case .aabb(let aabb):
                    resolveCompoundVsAABB(transform: &t, proxiesModel: comp.proxiesModel, aabb: aabb, velocity: &comp.velocity, grounded: &comp.isGrounded)
                }
            }
        }

        // Update velocity from corrected motion.
        comp.velocity = (t.position - prevPos) / dt

        world.transforms[entity] = t
        world.physics.collisionProxyCharacters[entity] = comp
    }
}
```

#### 2.2 `ProxyCharacterControllerSystem`: 最小移动/跳跃控制

- **File**: `GameEngine_Ver_1/Systems/ProxyCharacterControllerSystem.swift` (new)
- **Function**: `ProxyCharacterControllerSystem.step(...)`

**After (new)**

```8:69:GameEngine_Ver_1/Systems/ProxyCharacterControllerSystem.swift
enum ProxyCharacterControllerSystem {
    // ...
    static func step(
        world: inout World,
        entity: EntityId,
        moveInput: SIMD2<Float>,
        basisRightXY: SIMD3<Float>,
        basisForwardXY: SIMD3<Float>,
        jumpPressedEdge: Bool,
        dt: Float,
        config: Config = .init()
    ) {
        if dt <= 0 { return }
        guard var comp = world.physics.collisionProxyCharacters[entity] else { return }
        // ...
        // Jump.
        if jumpPressedEdge && comp.isGrounded {
            v.z = config.jumpSpeed
            comp.isGrounded = false
        }
        comp.velocity = v
        world.physics.collisionProxyCharacters[entity] = comp
    }
}
```

### 3) `Nier2BScene`: 增加“Sphere / COL 代理”碰撞模式，并把第三人称 fixed-step 接到新系统

#### 3.1 新增模式枚举，并让 teleport 同步逻辑按模式分支

- **File**: `GameEngine_Ver_1/Runtime/Nier2BScene.swift`
- **Types/Props**: `CharacterCollisionMode`, `characterCollisionMode`
- **Property**: `objectPosition`（setter 内的“同步物理体”逻辑）

**After**

```83:116:GameEngine_Ver_1/Runtime/Nier2BScene.swift
    private enum CharacterCollisionMode: Equatable {
        case sphere
        case colProxyCompoundOBB
    }
    /// Current character collision mode. For now default to COL proxy mode when proxies exist.
    private var characterCollisionMode: CharacterCollisionMode = .sphere

    private var objectPosition: SIMD3<Float> {
        get { world.transforms[characterEntity]?.position ?? .zero }
        set {
            var t = world.transforms[characterEntity] ?? .identity
            t.position = newValue
            world.transforms[characterEntity] = t

            // Keep the character body in sync when the object is "teleported" in orbit mode.
            switch characterCollisionMode {
            case .sphere:
                if var sb = world.physics.sphereBodies[characterEntity] {
                    sb.body.position = newValue
                    sb.body.velocity = .zero
                    world.physics.sphereBodies[characterEntity] = sb
                }
            case .colProxyCompoundOBB:
                if var cb = world.physics.collisionProxyCharacters[characterEntity] {
                    cb.velocity = .zero
                    world.physics.collisionProxyCharacters[characterEntity] = cb
                }
            }
        }
    }
```

#### 3.2 启动时：若 GLB 存在 `COL_*` 代理盒，就创建 COL 模式角色体；否则回退 sphere

- **File**: `GameEngine_Ver_1/Runtime/Nier2BScene.swift`
- **Function**: `init()`

**Before**（只有 sphere body）

```swift
var body = PhysicsSphereBody(position: SIMD3<Float>(0, 0, 0), radius: 0.25)
world.physics.sphereBodies[character] = SphereBodyComponent(body)
world.transforms[character] = Transform(position: body.position)
```

**After**

```234:268:GameEngine_Ver_1/Runtime/Nier2BScene.swift
        // Character dynamic collision body:
        // - Default: use `COL_*` proxies from GLB if present (compound OBB).
        // - Fallback: legacy sphere body.
        let character = w.createEntity()
        do {
            let proxies = GltfCollisionProxyLoader.loadBoxProxiesFromGlb(resourceName: "fbx-nier", namePrefix: "COL_")
            if !proxies.isEmpty {
                // COL mode: root transform is the body pose; proxies are model-space boxes.
                characterCollisionMode = .colProxyCompoundOBB
                let startPos = SIMD3<Float>(0, 0, 0.5)
                w.transforms[character] = Transform(position: startPos)
                w.physics.collisionProxyCharacters[character] = CollisionProxyCharacterComponent(
                    proxiesModel: proxies,
                    velocity: .zero,
                    isGrounded: false,
                    solverIterations: 6
                )
            } else {
                // Fallback: sphere.
                characterCollisionMode = .sphere
                var body = PhysicsSphereBody(position: SIMD3<Float>(0, 0, 0), radius: 0.25)
                body.position.z = max(body.radius, body.position.z) // keep above ground
                body.velocity = .zero
                w.physics.sphereBodies[character] = SphereBodyComponent(body)
                w.transforms[character] = Transform(position: body.position)
            }
            // ...
        }
```

#### 3.3 第三人称 fixed-step：按模式分支走 sphere 或 COL 的 controller + collision

- **File**: `GameEngine_Ver_1/Runtime/Nier2BScene.swift`
- **Function**: `updateThirdPerson(input:dt:)`（内部 while fixed-step 循环）

**After**

```813:847:GameEngine_Ver_1/Runtime/Nier2BScene.swift
            // Controller + collision integration (character collider mode).
            var velocityAfter = SIMD3<Float>(0, 0, 0)
            switch characterCollisionMode {
            case .sphere:
                ThirdPersonControllerSystem.step(
                    world: &world,
                    entity: characterEntity,
                    moveInput: moveInput,
                    basisRightXY: headingRightXY,
                    basisForwardXY: headingForwardXY,
                    jumpPressedEdge: jumpPending,
                    dt: fixedDt
                )
                jumpPending = false
                WorldPhysicsSystem.stepDynamicSphereBodies(world: &world, dt: fixedDt)
                velocityAfter = world.physics.sphereBodies[characterEntity]?.body.velocity ?? .zero

            case .colProxyCompoundOBB:
                ProxyCharacterControllerSystem.step(
                    world: &world,
                    entity: characterEntity,
                    moveInput: moveInput,
                    basisRightXY: headingRightXY,
                    basisForwardXY: headingForwardXY,
                    jumpPressedEdge: jumpPending,
                    dt: fixedDt
                )
                jumpPending = false
                CollisionProxyCharacterSystem.step(world: &world, entity: characterEntity, dt: fixedDt)
                velocityAfter = world.physics.collisionProxyCharacters[characterEntity]?.velocity ?? .zero
            }
```

### 4) 编译错误修复：`bodyAfter` 被移除后，相机 follow 仍引用它

- **File**: `GameEngine_Ver_1/Runtime/Nier2BScene.swift`
- **Function**: `updateThirdPerson(input:dt:)`
- **Error**: `Cannot find 'bodyAfter' in scope`

**Before**（旧 sphere-only 逻辑里 `bodyAfter` 存在；重构为按模式分支后 `bodyAfter` 被删除）

```swift
let pivotAfterMove = thirdRig.pivot(for: bodyAfter?.position ?? objectPosition, worldUp: worldUp)
```

**After**（两种模式都把最终位置写回 `world.transforms[characterEntity]`，因此直接用 `objectPosition`）

```941:945:GameEngine_Ver_1/Runtime/Nier2BScene.swift
            // Update camera follow after moving the entity.
            // Note: both collider modes write the authoritative position back to `world.transforms[characterEntity]`,
            // so `objectPosition` is the correct pivot source.
            let pivotAfterMove = thirdRig.pivot(for: objectPosition, worldUp: worldUp)
            thirdRig.step(pivot: pivotAfterMove, dt: fixedDt, worldUp: worldUp)
```

## Debug draw / How to verify

1) 在 Blender / DCC 中给角色 GLB 添加多个刚体代理盒（简单立方体缩放即可），命名为 `COL_*`（例如 `COL_foot`, `COL_calf`, `COL_thigh`）。
2) 运行 `Nier2BScene`：
   - 若检测到 `COL_*`：角色默认进入 **COL 代理碰撞模式**（compound OBB）。
   - DEBUG 下会用橙色线框绘制出 **当前用于碰撞的 proxies**（如果角色正使用 COL 模式，会优先从 `world.physics.collisionProxyCharacters[characterEntity]` 取 proxies）。

