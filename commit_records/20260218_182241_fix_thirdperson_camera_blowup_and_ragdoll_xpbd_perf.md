20260218_182241_fix_thirdperson_camera_blowup_and_ragdoll_xpbd_perf

## Summary

- **Issue A (Camera)**: 在 FPS 降到很低（例如 ragdoll 开启后）时，从 `fly` 模式按 `T` 切到 `thirdPerson`，镜头会指数级“甩远”（位置数值爆炸）。
- **Issue B (Performance)**: 按 `R` 开启 ragdoll 后，XPBD 刚体 + 关节约束计算量激增，FPS 从 60 掉到个位数（约 8）。

## Root cause

### A) Third-person rig 在低 FPS 下数值不稳定

`thirdRig.step(...)` 是带速度状态的平滑/弹簧类积分；当帧时间 `dt` 变大（FPS 崩溃）时，如果仍按原样积分，容易出现数值发散，表现为相机位置每帧倍增增长（你日志中从几十到百万、再到 1e8 的趋势）。

### B) XPBD 在“重力为 0 且刚体静止”时仍做完整求解

进入 ragdoll 后默认把 `world.physics.xpbdGravity = .zero`（用于展示/调试冻结初始姿态），但 `WorldXPBDPhysicsSystem.step` 仍会：
- 累积 accumulator 并做多个 substep
- 每个 substep 对所有 capsule bodies 做一次积分/接触投影
- 对所有 ball-socket joints 做 `iterations` 次求解（并且每次迭代都重新排序 joint keys）

这些在“没有任何运动”时是纯浪费，导致 CPU 负载显著上升、帧率崩溃，从而进一步放大 A 的相机不稳定问题。

## Changes (before/after)

### 1) 修复相机甩远：切入 third-person 时清零 eyeVelocity + ragdoll 分支 clamp dt

- **File**: `GameEngine_Ver_1/Runtime/Nier2BScene.swift`

#### 1.1 从 `orbit` / `fly` 切到 `thirdPerson` 时，清零 `thirdRig.eyeVelocity`

- **Function**: `update(input:viewportRectPxTopLeft:)`（`T` 键切换相机模式的分支）

**Before**

```swift
thirdRig.syncFromCurrentView(...)
// (eyeVelocity 保留旧状态)
```

**After**

```383:422:GameEngine_Ver_1/Runtime/Nier2BScene.swift
            case .orbit:
                // Orbit -> ThirdPerson (sync rig from current orbit eye)
                cameraMode = .thirdPerson
                // ...
                thirdRig.syncFromCurrentView(eye: camera.eye, pivot: pivot, worldUp: worldUp)
                // Prevent spring instability when frame dt is large (e.g. ragdoll heavy frames).
                thirdRig.eyeVelocity = .zero
            // ...
            case .fly:
                // Fly -> ThirdPerson (sync rig from current fly eye)
                cameraMode = .thirdPerson
                // ...
                thirdRig.syncFromCurrentView(eye: flyCamera.position, pivot: pivot, worldUp: worldUp)
                // Prevent spring instability when frame dt is large (e.g. ragdoll heavy frames).
                thirdRig.eyeVelocity = .zero
```

#### 1.2 ragdoll 开启时，third-person 只更新相机 rig，并对 dt 做上限限制

- **Function**: `updateThirdPerson(input:dt:)`

**Before**

```swift
thirdRig.step(pivot: pivot, dt: dt, worldUp: worldUp)
```

**After**

```766:771:GameEngine_Ver_1/Runtime/Nier2BScene.swift
        if isCharacterRagdollEnabled {
            let pivot = thirdRig.pivot(for: objectPosition, worldUp: worldUp)
            // Clamp dt to avoid spring integration blow-up when FPS collapses.
            let safeDt = min(dt, 1.0 / 60.0)
            thirdRig.step(pivot: pivot, dt: safeDt, worldUp: worldUp)
            return
        }
```

### 2) ragdoll 期间降低 XPBD substep 压力：固定步改为 60Hz + 限制最大步数

- **File**: `GameEngine_Ver_1/Runtime/Nier2BScene.swift`
- **Functions**: `enterCharacterRagdoll()`, `exitCharacterRagdoll()`

**Before**

```swift
// uses defaults: xpbdFixedDt=1/120, xpbdMaxSteps=32
```

