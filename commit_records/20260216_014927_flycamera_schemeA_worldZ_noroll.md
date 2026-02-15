20260216_014927_flycamera_schemeA_worldZ_noroll

## Summary

- **Fly 鼠标 look 实施方案 A**：yaw 绕固定 `worldUp`，pitch 绕相机 `right`，并在每次 look 后执行 `removeRoll(worldUp:)`，保证鼠标上下/左右移动**不再引入 roll（倾斜）**。
- **worldUp 轴修改**：将 Fly 模式用于 yaw/去-roll/日志的 `worldUp` 从 `+Y (0,1,0)` 改为 `+Z (0,0,1)`（即“绕 worldZ”）。
- **CamDbg 更新**：`yprDeg` 的估算从“写死 worldUp=+Y 的推导”改为“基于可配置 worldUp（本次为 +Z）”的推导，避免日志在更换 worldUp 后误导。

## 1) FlyCamera：新增 Scheme A 的 look 接口（yaw 绕 worldUp + 去 roll）

### Before（只有 Scheme B：yaw 绕相机当前 up；无法保证 yaw 轴固定为 worldUp）

```swift
// Path: GameEngine_Ver_1/Runtime/FlyCamera.swift
// Function: lookNoRoll(yawDeltaRadians:pitchDeltaRadians:worldUp:)
// Purpose (before):
// - Scheme B：yaw/pitch 先绕相机当前 up/right 做增量旋转。
// - 然后 removeRoll(worldUp:) 才把姿态投影回“无 roll”子空间。
// - 但 yaw 轴不是固定 worldUp（它会随相机 up 变化）。
mutating func lookNoRoll(yawDeltaRadians: Float, pitchDeltaRadians: Float, worldUp: SIMD3<Float>) {
    if yawDeltaRadians == 0, pitchDeltaRadians == 0 { return }
    look(yawDeltaRadians: yawDeltaRadians, pitchDeltaRadians: pitchDeltaRadians)
    removeRoll(worldUp: worldUp)
}
```

### After（新增 Scheme A：yaw 固定绕 worldUp；pitch 绕相机 right；并去 roll）

```swift
// Path: GameEngine_Ver_1/Runtime/FlyCamera.swift
// Function: lookNoRollWorldUp(yawDeltaRadians:pitchDeltaRadians:worldUp:)
// Purpose (after):
// - Scheme A（FPS 常用）：yaw 固定绕 worldUp（由调用者指定，本次改为 worldZ）。
// - pitch 绕相机当前 right。
// - 每次 look 后 removeRoll(worldUp:)：确保鼠标 look 不引入 roll（地平线不再倾斜）。
mutating func lookNoRollWorldUp(yawDeltaRadians: Float, pitchDeltaRadians: Float, worldUp: SIMD3<Float>) {
    if yawDeltaRadians == 0, pitchDeltaRadians == 0 { return }

    if yawDeltaRadians != 0 {
        let axis = simd_normalize(worldUp)
        orientation = simd_normalize(simd_quatf(angle: yawDeltaRadians, axis: axis) * orientation)
    }

    if pitchDeltaRadians != 0 {
        let axis = simd_normalize(right)
        orientation = simd_normalize(simd_quatf(angle: pitchDeltaRadians, axis: axis) * orientation)
    }

    removeRoll(worldUp: worldUp)
}
```

## 2) Nier2BScene：updateFly 从 Scheme B 切换到 Scheme A

### Before（mouse-look 调用 Scheme B：yaw 轴跟随相机 up）

```swift
// Path: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Function: updateFly(input:dt:)
// Purpose (before):
// - 鼠标 look 使用 Scheme B：先绕相机 up/right 旋转，再 removeRoll。
// - yaw 轴不是固定 worldUp，因此在某些姿态下容易出现“偏航轴漂移”的体感。
let yaw = -dx * flyLookSpeedRadPerPx
let pitch = dy * flyLookSpeedRadPerPx
flyCamera.lookNoRoll(yawDeltaRadians: yaw,
                     pitchDeltaRadians: pitch,
                     worldUp: SIMD3<Float>(0, 1, 0))
```

### After（mouse-look 调用 Scheme A：yaw 固定绕 worldUp；并在本次改为绕 worldZ）

```swift
// Path: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Function: updateFly(input:dt:)
// Purpose (after):
// - Scheme A：yaw 固定绕 worldUp；pitch 绕相机 right；并 removeRoll，保证鼠标 look 不引入 roll。
// - 本次把 worldUp 改为 worldZ=(0,0,1)：即“绕 worldZ 做 yaw”。
let yaw = -dx * flyLookSpeedRadPerPx
let pitch = dy * flyLookSpeedRadPerPx
flyCamera.lookNoRollWorldUp(yawDeltaRadians: yaw,
                            pitchDeltaRadians: pitch,
                            worldUp: SIMD3<Float>(0, 0, 1))
```

## 3) 轴修改：进入 Fly 时的去-roll 参考轴从 +Y 改为 +Z

### Before（以 +Y 为 worldUp 扶正）

```swift
// Path: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Function: update(input:viewportRectPxTopLeft:)  (orbit -> fly toggle)
// Purpose (before): 进入 fly 后用 worldUp=+Y 扶正（去 roll）。
flyCamera.removeRoll(worldUp: SIMD3<Float>(0, 1, 0))
```

### After（以 +Z 为 worldUp 扶正：绕 worldZ 作为“竖直轴”）

```swift
// Path: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Function: update(input:viewportRectPxTopLeft:)  (orbit -> fly toggle)
// Purpose (after): 进入 fly 后用 worldUp=+Z 扶正（去 roll）。
flyCamera.removeRoll(worldUp: SIMD3<Float>(0, 0, 1))
```

## 4) CamDbg：从写死 worldUp=+Y 改为 worldUp=+Z 的 ypr 估算

### Before（yaw/pitch/roll 默认假设 worldUp=+Y）

```swift
// Path: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Function: debugLogCameraIfNeeded(now:)
// Purpose (before):
// - 直接从 forward 推 yaw/pitch（假设 worldUp=+Y）。
// - roll 参考也固定 worldUp=(0,1,0)。
let yawRad = atan2(f.x, -f.z)
let pitchRad = asin(f.y)

let worldUp = SIMD3<Float>(0, 1, 0)
var rightRef = simd_cross(worldUp, f)
// ... compute roll around f ...
```

### After（ypr 相对 worldUp=+Z 估算，避免“轴改了但日志还按 +Y 算”）

```swift
// Path: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Function: debugLogCameraIfNeeded(now:)
// Purpose (after):
// - worldUp 固定为 +Z（本次需求：绕 worldZ）。
// - pitch：相对 worldUp 的仰角（atan2）。
// - yaw：在水平面（⊥worldUp）内相对一个参考方向的角度。
// - roll：仍按“无 roll 参考 upRef”与当前 up 的夹角计算。
let worldUp = SIMD3<Float>(0, 0, 1) // worldUp = +Z (requested)
// pitchRad = atan2(dot(f, wUp), length(fHoriz))
// yawRad: computed in the plane around wUp (degenerate when forward ~ parallel to wUp)
var rightRef = simd_cross(wUp, f)
// ... compute roll around f ...
```

