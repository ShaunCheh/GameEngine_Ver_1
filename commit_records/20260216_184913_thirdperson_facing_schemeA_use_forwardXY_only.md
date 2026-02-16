20260216_184913_thirdperson_facing_schemeA_use_forwardXY_only

## Summary

- **调整 third-person 方案A 的朝向来源**：按需求修改 `ThirdFacingMode.moveDirection` 的面向逻辑：\n
  - **移动时（有 WASD 输入）**：模型朝向不再使用合成方向 `rightXY*mx + forwardXY*my`，而是 **直接使用 `forwardXY`**（相机看向方向投影到 world XY）。\n
  - **无输入但仍滑行**：模型朝向继续对齐 `motor.velocity`（投影到 XY）。\n
- **方案B不变**：`ThirdFacingMode.cameraProjected` 仍然始终使用 `forwardXY`。\n

---

## 1) updateThirdPerson：方案A 不再使用合成方向（改为 forwardXY）

### Before（方案A：输入时用合成方向；无输入用速度）

```swift
// Path: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Function: updateThirdPerson(input:dt:)
// Purpose (before):
// - Scheme A (moveDirection): facing uses composite direction from (rightXY,forwardXY) and moveInput
// - If no input: face velocity direction
switch thirdFacingMode {
case .moveDirection:
    if moveInput.x != 0 || moveInput.y != 0 {
        desired = rightXY * moveInput.x + forwardXY * moveInput.y
    } else {
        desired = motor.velocity
    }
case .cameraProjected:
    desired = forwardXY
}
```

### After（方案A：移动时直接面向 forwardXY；无输入滑行仍用速度）

```swift
// Path: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Function: updateThirdPerson(input:dt:)
// Purpose (after):
// - Requested behavior:\n
//   - When moving (any WASD input): face forwardXY only\n
//   - When sliding (no input): face velocity direction\n
switch thirdFacingMode {
case .moveDirection:
    // When moving (any input), always face camera-forward (projected) i.e. forwardXY.
    // When sliding with no input, face velocity direction.
    if moveInput.x != 0 || moveInput.y != 0 {
        desired = forwardXY
    } else {
        desired = motor.velocity
    }
case .cameraProjected:
    desired = forwardXY
}
```

> 后续 yaw-only + turn-rate clamp 的旋转方式保持不变：仍围绕 `worldUp=(0,0,1)` 平滑更新 `objectOrientation`。\n

---

## Files changed

- **Updated**: `GameEngine_Ver_1/Runtime/Nier2BScene.swift`

---

## Test plan（手工验证）

1. third-person 进入方案A（按 `Y` 切到 `moveDirection`）。\n
2. 按住 `A/D`（不按 W）：模型应 **仍然面向 forwardXY**（不会因为横移而侧身）。\n
3. 按住 `W`：模型面向 forwardXY 并前进。\n
4. 松开按键但仍滑行：模型朝向对齐速度方向直到停下。\n

