---
name: scheme3_physics_jump_basic_colliders
overview: 在 third-person 模式下引入一个轻量 PhysicsWorld：动态刚体（STL 实体）+ 重力 + 空格跳跃 + 地面 z=0 + 少量静态 AABB/Box 碰撞（阻挡/落地）。输入仍在 `Nier2BScene.updateThirdPerson` 采样，但运动/跳跃/碰撞解析在固定步长 Physics step 中完成；Orbit/Fly 不受影响。
todos:
  - id: add-physics-module
    content: 新增 `GameEngine_Ver_1/Physics/` 下 PhysicsWorld/Collider/Body/Contact 等基础类型与 step(dt)（重力+积分+碰撞解析）。
    status: pending
  - id: add-thirdperson-controller
    content: 新增 third-person 控制器：把 moveInput 映射到 body.velocity.x/y（加速度/摩擦），并在 grounded+SpaceEdge 时赋值 velocity.z=jumpImpulse。
    status: pending
  - id: wire-nier2bscene-thirdperson
    content: 在 `Nier2BScene.updateThirdPerson` 中改为驱动 physics fixed-step：计算 heading basis、Space edge-trigger（keyCode=49）、while 内 step；并在切换 third-person 时同步 body 状态。
    status: pending
  - id: add-static-colliders
    content: 初始化 groundZ0 + 1-2 个 AABB 静态碰撞体用于验证阻挡/落地。
    status: pending
  - id: write-commit-record
    content: 新增 `commit_records/<timestamp>_scheme3_physics_jump_basic_colliders.md`，记录 before/after 与关键代码。
    status: pending
isProject: false
---

# 方案3落地：PhysicsWorld + Space 跳跃 + 基础静态碰撞体（third-person only）

## 目标与范围（按你选择）

- **physicsScope**：基础碰撞（地面 + 少量静态 Box/AABB），支持落地/阻挡
- **applyTo**：仅 third-person 启用（orbit/fly 不改）
- **Jump**：Space 触发跳跃（edge-trigger），重力作用，落地后可再次跳

## 现有接入点

- third-person 已有 fixed-step loop：`[GameEngine_Ver_1/Runtime/Nier2BScene.swift](GameEngine_Ver_1/Runtime/Nier2BScene.swift)` `updateThirdPerson(input:dt:)`
- 输入只有 `pressedKeys`，edge-trigger 需用 `prevPressedKeys`（Nier2BScene 已有）
- 目前运动由 `CharacterMotor`（平面）完成，跳跃需要引入 Z 速度/重力/grounded

## 新增模块（核心文件）

- `GameEngine_Ver_1/Physics/PhysicsTypes.swift`
  - `struct PhysicsBody { var position, velocity: SIMD3<Float>; var invMass: Float; var radiusOrHalfExtents… }`
  - `enum Collider { case groundZ0; case aabb(min:SIMD3<Float>, max:SIMD3<Float>) }`
  - `struct Contact { normal: SIMD3<Float>; penetration: Float }`
- `GameEngine_Ver_1/Physics/PhysicsWorld.swift`
  - `var bodies: [PhysicsBody]`（先只用 1 个动态 body）
  - `var staticColliders: [Collider]`
  - `func step(dt: Float)`：
    - `applyGravity(worldUp:+Z)`
    - `integrate(position += velocity*dt)`
    - `solveCollisions()`：
      - ground：`if position.z < 0 { position.z=0; if velocity.z<0 {velocity.z=0}; grounded=true }`
      - AABB：最小穿透轴推回（x/y/z）+ 把速度在碰撞法向方向的分量消掉
    - 输出 `isGrounded`（或 per-body grounded）

## 控制器（把输入转成物理“期望速度/加速度”）

- `GameEngine_Ver_1/Runtime/ThirdPersonCharacterController.swift`（或放回 `Nier2BScene` 先落地）
  - 输入：`moveInput`、`headingForwardXY/rightXY`、`jumpPressedEdge`
  - 输出：修改 `body.velocity.x/y`（用 accel/摩擦类似 `CharacterMotor`）
  - Jump：若 `jumpPressedEdge && grounded` 则 `body.velocity.z = jumpImpulse`

## `Nier2BScene` 改动（只影响 third-person）

- 新增 third-person 物理世界与静态碰撞体配置：
  - `private var physics = PhysicsWorld(...)`
  - `physics.staticColliders` 初始化包含：
    - `.groundZ0`
    - 若干 `.aabb(...)`（先放 1-2 个可见/不可见障碍物用于验证）
- 在进入 third-person（按 T 切换）时：
  - 同步 `physicsBody.position = objectPosition`，`velocity = .zero`
- 在 `updateThirdPerson`：
  - 仍计算 `headingForwardXY/rightXY`
  - 计算 Space edge-trigger（macOS 通常 `keyCode=49`）：
    - `jumpEdge = spaceNow && !prevKeys.contains(49)`
  - fixed-step while：
    - `controller.apply(moveInput, headingBasis, jumpEdgeConsumedOnce)`
    - `physics.step(dt: thirdSimFixedDt)`
  - 每帧写回：`objectPosition = physicsBody.position`
- `CharacterMotor` 可先保留不删，但 third-person 迁移到 physics 后不再调用（或逐步替换掉）

## 关键实现细节（避免常见坑）

- **jumpEdge 只能消费一次**：因为一帧可能跑多次 fixed-step；用 `var jumpPending = jumpEdge`，在 while 的第一次消费后置 false。
- **AABB 解算**：
  - 先计算 `closestPoint` 或 `penetration`；更简单用“点(或球) vs AABB”来做角色碰撞：
    - 角色当球：半径 r，求球心到 AABB 的最近点，若距离 < r 则 push out
  - push out 后：把速度在 normal 方向的分量置 0（防止持续穿透）

## 验收点

- Space：按下只跳一次；落地后可再次跳
- 重力：空中上升→下降
- 地面：不会掉到 z<0
- 静态 AABB：水平移动会被挡住，且不会卡入
- orbit/fly 行为无变化

## 记录

- 用 `date` 时间戳新增 `commit_records/<ts>_scheme3_physics_jump_basic_colliders.md`
  - 新增 PhysicsWorld/Collider/Controller 的关键代码片段
  - `Nier2BScene.updateThirdPerson` 的 before/after

