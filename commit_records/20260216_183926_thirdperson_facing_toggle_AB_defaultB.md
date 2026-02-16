20260216_183926_thirdperson_facing_toggle_AB_defaultB

## Summary

- **新增 ThirdPerson 朝向模式可切换**：在 `Nier2BScene` 增加 `ThirdFacingMode`（A/B 两套策略），并提供 macOS **Y(keyCode=16)** 一键切换。\n
- **默认改为方案B**：third-person 下默认使用 **方案B（cameraProjected）**：模型朝向始终对齐“相机看向方向投影到 world XY”。\n
- **保留方案A**：仍可切回 **方案A（moveDirection）**：模型朝向对齐“移动方向（输入优先，没输入用速度）”。\n

---

## 1) 新增 ThirdFacingMode + 默认值（默认方案B）

### Before（没有朝向模式；等价“只有方案A逻辑”）

```swift
// Path: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Purpose (before): third-person 朝向没有模式开关；desired 只能按 moveInput/velocity 推导。
private var thirdRig = ThirdPersonCameraRig()
private var motor = CharacterMotor()
private var thirdSimAccumulator: Float = 0
private let thirdSimFixedDt: Float = 1.0 / 120.0
```

### After（新增枚举，并默认 `.cameraProjected`）

```swift
// Path: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Types: ThirdFacingMode / thirdFacingMode
// Purpose (after):
// - moveDirection: 方案A（朝向=移动方向）\n
// - cameraProjected: 方案B（朝向=相机看向方向投影）\n
// - third-person 默认使用方案B
private enum ThirdFacingMode: String, Equatable {
    /// Scheme A: model faces the move direction (input first, else velocity).
    case moveDirection
    /// Scheme B: model faces the camera look direction projected onto world XY (independent of movement).
    case cameraProjected
}

/// Default: Scheme B (more typical TPS feel: model follows camera heading).
private var thirdFacingMode: ThirdFacingMode = .cameraProjected
```

---

## 2) macOS：按 Y(keyCode=16) 在 A/B 之间切换（edge-trigger）

### Before（没有切换键）

### After（Y 键切换并打印当前模式）

```swift
// Path: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Function: update(input:viewportRectPxTopLeft:)
// Purpose (after):
// - 复用 prevPressedKeys 进行 edge-trigger\n
// - Y=16 切换 thirdFacingMode，并打印日志
let toggleFacingKeyCode = 16
if input.pressedKeys.contains(toggleFacingKeyCode), !prevKeys.contains(toggleFacingKeyCode) {
    thirdFacingMode = (thirdFacingMode == .moveDirection) ? .cameraProjected : .moveDirection
    print("[ThirdFacing] mode=\\(thirdFacingMode.rawValue)")
}
```

---

## 3) updateThirdPerson：desired 来源按模式切换（A=移动方向，B=相机投影方向）

### Before（desired 只能按方案A：输入优先，否则速度）

```swift
// Path: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Function: updateThirdPerson(input:dt:)
// Purpose (before): desired 只支持 moveInput/velocity（等价方案A）。
var desired = SIMD3<Float>(0, 0, 0)
if moveInput.x != 0 || moveInput.y != 0 {
    desired = rightXY * moveInput.x + forwardXY * moveInput.y
} else {
    desired = motor.velocity
}
```

### After（switch thirdFacingMode：A 或 B）

```swift
// Path: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Function: updateThirdPerson(input:dt:)
// Purpose (after):
// - moveDirection: 输入优先，否则 velocity\n
// - cameraProjected: desired = forwardXY（相机看向方向投影到 world XY）
var desired = SIMD3<Float>(0, 0, 0)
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

> 后续 yaw-only + turn-rate clamp 的逻辑保持不变：仍然是围绕 `worldUp=(0,0,1)` 平滑旋转 `objectOrientation`，只是“期望朝向向量 desired”的来源变成可切换。\n

---

## Files changed

- **Updated**: `GameEngine_Ver_1/Runtime/Nier2BScene.swift`

---

## Test plan（手工验证）

1. 进入 thirdPerson（`T`）。\n
2. 不按 WASD，仅移动鼠标转镜头：模型朝向会跟随镜头水平朝向（默认方案B）。\n
3. 按 `Y`：切到方案A。\n
4. 按住 `W` 或斜向 `W+D`：模型朝向对齐移动方向；松手后若仍滑行则继续对齐速度方向。\n

