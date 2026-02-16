20260216_173307_thirdperson_scheme3_projected_forward_xy

## Summary

- **新增第三人称模式（方案3落地）**：在 `Nier2BScene` 增加 `cameraMode=.thirdPerson`，实现 **鼠标 yaw/pitch 转视角** + **WASD 驱动 STL 实体移动**（带速度/加速度/摩擦）。
- **W 的“前进方向”按需求做投影**：实体前进方向取 **相机当前看向方向** \(pivot - eye\) **投影到 world XY 平面（Z-up）**，并做退化缓存避免相机俯视/仰视时方向抖动。
- **保留现有 orbit/fly**：不删除现有模式；macOS 下 **F(3)** 仍用于 orbit↔fly，同时增加 **T(17)** 用于 thirdPerson↔(orbit/fly)。
- **复用 pointer capture**：`wantsPointerLockedToCenter` 扩展为 fly 或 thirdPerson 时为 true，thirdPerson 下也会锁光标到窗口中心避免跑出窗口。

---

## 1) Nier2BScene：新增 `.thirdPerson` 模式与切换键位（保留 orbit/fly）

### Before（只有 orbit/fly；按 F 在两者之间切换）

```swift
// Path: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Function: update(input:viewportRectPxTopLeft:)
// Purpose (before):
// - CameraMode 只有 orbit/fly
// - macOS: F(3) 在 orbit<->fly 切换
private enum CameraMode: Equatable {
    case orbit
    case fly
}

// Toggle camera mode: press 'F' to switch orbit <-> fly.
// keyCode: F=3 on typical macOS hardware key codes.
let toggleModeKeyCode = 3
if input.pressedKeys.contains(toggleModeKeyCode), !prevKeys.contains(toggleModeKeyCode) {
    switch cameraMode {
    case .orbit:
        cameraMode = .fly
        flyCamera.position = camera.eye
        flyCamera.orientation = camera.orientation
    case .fly:
        cameraMode = .orbit
        camera.setOrientation(flyCamera.orientation)
        camera.target = flyCamera.position + flyCamera.forward * camera.distance
    }
    print("[CameraMode] \(cameraMode)")
}

switch cameraMode {
case .orbit: updateOrbit(input: input, viewportRectPxTopLeft: viewportRectPxTopLeft)
case .fly:   updateFly(input: input, dt: dt)
}
```

### After（新增 thirdPerson；F 仍保留 orbit↔fly，新增 T 切 thirdPerson）

```swift
// Path: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Function: update(input:viewportRectPxTopLeft:)
// Purpose (after):
// - 新增 cameraMode=.thirdPerson
// - macOS: F(3) 仍用于 orbit<->fly，并支持 thirdPerson->fly
// - macOS: 新增 T(17) thirdPerson<->(orbit/fly) 切换，进入 thirdPerson 时同步 rig/motor 状态
private enum CameraMode: Equatable {
    case orbit
    case fly
    case thirdPerson
}

// Toggle Fly camera: press 'F'. (F=3)
// Toggle Third-person: press 'T'. (T=17)
// ...
switch cameraMode {
case .orbit:       updateOrbit(input: input, viewportRectPxTopLeft: viewportRectPxTopLeft)
case .fly:         updateFly(input: input, dt: dt)
case .thirdPerson: updateThirdPerson(input: input, dt: dt)
}
```

---

## 2) ThirdPerson：WASD 走位（W=相机看向方向投影到 world XY）+ 固定步长模拟

### After（新增 `updateThirdPerson`；把 “相机看向方向” 投影到 XY 得到前进方向）

