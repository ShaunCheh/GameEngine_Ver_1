20260216_193445_thirdperson_moveDirection_no_strafe_turn

## Summary

- **third-person 方案A（moveDirection）改为“横移不转向”**：仅在 **W/S 前后移动** 时让模型朝向对齐相机 heading；纯 **A/D 横移** 时不更新模型 yaw（保持当前朝向）。\n
- **保留滑行对齐**：无输入但仍有速度时，模型仍会对齐 `motor.velocity`（投影到 world XY）。\n
- **日志增强**：在 A/D-only 且“跳过朝向更新”时也会输出一条 `[ThirdFacingDbg] ... note=skipFacing(...)`（带节流），用于确认 `deltaYaw` 不再被横移触发。\n

---

## 1) updateThirdPerson：方案A 的触发条件从“任意输入”改为“仅 W/S”

### Before（A/D 也算“moving(any input)”，会触发模型追 heading）

```swift
// Path: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Function: updateThirdPerson(input:dt:)
// Purpose (before): 方案A下，任意 WASD 输入都会使模型朝向对齐 headingForwardXY。
if moveInput.x != 0 || moveInput.y != 0 {
    desired = headingForwardXY
} else {
    desired = motor.velocity
}
```

### After（仅 W/S 才追 heading；A/D-only 跳过 facing）

```swift
// Path: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Function: updateThirdPerson(input:dt:)
// Purpose (after):
// - W/S（moveInput.y != 0）：模型朝向对齐 headingForwardXY\n
// - A/D-only（moveInput.x != 0 && moveInput.y == 0）：跳过朝向更新（保持 yaw）\n
// - 无输入：仍对齐 motor.velocity（滑行时自然）
if moveInput.y != 0 {
    desired = headingForwardXY
} else if moveInput.x != 0 {
    desired = .zero // strafe-only: skip facing update
} else {
    desired = motor.velocity
}
```

---

## 2) DEBUG：横移跳过 facing 也打印日志（节流）

### After（A/D-only 时输出 note=skipFacing）

```swift
// Path: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Function: updateThirdPerson(input:dt:)
// Purpose (after): 当 desiredLen2==0 且 A/D-only 时，打印一条说明“本 tick 跳过 facing”。
print("[ThirdFacingDbg]"
      + " mode=..."
      + " moveInput=(...,...)"
      + " headingYawDeg=..."
      + " headingForwardYawDeg=..."
      + " curYawDeg=..."
      + " note=skipFacing(desiredLen2=...)")
```

---

## Files changed

- **Updated**: `GameEngine_Ver_1/Runtime/Nier2BScene.swift`

---

## Test plan（手工验证）

1. third-person，方案A（`moveDirection`）。\n
2. 仅按 A 或 D：模型 yaw 不应变化；日志应出现 `note=skipFacing(...)`。\n
3. 按 W 或 S：模型 yaw 平滑对齐 heading。\n
4. 松开按键但仍滑行：模型 yaw 对齐速度方向直到停下。\n