**After**

```573:634:GameEngine_Ver_1/Runtime/Nier2BScene.swift
    private func enterCharacterRagdoll() {
        // ...
        world.physics.xpbdGravity = .zero
        world.physics.xpbdJointIterations = 24
        // Reduce substep count under low FPS (ragdoll can be heavy).
        world.physics.xpbdFixedDt = 1.0 / 60.0
        world.physics.xpbdMaxSteps = 16
        // ...
    }

    private func exitCharacterRagdoll() {
        // ...
        world.physics.xpbdGravity = SIMD3<Float>(0, 0, -9.8)
        world.physics.xpbdFixedDt = 1.0 / 120.0
        world.physics.xpbdMaxSteps = 32
        // ...
    }
```

### 3) XPBD 性能优化：静止 + 无重力时直接跳过、joint keys 只排序一次、无效约束早退

- **File**: `GameEngine_Ver_1/Systems/WorldXPBDPhysicsSystem.swift`
- **Function**: `WorldXPBDPhysicsSystem.step(world:dt:)`

**Before**

```swift
world.physics.xpbdAccumulator += dt
while accumulator >= fixedDt { substep(...) }
// 无论是否静止/无重力都照做
```

**After**

```13:51:GameEngine_Ver_1/Systems/WorldXPBDPhysicsSystem.swift
    static func step(world: inout World, dt: Float) {
        if dt <= 0 { return }

        // Fast-path: if gravity is zero and everything is already at rest, skip expensive joint solving.
        // This is especially important when ragdoll is enabled but gravity is intentionally disabled for debugging.
        do {
            let g2 = simd_length_squared(world.physics.xpbdGravity)
            if g2 < 1e-10, !world.physics.capsuleBodies.isEmpty {
                var anyMoving = false
                for (_, comp) in world.physics.capsuleBodies {
                    let b = comp.body
                    if b.invMass <= 0 && b.invInertia <= 0 { continue }
                    let v2 = simd_length_squared(b.velocity) + simd_length_squared(b.angularVelocity)
                    if v2 > 1e-10 { anyMoving = true; break }
                }
                if !anyMoving {
                    world.physics.xpbdAccumulator = 0
                    return
                }
            }
        }
        // ... normal stepping continues ...
    }
```

- **File**: `GameEngine_Ver_1/Systems/WorldXPBDPhysicsSystem.swift`
- **Function**: `solveBallSocketJoints(world:dt:iterations:)`

**Before**：每次迭代都 `keys.sorted(...)`（额外开销）

**After**：每个 substep 排序一次

```131:150:GameEngine_Ver_1/Systems/WorldXPBDPhysicsSystem.swift
        // Stable order: sort joint entity ids once per substep.
        let keys = world.physics.xpbdBallSocketJoints.keys.sorted { $0.raw < $1.raw }
        for _ in 0..<iters {
            for jid in keys {
                guard var joint = world.physics.xpbdBallSocketJoints[jid] else { continue }
                applyBallSocket(joint: &joint, world: &world, dt: dt)
                world.physics.xpbdBallSocketJoints[jid] = joint
            }
        }
```

- **File**: `GameEngine_Ver_1/Systems/WorldXPBDPhysicsSystem.swift`
- **Function**: `applyBallSocket(joint:world:dt:)`

**After (new)**：双方都是 kinematic 时直接返回（无意义计算）

```152:170:GameEngine_Ver_1/Systems/WorldXPBDPhysicsSystem.swift
    private static func applyBallSocket(joint: inout XPBDBallSocketJointComponent, world: inout World, dt: Float) {
        // ...
        // If both bodies are effectively kinematic, constraint can't change anything.
        if a.invMass <= 0, a.invInertia <= 0, b.invMass <= 0, b.invInertia <= 0 {
            return
        }
        // ...
    }
```

## How to verify

1) 在 `fly` 模式下移动镜头，按 `T` 切换到 `thirdPerson`。
   - **Expected**: 相机不会再指数级飞走；`[CamDbg] mode=thirdPerson pos=...` 数值保持在合理范围。
2) 按 `R` 开启 ragdoll（默认 `xpbdGravity = .zero`）。
   - **Expected**: FPS 明显回升（静止时 XPBD 会 fast-path 早退），相机不会因低 FPS 而“甩远”。

