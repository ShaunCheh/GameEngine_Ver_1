20260216_210425_scheme3_physics_jump_basic_colliders

## Summary

- **方案3落地（third-person only）**：引入最小 `PhysicsWorld`（重力+积分+碰撞解析），并用 `ThirdPersonCharacterController` 将 WASD/Space 映射为刚体速度与跳跃冲量。\n
- **空格跳跃（Space=49）**：edge-trigger（按下只触发一次），仅在 `isGrounded` 时给 `velocity.z` 赋值跳跃速度。\n
- **基础静态碰撞体**：支持地面 `z=0`（sphere 以 `radius` 接触），以及少量静态 AABB（阻挡/推回）。\n
- **不影响 Orbit/Fly**：物理系统只在 `.thirdPerson` 的 fixed-step 循环中驱动。\n

---

## 1) 新增 PhysicsTypes：Sphere body + Static colliders

### After（新增文件）

```swift
// Path: GameEngine_Ver_1/PhysicsTypes.swift
// Types: PhysicsSphereBody / PhysicsStaticCollider / PhysicsAABB
// Purpose:
// - PhysicsSphereBody: 角色动态体（球）支持 position/velocity/radius/grounded\n
// - StaticCollider: groundZ0 + AABB（基础阻挡）
struct PhysicsAABB { var min: SIMD3<Float>; var max: SIMD3<Float> }

enum PhysicsStaticCollider {
    case groundZ0
    case aabb(PhysicsAABB)
}

struct PhysicsSphereBody {
    var position: SIMD3<Float>
    var velocity: SIMD3<Float>
    var radius: Float
    var isGrounded: Bool
}
```

---

## 2) 新增 PhysicsWorld：重力 + 积分 + ground/AABB 碰撞解析

### After（新增文件）

```swift
// Path: GameEngine_Ver_1/PhysicsWorld.swift
// Type: PhysicsWorld
// Function: step(body:dt:)
// Purpose:
// - gravity: v += g*dt\n
// - integrate: p += v*dt\n
// - solve collisions: ground z=0 + sphere-vs-AABB push-out，并移除法向内速度分量\n
// - 设置 body.isGrounded
struct PhysicsWorld {
    var gravity = SIMD3<Float>(0, 0, -9.8)
    var staticColliders: [PhysicsStaticCollider] = [.groundZ0]

    mutating func step(body: inout PhysicsSphereBody, dt: Float) {
        body.isGrounded = false
        body.velocity += gravity * dt
        body.position += body.velocity * dt
        // resolveGroundZ0 + resolveSphereVsAABB ...
    }
}
```

---

## 3) 新增 ThirdPersonCharacterController：WASD 水平速度 + Space 跳跃冲量

### After（新增文件）

```swift
// Path: GameEngine_Ver_1/Runtime/ThirdPersonCharacterController.swift
// Type: ThirdPersonCharacterController
// Function: step(body:moveInput:basisRightXY:basisForwardXY:jumpPressedEdge:dt:)
// Purpose:
// - Jump: jumpPressedEdge && body.isGrounded -> body.velocity.z = jumpSpeed\n
// - Horizontal: desired = right*mx + forward*my; accelerate towards desiredVel\n
// - Friction: no input & grounded -> damp horizontal speed
struct ThirdPersonCharacterController {
    var maxSpeedUnitsPerSec: Float = 2.5
    var accelUnitsPerSec2: Float = 12.0
    var frictionUnitsPerSec2: Float = 10.0
    var jumpSpeedUnitsPerSec: Float = 5.0
}
```

---

## 4) Nier2BScene：third-person fixed-step 改为 physics 驱动 + Space edge-trigger

### Before（third-person 使用 CharacterMotor 平面移动）

```swift
// Path: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Function: updateThirdPerson(input:dt:)
// Purpose (before): motor.step(...) 更新 position/velocity；无 gravity/jump/colliders。
motor.step(moveInput: moveInput,
           basisRight: headingRightXY,
           basisForward: headingForwardXY,
           dt: thirdSimFixedDt)

objectPosition = motor.position
```

### After（third-person：controller + physicsWorld；Space=49 跳跃）

```swift
// Path: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Function: updateThirdPerson(input:dt:)
// Purpose (after):
// - Space edge-trigger (49) -> jumpPending（while 内只消费一次）\n
// - controller.step -> 更新 body.velocity（水平+跳跃）\n
// - physicsWorld.step -> 重力+积分+碰撞解析\n
// - objectPosition = body.position
let kSpace = 49
let jumpPressedEdge = input.pressedKeys.contains(kSpace) && !prevPressedKeys.contains(kSpace)
var jumpPending = jumpPressedEdge

while thirdSimAccumulator >= thirdSimFixedDt {
    thirdController.step(body: &thirdCharacterBody,
                         moveInput: moveInput,
                         basisRightXY: headingRightXY,
                         basisForwardXY: headingForwardXY,
                         jumpPressedEdge: jumpPending,
                         dt: thirdSimFixedDt)
    jumpPending = false

    thirdPhysicsWorld.step(body: &thirdCharacterBody, dt: thirdSimFixedDt)
    // camera follow uses body.position
}

objectPosition = thirdCharacterBody.position
```

---

## 5) Static colliders：ground + AABB（用于验证阻挡/落地）

```swift
// Path: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Function: init()
// Purpose (after): 配置 groundZ0 + 若干 AABB 静态障碍物（可见性不要求）。
thirdPhysicsWorld.staticColliders = [
    .groundZ0,
    .aabb(.init(min: SIMD3<Float>(0.8, -0.2, 0.0),
                max: SIMD3<Float>(1.4, 0.6, 1.0))),
    .aabb(.init(min: SIMD3<Float>(-1.8, 1.0, 0.0),
                max: SIMD3<Float>(-1.0, 1.8, 1.0))),
]
```

---

## Files changed

- **Added**: `GameEngine_Ver_1/PhysicsTypes.swift`
- **Added**: `GameEngine_Ver_1/PhysicsWorld.swift`
- **Added**: `GameEngine_Ver_1/Runtime/ThirdPersonCharacterController.swift`
- **Updated**: `GameEngine_Ver_1/Runtime/Nier2BScene.swift`

---

## Test plan（手工验证）

1. third-person：按 **Space**（49）跳跃：上升→下降→落地（grounded 后可再次跳）。\n
2. WASD 水平移动：与原有 heading basis 一致。\n
3. 靠近 AABB：应被阻挡/推回，不应穿透。\n
4. 切回 orbit/fly：行为不受影响。\n

