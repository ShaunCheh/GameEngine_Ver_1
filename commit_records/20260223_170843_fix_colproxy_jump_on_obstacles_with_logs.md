20260223_170843_fix_colproxy_jump_on_obstacles_with_logs

## Summary

- **Problem**: 角色站在 `Nier2BScene` 里的两个红色障碍物（AABB box）顶面时，经常“按空格跳不起来”。
- **Root cause**（通过日志确认）：
  - **COL 代理碰撞模式**里，`CollisionProxyCharacterSystem.resolveCompoundVsAABB` 使用 SAT/MTV 结果时，`mtv.normal` 的符号约定与“接触法线/grounded 判定”的期望不一致，导致顶面接触时 grounded 判定不稳定。
  - 同时在 fixed-step 里，`jumpPressedEdge` 只在“控制器执行时 grounded==true”才会触发；如果角色是在**同一个 fixed-step 的碰撞求解阶段**才变 grounded，则 jump edge 会被消费掉（体感：站在箱子上按空格没反应）。
- **Fixes**：
  - 添加一组只在按下 jump 的那一帧触发的日志（`[JumpDbg]` / `[ColProxyJumpDbg]`）用于定位 grounded 与 MTV 符号问题。
  - 将 AABB 接触法线统一为 `contactN = -mtv.normal`，并用它来做 **kill inward velocity** 与 **grounded 判定**。
  - 在 `Nier2BScene` fixed-step 中实现 **same-step buffered jump**：若 jump edge 到来时未 grounded，但在该步碰撞后变 grounded，则立刻触发一次跳跃，避免“落地同一步吞 jump edge”。
  - 在 COL 角色的速度回写阶段，当 `isGrounded==true` 且 `velocity.z<0` 时钳为 0，抑制“微下落”导致 grounded 抖动，从而让跳跃更稳定。

## Repro setup (scene)

- **File**: `GameEngine_Ver_1/Runtime/Nier2BScene.swift`
- **Static colliders**（红色障碍物）：两个 `.aabb`，分别在 `(0.8..1.4, -0.2..0.6, 0..1)` 与 `(-1.8..-1.0, 1.0..1.8, 0..1)`。

```210:230:GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Phase 1 (physics systemization): declare static colliders as World data.
do {
    let ground = w.createEntity()
    w.physics.staticColliders[ground] = StaticColliderComponent(.groundZ0)

    // Small box obstacle near origin (block strafing/forward movement).
    let box1 = w.createEntity()
    w.physics.staticColliders[box1] = StaticColliderComponent(.aabb(.init(
        min: SIMD3<Float>(0.8, -0.2, 0.0),
        max: SIMD3<Float>(1.4, 0.6, 1.0)
    )))

    // Another box to the left.
    let box2 = w.createEntity()
    w.physics.staticColliders[box2] = StaticColliderComponent(.aabb(.init(
        min: SIMD3<Float>(-1.8, 1.0, 0.0),
        max: SIMD3<Float>(-1.0, 1.8, 1.0)
    )))
}
```

## Logging added (to locate the bug)

### 1) Jump edge chain logging (`[JumpDbg]`)

- **File**: `GameEngine_Ver_1/Runtime/Nier2BScene.swift`
- **Function**: `updateThirdPerson(input:dt:)`
- **Goal**: 只在 jump edge 的那一帧，打印 fixed-step 内：
  - `grounded`（控制器前/后、碰撞后）
  - `pos` / `velocity`
  - 当前碰撞模式（sphere / colProxyCompoundOBB）

```816:967:GameEngine_Ver_1/Runtime/Nier2BScene.swift
var jumpPending = jumpPressedEdge
while world.physics.simAccumulator >= fixedDt, steps < maxSteps {
    #if DEBUG
    let debugJumpThisSubstep = jumpPending
    if debugJumpThisSubstep { print("[JumpDbg] jumpEdge=1 mode=\\(characterCollisionMode)") }
    #endif

    switch characterCollisionMode {
    case .colProxyCompoundOBB:
        let groundedBeforeCtrlCol = world.physics.collisionProxyCharacters[characterEntity]?.isGrounded ?? false
        // ... log preCtrl / postCtrl ...
        // ... run controller ...
        // ... run collision ...
        // ... log postColl ...
    default:
        break
    }
}
```

### 2) Collision MTV/normal logging (`[ColProxyJumpDbg]`)

- **File**: `GameEngine_Ver_1/Systems/CollisionProxyCharacterSystem.swift`
- **Function**: `step(world:entity:dt:)` + `resolveCompoundVsAABB(...)`
- **Goal**: 只在 jump edge 的那一步 collision solver 内打印：
  - AABB 的 min/max
  - `mtv.normal` / `mtv.translation`
  - `n.z` 与 `(-n).z`，以及两者各自是否满足 grounded 阈值（`> 0.7`）
  - `vn(contact)` 与 `vn(mtvN)`，用于验证“kill inward velocity”使用的法线符号是否正确

