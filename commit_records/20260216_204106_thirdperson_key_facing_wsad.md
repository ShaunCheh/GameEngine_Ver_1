20260216_204106_thirdperson_key_facing_wsad

## Summary

- **third-person 方案A 改为“按键决定模型朝向”**：\n
  - 按 **W**：模型朝向 `+forwardXY`\n
  - 按 **S**：模型朝向 `-forwardXY`\n
  - 按 **D**：模型朝向 `+rightXY`\n
  - 按 **A**：模型朝向 `-rightXY`\n
  - 同时按键：模型朝向合成方向（例如 W+D 为 45°）\n
- **松开后滑行阶段**：按选择恢复为 **面向 `motor.velocity`**（投影到 world XY）。\n
- `forwardXY/rightXY` 的定义保持为 yaw-heading（由 `thirdRig.yawRad` 生成），移动与朝向稳定一致。\n

---

## 1) updateThirdPerson：方案A 的 desired 从“只用 headingForward/skip”改为“WASD 合成方向”

### Before（方案A：W/S 才 face heading；A/D 与 no-input 会 skip 或不更新）

```swift
// Path: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Function: updateThirdPerson(input:dt:)
// Purpose (before): 方案A 不满足“按A朝左、按D朝右”的朝向要求。
switch thirdFacingMode {
case .moveDirection:
    if moveInput.y != 0 {
        desired = headingForwardXY
    } else if moveInput.x != 0 {
        desired = .zero // strafe-only: skip facing update
    } else {
        desired = .zero // no-input: skip facing update
    }
case .cameraProjected:
    desired = headingForwardXY
}
```

### After（方案A：按键合成方向，满足 W/A/S/D 朝向；no-input face velocity）

```swift
// Path: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Function: updateThirdPerson(input:dt:)
// Purpose (after):
// - With input: desired = right*mx + forward*my\n
//   - W(+y) -> +forward\n
//   - S(-y) -> -forward\n
//   - D(+x) -> +right\n
//   - A(-x) -> -right\n
//   - Diagonal -> composite direction (45° etc.)\n
// - No input: desired = motor.velocity (sliding)
switch thirdFacingMode {
case .moveDirection:
    if moveInput.x != 0 || moveInput.y != 0 {
        desired = headingRightXY * moveInput.x + headingForwardXY * moveInput.y
    } else {
        desired = motor.velocity
    }
case .cameraProjected:
    desired = headingForwardXY
}
```

> yaw-only + turn-rate clamp（绕 `worldUp=(0,0,1)`）的平滑旋转逻辑保持不变。\n

---

## 2) DEBUG：移除“skipFacing”日志分支，保留横移节流打印用于验证 A/D 朝向

### Before（A/D-only 会输出 note=skipFacing）

### After（A/D-only 将输出 desiredYawDeg/deltaYawDeg，验证会转向左右）

```swift
// Path: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Function: updateThirdPerson(input:dt:)
// Purpose (after): A/D-only 时 desiredYawDeg 应约为 headingForwardYawDeg +/- 90°。
print("[ThirdFacingDbg] ... desiredYawDeg=... deltaYawDeg=... ")
```

---

## Files changed

- **Updated**: `GameEngine_Ver_1/Runtime/Nier2BScene.swift`

---

## Test plan（手工验证）

1. third-person，方案A（`moveDirection`）。\n
2. 仅按 W：模型朝前（+forwardXY）。\n
3. 仅按 A：模型朝左（-rightXY）。\n
4. 仅按 S：模型朝后（-forwardXY）。\n
5. 仅按 D：模型朝右（+rightXY）。\n
6. W+D：模型朝 45°（forward+right）。\n
7. 松手滑行：模型朝向对齐 velocity。\n

