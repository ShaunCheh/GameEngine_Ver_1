20260216_190556_thirdperson_heading_from_yaw_fix_strafe_facing

## Summary

- **修复 third-person 下 A/D 横移导致模型朝向漂移**：把 third-person 的移动/朝向基向量从 **(pivot - eye) 的投影** 改为 **由 `thirdRig.yawRad` 直接生成的水平 heading**（做法1）。\n
  - 原因：`pivot-eye` 会受相机弹簧跟随滞后影响，横移时该向量在 XY 平面旋转，导致 `forwardXY` 变化，模型 yaw 被带着转。\n
  - 修复：用 yaw 生成的 headingForward/Right 做移动基向量与朝向目标，横移不会改变 heading。\n
- **调试日志增强**：`[ThirdFacingDbg]` 现在同时打印 `headingYawDeg / headingForwardYawDeg / pivotEyeYawDeg`，方便验证 pivot-eye 会漂移但 heading 不漂移。\n

---

## 1) updateThirdPerson：移动基向量改为 yaw-heading（替代 pivot-eye 投影）

### Before（forwardXY 来自 pivot-eye 投影；会被 spring/lag 影响）

```swift
// Path: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Function: updateThirdPerson(input:dt:)
// Purpose (before):
// - forwardXY = proj(pivot - eye, onto worldXY)\n
// - rightXY = forwardXY × worldUp\n
// - motor.step 使用 rightXY/forwardXY
let pivot = thirdRig.pivot(for: motor.position, worldUp: worldUp)
var camForward = pivot - thirdRig.eye
var forwardXY = camForward - worldUp * simd_dot(camForward, worldUp)
forwardXY = simd_normalize(forwardXY)

let rightXY = simd_normalize(simd_cross(forwardXY, worldUp))

motor.step(moveInput: moveInput,
           basisRight: rightXY,
           basisForward: forwardXY,
           dt: thirdSimFixedDt)
```

### After（做法1：用 `thirdRig.yawRad` 生成稳定 headingForwardXY/headingRightXY）

```swift
// Path: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Function: updateThirdPerson(input:dt:)
// Purpose (after):
// - headingForwardXY 由 thirdRig.yawRad 绕 worldUp(+Z) 旋转 local +Y 得到\n
// - headingRightXY = headingForwardXY × worldUp\n
// - motor.step 使用 headingRightXY/headingForwardXY，横移不会让 heading 漂移
let qYaw = simd_quatf(angle: thirdRig.yawRad, axis: worldUp)
var headingForwardXY = qYaw.act(SIMD3<Float>(0, 1, 0)) // +Y is forward
headingForwardXY -= worldUp * simd_dot(headingForwardXY, worldUp)
headingForwardXY = simd_normalize(headingForwardXY)

let headingRightXY = simd_normalize(simd_cross(headingForwardXY, worldUp))

motor.step(moveInput: moveInput,
           basisRight: headingRightXY,
           basisForward: headingForwardXY,
           dt: thirdSimFixedDt)
```

---

## 2) 朝向目标：由 headingForwardXY 驱动（A/B 模式不变，desired 来源更稳定）

### Before（desired 依赖 forwardXY；forwardXY 会随 pivot-eye 漂移）

```swift
// Path: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Function: updateThirdPerson(input:dt:)
// Purpose (before): desired 使用 forwardXY（pivot-eye 投影）。
switch thirdFacingMode {
case .moveDirection:
    if moveInput.x != 0 || moveInput.y != 0 { desired = forwardXY }
    else { desired = motor.velocity }
case .cameraProjected:
    desired = forwardXY
}
```

### After（desired 使用 headingForwardXY；横移不再引入额外 yaw 漂移）

```swift
// Path: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Function: updateThirdPerson(input:dt:)
// Purpose (after):
// - moveDirection: 有输入时 desired=headingForwardXY；无输入滑行时 desired=velocity\n
// - cameraProjected: desired=headingForwardXY
switch thirdFacingMode {
case .moveDirection:
    if moveInput.x != 0 || moveInput.y != 0 { desired = headingForwardXY }
    else { desired = motor.velocity }
case .cameraProjected:
    desired = headingForwardXY
}
```

---

## 3) 日志：同时打印 headingYaw 与 pivot-eyeYaw 用于验证

### After（新增字段：headingYawDeg/headingForwardYawDeg/pivotEyeYawDeg）

```swift
// Path: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Function: updateThirdPerson(input:dt:)  (facing block)
// Purpose (after):
// - headingYawDeg: thirdRig.yawRad（应稳定）\n
// - headingForwardYawDeg: headingForwardXY 的 yaw（应与 headingYawDeg 一致）\n
// - pivotEyeYawDeg: proj(pivot-eye) 的 yaw（可能随 spring/lag 漂移，用于对照）
print("[ThirdFacingDbg]"
      + " headingYawDeg=..."
      + " headingForwardYawDeg=..."
      + " pivotEyeYawDeg=..."
      + " curYawDeg=..."
      + " desiredYawDeg=..."
      + " deltaYawDeg=..."
      + " maxDeltaDeg=...")
```

---

## Files changed

- **Updated**: `GameEngine_Ver_1/Runtime/Nier2BScene.swift`

---

## Test plan（手工验证）

1. third-person 下按住 `A` 或 `D` 横移：\n
   - `pivotEyeYawDeg` 可能变化（相机 spring 滞后），但 `headingYawDeg/headingForwardYawDeg` 应保持稳定。\n
   - 模型朝向应不再被横移带着转（除非你在移动鼠标改变 yaw）。\n
2. 移动鼠标改变 yaw：`headingYawDeg` 变化，模型朝向随之平滑变化（限速）。\n