```10:194:GameEngine_Ver_1/Systems/CollisionProxyCharacterSystem.swift
#if DEBUG
static func debugArm(entity: EntityId, steps: Int = 1) { /* ... */ }
#endif

// In resolveCompoundVsAABB(...)
if debug {
    print("[ColProxyJumpDbg] aabb min=\\(aabb.min) max=\\(aabb.max)"
          + " mtvN=\\(n) mtvT=\\(mtv.translation)"
          + " n.z=\\(n.z) (-n).z=\\(nFlip.z)"
          + " grounded(n)=\\((n.z > 0.7) ? 1 : 0) grounded(-n)=\\((nFlip.z > 0.7) ? 1 : 0)")
}
```

## Diagnosis from logs (what we observed)

一个典型片段（用户现场输出）：

```text
[JumpDbg] jumpEdge=1 mode=colProxyCompoundOBB
[JumpDbg] preCtrl colProxy grounded=0 ...
...
[ColProxyJumpDbg] ... mtvN=(0,0,-1) mtvT=(0,0,+eps) n.z=-1 (-n).z=1 grounded(-n)=1
...
[JumpDbg] postColl colProxy grounded=1 ...
```

Interpretation:

- jump edge 发生时，控制器执行那一刻 `grounded==0` → 不会写入 `v.z = jumpSpeed`。
- 同一个 fixed-step 内，碰撞求解阶段才把角色投影到箱子顶面并令 `grounded==1`。
- `mtv.translation` 把角色推出障碍物，但 `mtv.normal` 的符号与我们期望的“接触法线（B->A）”不一致：顶面接触时往往需要用 `-mtv.normal` 才得到 `z>0`。
- 原实现会把 `jumpPending` 在控制器后直接清掉，因此“落地同一步”会吞掉 jump edge。

## Fixes (before/after)

### 1) Fix: AABB 接触法线符号统一（`contactN = -mtv.normal`）

- **File**: `GameEngine_Ver_1/Systems/CollisionProxyCharacterSystem.swift`
- **Function**: `resolveCompoundVsAABB(transform:proxiesModel:aabb:velocity:grounded:debug:)`

#### Before

- grounded 判定与 kill inward velocity 直接用 `mtv.normal`：

```text
vn = dot(v, mtv.normal)
if vn < 0: v -= mtv.normal * vn
if mtv.normal.z > 0.7: grounded = true
```

#### After

- 将接触法线定义为 “从 collider(B) 指向 character(A)”：
  - `contactN = -mtv.normal`
  - 用 `contactN` 做速度投影与 grounded 判定

```179:192:GameEngine_Ver_1/Systems/CollisionProxyCharacterSystem.swift
let contactN = -mtv.normal
let vn = simd_dot(velocity, contactN)
if vn < 0 { velocity -= contactN * vn }
if contactN.z > 0.7 { grounded = true }
```

### 2) Fix: grounded 时抑制向下速度（减少 grounded 抖动）

- **File**: `GameEngine_Ver_1/Systems/CollisionProxyCharacterSystem.swift`
- **Function**: `step(world:entity:dt:)`

#### Before

- 碰撞投影后直接用位置差回写速度：`v = (posAfter - posBefore) / dt`。
- 这会把轻微的向下漂移带回来，导致 grounded 在边界条件下抖动。

#### After

```78:84:GameEngine_Ver_1/Systems/CollisionProxyCharacterSystem.swift
comp.velocity = (t.position - prevPos) / dt
if comp.isGrounded, comp.velocity.z < 0 {
    comp.velocity.z = 0
}
```

### 3) Fix: same-step buffered jump（避免“落地同一步吞 jump edge”）

- **File**: `GameEngine_Ver_1/Runtime/Nier2BScene.swift`
- **Function**: `updateThirdPerson(input:dt:)`

#### Before

- 每个 fixed-step 子步中，控制器执行后无条件 `jumpPending = false`。
- 如果角色在该子步的碰撞阶段才变 grounded，jump edge 已被消费，导致“站在箱子上按空格没反应”。

#### After

- 只有当 **控制器执行时确实 grounded**（即 jump 真正触发）才消费 jump。
- 若 `jumpPending==true` 且碰撞后 `grounded==true`，则在同一步直接补触发一次跳跃（buffered）。

```910:967:GameEngine_Ver_1/Runtime/Nier2BScene.swift
let groundedBeforeCtrlCol = world.physics.collisionProxyCharacters[characterEntity]?.isGrounded ?? false
// Consume jump only if it actually fired (was grounded when controller ran).
if jumpPending, groundedBeforeCtrlCol { jumpPending = false }

CollisionProxyCharacterSystem.step(world: &world, entity: characterEntity, dt: fixedDt)

// Same-step buffered jump: if we became grounded during collision solving, allow jump now.
if jumpPending, var c = world.physics.collisionProxyCharacters[characterEntity], c.isGrounded {
    let cfg = ProxyCharacterControllerSystem.Config()
    c.velocity.z = cfg.jumpSpeed
    c.isGrounded = false
    world.physics.collisionProxyCharacters[characterEntity] = c
    jumpPending = false
}
```

