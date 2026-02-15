20260216_005342_flycamera_6dof_movement

## Summary

- **Fly 相机改为 6DoF 平移**：WASD 使用 `flyCamera.forward/right`（不再投影到 XZ），抬头/低头时前进/后退会带来 Y 分量的移动。
- **保持 E/Q 语义**：E/Q 仍沿 worldUp=(0,1,0) 上升/下降。
- **移除平面投影缓存**：删除 `flyMoveForwardXZCached` 与相关投影代码，避免“抬头 90° 仍只水平移动”的行为。

## 1) Nier2BScene：updateFly 从“XZ 平面移动”改为“6DoF 移动”

### Before（WASD 投影到 XZ：抬头/低头不改变高度）

```swift
// Path: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Function: updateFly(input:dt:)
// Purpose (before):
// - forward 先投影到 world XZ（去掉 Y），W/S 永远只改变 X/Z。
// - E/Q 单独负责沿 worldUp 上下移动。
let worldUp = SIMD3<Float>(0, 1, 0)

var f = flyCamera.forward
f -= worldUp * simd_dot(f, worldUp)
let fLen2 = simd_length_squared(f)
if fLen2 > 1e-10 {
    flyMoveForwardXZCached = f / sqrt(fLen2)
}
let forwardXZ = flyMoveForwardXZCached
let rightXZ = simd_normalize(simd_cross(forwardXZ, worldUp))

if input.pressedKeys.contains(kW) { move += forwardXZ }
if input.pressedKeys.contains(kS) { move -= forwardXZ }
if input.pressedKeys.contains(kD) { move += rightXZ }
if input.pressedKeys.contains(kA) { move -= rightXZ }
```

### After（6DoF：WASD 沿相机 forward/right，包含垂直分量）

```swift
// Path: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Function: updateFly(input:dt:)
// Purpose (after):
// - 6DoF translation：WASD 直接沿 flyCamera.forward/right（world 向量）。
// - 抬头 90° 后按 W：position.y 上升；按 S：position.y 下降。
// - E/Q 仍沿 worldUp 上升/下降（world 坐标）。
let worldUp = SIMD3<Float>(0, 1, 0)

let forward = simd_normalize(flyCamera.forward)
let right = simd_normalize(flyCamera.right)

if input.pressedKeys.contains(kW) { move += forward }
if input.pressedKeys.contains(kS) { move -= forward }
if input.pressedKeys.contains(kD) { move += right }
if input.pressedKeys.contains(kA) { move -= right }
if input.pressedKeys.contains(kE) { move += worldUp }
if input.pressedKeys.contains(kQ) { move -= worldUp }
```

## 2) 删除 flyMoveForwardXZCached

```swift
// Path: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Purpose (after): fly 模式不再做 XZ 投影，因此删除平面 forward 缓存状态。
// - private var flyMoveForwardXZCached = ...
```