```swift
// Path: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Function: updateThirdPerson(input:dt:)
// Purpose (after):
// - 鼠标 dx/dy 驱动 thirdRig yaw/pitch
// - WASD 生成 moveInput(x=right, y=forward)
// - 关键：forwardXY = proj( (pivot - eye), onto worldXY )，作为 W 的前进方向
// - 固定步长 thirdSimFixedDt=1/120，避免帧率变化导致“手感漂移”
private func updateThirdPerson(input: InputSystem.InputSnapshot, dt: Float) {
    let worldUp = SIMD3<Float>(0, 0, 1)

    // Mouse look
    let dx = Float(input.pointerDeltaPx.x)
    let dy = Float(input.pointerDeltaPx.y) // y down-positive
    if dx != 0 || dy != 0 {
        thirdRig.applyMouseLook(dxPx: dx, dyPx: dy)
    }

    // WASD -> moveInput (macOS: A=0,S=1,D=2,W=13)
    var moveInput = SIMD2<Float>(0, 0)
    // ...

    // Fixed-step sim
    thirdSimAccumulator += dt
    while thirdSimAccumulator >= thirdSimFixedDt {
        let pivot = thirdRig.pivot(for: motor.position, worldUp: worldUp)

        // 相机看向方向 = (pivot - eye)
        // 投影到 world XY（Z-up）得到 forwardXY
        var camForward = pivot - thirdRig.eye
        var forwardXY = camForward - worldUp * simd_dot(camForward, worldUp)

        // 退化（相机几乎在 pivot 正上/下）时，复用 cachedMoveForwardXY 保持方向连续
        if simd_length_squared(forwardXY) > 1e-10 {
            forwardXY = simd_normalize(forwardXY)
            cachedMoveForwardXY = forwardXY
        } else {
            forwardXY = cachedMoveForwardXY
        }

        // RH Z-up: right = forward × up
        let rightXY = simd_normalize(simd_cross(forwardXY, worldUp))

        // 角色 motor：速度/加速度/摩擦 -> position
        motor.step(moveInput: moveInput,
                   basisRight: rightXY,
                   basisForward: forwardXY,
                   dt: thirdSimFixedDt)

        // 相机 rig：弹簧跟随 motor.position
        let pivotAfterMove = thirdRig.pivot(for: motor.position, worldUp: worldUp)
        thirdRig.step(pivot: pivotAfterMove, dt: thirdSimFixedDt, worldUp: worldUp)

        thirdSimAccumulator -= thirdSimFixedDt
    }

    objectPosition = motor.position
}
```

---

## 3) 新增 CharacterMotor：速度/加速度/摩擦（方案3“像游戏”的实体移动）

### Before（不存在）

### After（新增 `CharacterMotor.step(...)`）

```swift
// Path: GameEngine_Ver_1/Runtime/CharacterMotor.swift
// Type: CharacterMotor
// Function: step(moveInput:basisRight:basisForward:dt:)
// Purpose (after):
// - 有输入：以 accel 上限追踪 desiredVel（maxSpeed）\n
// - 无输入：以 friction 将速度衰减到 0\n
// - 积分 position += velocity * dt
struct CharacterMotor {
    var position: SIMD3<Float> = .zero
    var velocity: SIMD3<Float> = .zero

    var maxSpeedUnitsPerSec: Float = 2.5
    var accelUnitsPerSec2: Float = 12.0
    var frictionUnitsPerSec2: Float = 10.0

    mutating func step(
        moveInput: SIMD2<Float>,
        basisRight: SIMD3<Float>,
        basisForward: SIMD3<Float>,
        dt: Float
    ) {
        var desiredDir = basisRight * moveInput.x + basisForward * moveInput.y
        desiredDir.z = 0 // 平面运动（world XY）

        if simd_length_squared(desiredDir) > 1e-10 {
            desiredDir = simd_normalize(desiredDir)
            let desiredVel = desiredDir * maxSpeedUnitsPerSec
            // ... dv capped by accel*dt ...
        } else {
            // ... friction decel ...
        }

        position += velocity * dt
    }
}
```

---

## 4) 新增 ThirdPersonCameraRig：yaw/pitch orbit + 弹簧跟随 + lookAtRH

### Before（不存在）

### After（新增 rig：`applyMouseLook` / `step` / `syncFromCurrentView`）

