20260216_181857_thirdperson_face_move_direction_schemeA

## Summary

- **Third-person（方案A）朝向对齐移动方向**：在 `Nier2BScene.updateThirdPerson` 的 fixed-step 循环中，计算期望移动方向（优先 WASD 输入，其次 `motor.velocity`），并让 **模型绕 worldUp(+Z) 的 yaw** 以限速方式平滑旋转，使移动时朝向更自然。
- **不影响现有模式**：改动仅发生在 third-person 分支；orbit/fly 行为不变。

---

## 1) 新增 third-person 朝向参数（turn rate + 模型本地 forward 轴）

### Before（没有 third-person 面向控制参数）

```swift
// Path: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Purpose (before): third-person 只移动 objectPosition，不修改 objectOrientation 的朝向。
private var thirdRig = ThirdPersonCameraRig()
private var motor = CharacterMotor()
private var thirdSimAccumulator: Float = 0
private let thirdSimFixedDt: Float = 1.0 / 120.0
```

### After（新增 turn rate + 本地 forward 轴约定）

```swift
// Path: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Purpose (after):
// - thirdFacingTurnRateRadPerSec：每秒最大 yaw 旋转角速度（fixed dt 下转向平滑稳定）
// - objectLocalForwardAxis：模型本地 forward 轴，用于把“朝向”定义为 local +Y
private var thirdRig = ThirdPersonCameraRig()
private var motor = CharacterMotor()
private var thirdSimAccumulator: Float = 0
private let thirdSimFixedDt: Float = 1.0 / 120.0
/// Turn rate (yaw only) for making the model face its move direction in third-person.
private let thirdFacingTurnRateRadPerSec: Float = 10.0
/// Assumed model local forward axis used for facing.
/// Convention in this engine: +Y is forward (into the scene).
private let objectLocalForwardAxis = SIMD3<Float>(0, 1, 0)
```

---

## 2) updateThirdPerson：移动时模型朝向对齐移动方向（只绕 worldUp 的 yaw）

### Before（只更新位置，不更新朝向）

```swift
// Path: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Function: updateThirdPerson(input:dt:)
// Purpose (before):
// - motor.step(...) 更新 position/velocity
// - thirdRig.step(...) 更新相机跟随
// - 最后只写回 objectPosition
motor.step(moveInput: moveInput,
           basisRight: rightXY,
           basisForward: forwardXY,
           dt: thirdSimFixedDt)

let pivotAfterMove = thirdRig.pivot(for: motor.position, worldUp: worldUp)
thirdRig.step(pivot: pivotAfterMove, dt: thirdSimFixedDt, worldUp: worldUp)

objectPosition = motor.position
```

### After（方案A：朝向=移动方向；W 前进自然“面朝前”）

```swift
// Path: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Function: updateThirdPerson(input:dt:)
// Purpose (after):
// - desiredDirXY：优先用 moveInput（相机投影 basis 的 rightXY/forwardXY），否则用 motor.velocity
// - curDirXY：objectOrientation * localForwardAxis 的世界方向投影到 XY
// - deltaYaw：围绕 worldUp 的 signed 角度，从 curDirXY 转到 desiredDirXY
// - clamp：限制每 tick 最大转角 thirdFacingTurnRateRadPerSec * dt，保证平滑
motor.step(moveInput: moveInput,
           basisRight: rightXY,
           basisForward: forwardXY,
           dt: thirdSimFixedDt)

do {
    // Desired move direction on XY (input first, then velocity).
    var desired = SIMD3<Float>(0, 0, 0)
    if moveInput.x != 0 || moveInput.y != 0 {
        desired = rightXY * moveInput.x + forwardXY * moveInput.y
    } else {
        desired = motor.velocity
    }
    desired.z = 0
    if simd_length_squared(desired) > 1e-10 {
        desired = simd_normalize(desired)

        // Current model forward direction on XY.
        var cur = objectOrientation.act(objectLocalForwardAxis)
        cur -= worldUp * simd_dot(cur, worldUp)
        cur = simd_normalize(cur)

        // Signed yaw delta around worldUp.
        let sinTerm = simd_dot(simd_cross(cur, desired), worldUp)
        let cosTerm = simd_dot(cur, desired)
        var deltaYaw = atan2(sinTerm, cosTerm)

        // Clamp turn rate (smooth under fixed dt).
        let maxDelta = thirdFacingTurnRateRadPerSec * thirdSimFixedDt
        deltaYaw = min(maxDelta, max(-maxDelta, deltaYaw))

        // Apply yaw-only rotation around worldUp.
        let q = simd_quatf(angle: deltaYaw, axis: worldUp)
        objectOrientation = simd_normalize(q * objectOrientation)
    }
}

let pivotAfterMove = thirdRig.pivot(for: motor.position, worldUp: worldUp)
thirdRig.step(pivot: pivotAfterMove, dt: thirdSimFixedDt, worldUp: worldUp)

objectPosition = motor.position
```

---

## Files changed

- **Updated**: `GameEngine_Ver_1/Runtime/Nier2BScene.swift`

---

## Test plan（手工验证）

1. macOS：进入 thirdPerson（`T`）。\n
2. 按住 `W` 前进：模型会逐步旋转并面向前进方向（基于相机看向方向投影）。\n
3. 按 `A/D` 或斜向 `W+D`：模型朝向随合成方向变化。\n
4. 松开按键：若仍有速度（摩擦减速过程），模型会继续对齐速度方向（更自然）。\n

