20260216_202703_thirdperson_moveDirection_disable_noinput_velocity_facing

## Summary

- **彻底切断“横移松手滑行导致侧身”路径（方案2）**：third-person 的方案A（`ThirdFacingMode.moveDirection`）在 **no-input** 阶段不再用 `motor.velocity` 更新模型朝向。\n
- **结果**：\n
  - W/S：仍会对齐相机 heading（yaw-based `headingForwardXY`）\n
  - A/D-only：不更新朝向\n
  - no-input：不更新朝向（即使仍有侧向滑行速度）\n

---

## 1) updateThirdPerson：no-input 分支不再 face velocity

### Before（no-input 时会 face motor.velocity；横移后松手滑行会转成侧身）

```swift
// Path: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Function: updateThirdPerson(input:dt:)
// Purpose (before):
// - W/S：face headingForwardXY\n
// - A/D-only：skip\n
// - no-input：face motor.velocity（会把横移滑行速度当成朝向目标，导致侧身）
if moveInput.y != 0 {
    desired = headingForwardXY
} else if moveInput.x != 0 {
    desired = .zero // strafe-only: skip facing update
} else {
    desired = motor.velocity
}
```

### After（no-input 也 skip；不再把滑行速度用于朝向）

```swift
// Path: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Function: updateThirdPerson(input:dt:)
// Purpose (after):
// - W/S：face headingForwardXY\n
// - A/D-only：skip\n
// - no-input：skip（不再 face motor.velocity）
if moveInput.y != 0 {
    desired = headingForwardXY
} else if moveInput.x != 0 {
    desired = .zero // strafe-only: skip facing update
} else {
    desired = .zero // no-input: skip facing update
}
```

---

## Files changed

- **Updated**: `GameEngine_Ver_1/Runtime/Nier2BScene.swift`

---

## Test plan（手工验证）

1. third-person，方案A（`moveDirection`）。\n
2. 仅按 A/D 横移并松开：模型 yaw 不应在滑行阶段转成侧身。\n
3. 按 W/S：模型 yaw 仍应平滑对齐 heading。\n