```swift
// Path: GameEngine_Ver_1/Runtime/ThirdPersonCameraRig.swift
// Type: ThirdPersonCameraRig
// Purpose (after):
// - yaw 绕 worldUp(+Z)\n
// - pitch 绕 yaw 后的 right(+X)\n
// - desiredEye = pivot + R(yaw,pitch) * (0,-distance,0)\n
// - eye 用 critically-damped spring 跟随 desiredEye，避免相机生硬跳变
// - syncFromCurrentView: 进入 thirdPerson 时从当前 eye/pivot 反解 yaw/pitch/distance，减少切换跳变
struct ThirdPersonCameraRig {
    var yawRad: Float = 0
    var pitchRad: Float = 0.3
    var distance: Float = 3.0
    var pivotHeight: Float = 1.2

    var eye: SIMD3<Float> = SIMD3<Float>(0, -3, 2)
    var eyeVelocity: SIMD3<Float> = .zero

    mutating func applyMouseLook(dxPx: Float, dyPx: Float) {
        yawRad += (-dxPx) * lookSpeedRadPerPx
        pitchRad += (-dyPx) * lookSpeedRadPerPx
        pitchRad = min(pitchMaxRad, max(pitchMinRad, pitchRad))
    }

    mutating func step(pivot: SIMD3<Float>, dt: Float, worldUp: SIMD3<Float>) {
        let desired = desiredEye(pivot: pivot, worldUp: worldUp)
        // eye'' + 2*omega*eye' + omega^2*(eye - desired) = 0
        // ...
    }

    mutating func syncFromCurrentView(eye newEye: SIMD3<Float>, pivot: SIMD3<Float>, worldUp: SIMD3<Float>) {
        // 根据 (eye,pivot) 反解 yaw/pitch/distance，让模式切换更“无跳变”
        // ...
    }
}
```

---

## 5) 模式切换“无跳变”：makeNoRollOrientation + syncFromCurrentView

### After（新增 `makeNoRollOrientation`，用于从 thirdPerson 反推 orbit/fly 的 orientation）

```swift
// Path: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Function: makeNoRollOrientation(eye:center:worldUp:)
// Purpose (after):
// - 用 (eye->center) 作为 forward，worldUp 投影作为 up，构造无 roll 的正交基 (right, forward, up)\n
// - 生成 local->world orientation（列=(r,f,up) 对应 (+X,+Y,+Z)）\n
// - thirdPerson->orbit / thirdPerson->fly 时用它同步相机朝向，减少视觉跳变
private func makeNoRollOrientation(
    eye: SIMD3<Float>,
    center: SIMD3<Float>,
    worldUp: SIMD3<Float>
) -> simd_quatf? {
    // ...
    let m = simd_float3x3(columns: (r, f, up))
    return simd_normalize(simd_quatf(m))
}
```

---

## 6) Pointer capture：thirdPerson 也锁中心（复用现有 EngineRuntime 驱动）

### Before（仅 Fly 模式需要锁定光标）

```swift
// Path: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Property: wantsPointerLockedToCenter
// Purpose (before): 只有 fly 模式请求 pointer capture。
var wantsPointerLockedToCenter: Bool {
    cameraMode == .fly
}
```

### After（Fly 或 ThirdPerson 都锁中心）

```swift
// Path: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Property: wantsPointerLockedToCenter
// Purpose (after): thirdPerson 同样请求 pointer capture，避免鼠标转视角时跑出窗口。
var wantsPointerLockedToCenter: Bool {
    cameraMode == .fly || cameraMode == .thirdPerson
}
```

---

## Files changed

- **Added**: `GameEngine_Ver_1/Runtime/CharacterMotor.swift`
- **Added**: `GameEngine_Ver_1/Runtime/ThirdPersonCameraRig.swift`
- **Updated**: `GameEngine_Ver_1/Runtime/Nier2BScene.swift`

---

## Test plan（手工验证）

1. macOS：启动 `Nier2BScene`。\n
2. 按 **T** 进入 thirdPerson。\n
3. 移动鼠标：相机围绕实体旋转（yaw/pitch）。\n
4. 按住 **W**：实体沿“相机看向方向投影到 world XY”的方向前进；A/D 左右；S 后退。\n
5. 按 **T** 返回 orbit：orbit 相机仍可用（左键拖拽旋转、滚轮/双指缩放、pan 等）。\n
6. 按 **F** 切到 fly：fly 模式仍可用，且指针锁定逻辑正常。\n

