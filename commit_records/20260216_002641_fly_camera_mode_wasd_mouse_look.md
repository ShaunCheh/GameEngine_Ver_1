20260216_002641_fly_camera_mode_wasd_mouse_look

## Summary

- **新增相机模式：Fly/FPS**：在 `Nier2BScene` 新增 `CameraMode`（orbit/fly），并支持 macOS 下按 `F` 切换。
- **Fly 模式控制**：
  - **WASD**：相机前进/左移/后退/右移（以 **world** 向量移动，其中前进/左右使用相机 forward/right 在 world XZ 的投影）
  - **E/Q**：上升/下降（沿 worldUp=(0,1,0)）
  - **鼠标移动**：调整相机角度（yaw/pitch）实现向左/右/上/下看
- **修复编译错误**：移除把 `#if os(macOS)` 嵌入函数调用参数列表的写法，避免 `Expected ')' in expression list`。
- **渲染输出**：`updateViewMatrix()` 根据当前 `cameraMode` 选择 `orbitCamera.viewMatrix` 或 `flyCamera.viewMatrix`。

## 1) Nier2BScene：新增 CameraMode + 帧 dt + mode routing

### Before（只有 orbit camera；update 末尾固定写入 orbit viewMatrix）

```swift
// Path: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Function: update(...) / updateViewMatrix()
// Purpose (before):
// - 只存在 orbit camera 的交互；Scene 总是输出 camera.viewMatrix。
func update(input: InputSystem.InputSnapshot, viewportRectPxTopLeft: CGRect) {
    // ... orbit zoom/orbit/pan/roll ...
    updateViewMatrix()
}

private func updateViewMatrix() {
    frameState.viewMatrix = camera.viewMatrix
    frameState.modelMatrix = objectModelMatrix
}
```

### After（新增 fly camera；F 切换；dt 驱动 fly 移动；按 mode 选择 viewMatrix）

```swift
// Path: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Function: update(input:viewportRectPxTopLeft:)
// Purpose (after):
// - 增加 CameraMode（orbit/fly），macOS 按 F(keyCode=3) 切换。
// - 计算 dt（秒）用于 fly 移动（units/sec）。
// - updateOrbit / updateFly 分流执行。
private enum CameraMode: Equatable { case orbit, fly }
private var cameraMode: CameraMode = .orbit
private var flyCamera = FlyCamera()
private var lastUpdateTimeSec: CFTimeInterval = CACurrentMediaTime()

func update(input: InputSystem.InputSnapshot, viewportRectPxTopLeft: CGRect) {
    let now = CACurrentMediaTime()
    var dt = Float(now - lastUpdateTimeSec)
    lastUpdateTimeSec = now
    dt = min(max(dt, 0), 0.1)

#if os(macOS)
    // Toggle: F
    let toggleModeKeyCode = 3
    if input.pressedKeys.contains(toggleModeKeyCode), !prevPressedKeys.contains(toggleModeKeyCode) {
        // orbit -> fly: sync eye + orientation
        // fly   -> orbit: sync orientation + target
    }
#endif

    switch cameraMode {
    case .orbit: updateOrbit(input: input, viewportRectPxTopLeft: viewportRectPxTopLeft)
    case .fly:   updateFly(input: input, dt: dt)
    }

#if os(macOS)
    prevPressedKeys = input.pressedKeys
#endif

    updateViewMatrix()
}
```

```swift
// Path: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Function: updateViewMatrix()
// Purpose (after): 根据相机模式输出不同的 viewMatrix。
private func updateViewMatrix() {
    switch cameraMode {
    case .orbit:
        frameState.viewMatrix = camera.viewMatrix
    case .fly:
        frameState.viewMatrix = flyCamera.viewMatrix
    }
    frameState.modelMatrix = objectModelMatrix
}
```

## 2) Fly 模式：WASD/EQ（world）+ 鼠标 look

```swift
// Path: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Function: updateFly(input:dt:)
// Purpose:
// - pointerDeltaPx 控制 yaw/pitch
// - WASD：在 world XZ 平面内移动（forward/right 来自 flyCamera basis 的投影）
// - E/Q：沿 worldUp 上升/下降
private func updateFly(input: InputSystem.InputSnapshot, dt: Float) {
    // Mouse look (y is down-positive).
    let yaw = -Float(input.pointerDeltaPx.x) * flyLookSpeedRadPerPx
    let pitch = -Float(input.pointerDeltaPx.y) * flyLookSpeedRadPerPx
    flyCamera.look(yawDeltaRadians: yaw, pitchDeltaRadians: pitch, worldUp: SIMD3<Float>(0, 1, 0))

#if os(macOS)
    let worldUp = SIMD3<Float>(0, 1, 0)
    // Project forward to XZ; E/Q handle vertical.
    // W=13, A=0, S=1, D=2, Q=12, E=14 (typical macOS keyCodes)
    // ... accumulate move dir, normalize, then:
    flyCamera.position += moveDir * (flyMoveSpeedUnitsPerSec * dt)
#endif
}
```

## 3) 新增 FlyCamera 类型

```swift
// Path: GameEngine_Ver_1/Runtime/FlyCamera.swift
// Purpose:
// - 维护 position + orientation（local->world），提供 right/up/forward 与 viewMatrix。
// - look(): yaw 绕 worldUp，pitch 绕相机 right。
struct FlyCamera {
    var position: SIMD3<Float>
    var orientation: simd_quatf
    var forward: SIMD3<Float> { orientation.act(SIMD3<Float>(0, 0, -1)) }
    var viewMatrix: simd_float4x4 {
        simd_float4x4.lookAtRH(eye: position, center: position + forward, up: up)
    }
    mutating func look(yawDeltaRadians: Float, pitchDeltaRadians: Float, worldUp: SIMD3<Float>) { /* ... */ }
}
```

## 4) OrbitCamera：补充 setOrientation 用于模式同步

```swift
// Path: GameEngine_Ver_1/Runtime/OrbitCamera.swift
// Function: setOrientation(_:)
// Purpose: fly->orbit 切换时同步 orientation（local->world）。
func setOrientation(_ q: simd_quatf) {
    orientation = simd_normalize(q)
}
```

