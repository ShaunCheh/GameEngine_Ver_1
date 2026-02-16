20260216_135531_flycamera_yaw_axis_camera_up

## Summary

- **Fly 模式 mouse-look 的 yaw 轴修改**：鼠标左右移动时，yaw 从“绕固定 `worldUp`”改为“绕 **相机自身当前 `up`**”。\n
- **仍保持无 roll**：yaw/pitch 完成后继续调用 `removeRoll(worldUp:)`（worldUp 仍为 `+Z`），保证鼠标 look 不引入倾斜。\n

---

## 修改点：Nier2BScene.updateFly 从 Scheme A（worldUp yaw）切换为“cameraUp yaw”

### Before（yaw 绕固定 worldUp：`lookNoRollWorldUp`）

```swift
// Path: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Function: updateFly(input:dt:)
// Purpose (before):
// - Scheme A：yaw 绕固定 worldUp（这里传入 worldUp = +Z）。
// - pitch 绕相机 right。
// - 之后 removeRoll(worldUp:) 保持无 roll。
if dx != 0 || dy != 0 {
    let yaw = -dx * flyLookSpeedRadPerPx
    let pitch = dy * flyLookSpeedRadPerPx
    flyCamera.lookNoRollWorldUp(
        yawDeltaRadians: yaw,
        pitchDeltaRadians: pitch,
        worldUp: SIMD3<Float>(0, 0, 1)
    )
}
```

### After（yaw 绕相机当前 up：`lookNoRoll`）

```swift
// Path: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Function: updateFly(input:dt:)
// Purpose (after):
// - yaw 轴改为相机自身当前 up（由 FlyCamera.look 的 yaw 语义决定）。
// - 然后仍 removeRoll(worldUp:+Z)，保证 mouse-look 不引入 roll。
if dx != 0 || dy != 0 {
    let yaw = -dx * flyLookSpeedRadPerPx
    let pitch = dy * flyLookSpeedRadPerPx
    flyCamera.lookNoRoll(
        yawDeltaRadians: yaw,
        pitchDeltaRadians: pitch,
        worldUp: SIMD3<Float>(0, 0, 1)
    )
}
```

---

## 关联语义（供理解）：FlyCamera.look / lookNoRoll

> 本次只改调用点，但 yaw 轴改变的根因是 `FlyCamera.look` 的 yaw 语义：绕相机“当前 up”旋转。\n

```swift
// Path: GameEngine_Ver_1/Runtime/FlyCamera.swift
// Function: look(yawDeltaRadians:pitchDeltaRadians:)
// Purpose:
// - yaw：绕相机当前 up（world-space axis = current up）\n
// - pitch：绕相机当前 right
mutating func look(yawDeltaRadians: Float, pitchDeltaRadians: Float) {
    if yawDeltaRadians != 0 {
        let axis = simd_normalize(up)
        orientation = simd_normalize(simd_quatf(angle: yawDeltaRadians, axis: axis) * orientation)
    }
    if pitchDeltaRadians != 0 {
        let axis = simd_normalize(right)
        orientation = simd_normalize(simd_quatf(angle: pitchDeltaRadians, axis: axis) * orientation)
    }
}
```

```swift
// Path: GameEngine_Ver_1/Runtime/FlyCamera.swift
// Function: lookNoRoll(yawDeltaRadians:pitchDeltaRadians:worldUp:)
// Purpose:
// - 先按“cameraUp yaw + cameraRight pitch”做 look\n
// - 再 removeRoll(worldUp:)：保持无 roll（worldUp 仍由调用方传入，这里是 +Z）
mutating func lookNoRoll(yawDeltaRadians: Float, pitchDeltaRadians: Float, worldUp: SIMD3<Float>) {
    if yawDeltaRadians == 0, pitchDeltaRadians == 0 { return }
    look(yawDeltaRadians: yawDeltaRadians, pitchDeltaRadians: pitchDeltaRadians)
    removeRoll(worldUp: worldUp)
}
```

