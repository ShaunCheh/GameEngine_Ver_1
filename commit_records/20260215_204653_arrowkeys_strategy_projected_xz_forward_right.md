20260215_204653_arrowkeys_strategy_projected_xz_forward_right

## Summary

- **箭头移动逻辑策略化**：把方向键映射封装为可切换策略 `ArrowMoveMapping`，并提供 debug 热切换（DEBUG 下按 `M`）。
- **默认映射改为“投影到 world XZ”**：
  - `←/→`：相机 `right` 在 world XZ 平面上的投影
  - `↑/↓`：相机 `forward` 在 world XZ 平面上的投影（↑前进、↓后退）
  - 约束：移动不改变 world Y（高度）。
- **退化处理**：当相机朝向接近竖直导致 forward 投影接近 0 时，使用 `cachedMoveForwardXZ` 保持移动方向稳定。
- **修复编译问题**：移除 `do {}` 内非法的无标签 `break`，改为普通分支判断。

## 1) Nier2BScene：方向键策略化 + XZ 投影前进/后退

### Before（方向键使用 camera.right/camera.up，↑/↓ 沿 camera.up）

```swift
// Path: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Function: update(input:viewportRectPxTopLeft:)
// Purpose (before):
// - 方向键移动 STL 对象时，使用 camera.right/camera.up（屏幕平面式移动）。
// - ↑/↓ 实际是沿 camera.up，而不是“前进/后退”。
var mx: Float = 0
var my: Float = 0
if input.pressedKeys.contains(123) { mx -= 1 } // left
if input.pressedKeys.contains(124) { mx += 1 } // right
if input.pressedKeys.contains(125) { my -= 1 } // down
if input.pressedKeys.contains(126) { my += 1 } // up
if mx != 0 || my != 0 {
    objectPosition += camera.right * (mx * step) + camera.up * (my * step)
}
```

### After（新增策略 ArrowMoveMapping，默认 projectedXZForwardRight）

```swift
// Path: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Types: ArrowMoveMapping
// Purpose (after):
// - 将方向键映射做成可切换策略：
//   - cameraRightUp（旧逻辑）
//   - projectedXZForwardRight（新默认：forward/right 投影到 world XZ）
// - cachedMoveForwardXZ：当 forward 投影退化时提供稳定方向
private enum ArrowMoveMapping: Equatable {
    case cameraRightUp
    case projectedXZForwardRight
}
private var arrowMoveMapping: ArrowMoveMapping = .projectedXZForwardRight
private var cachedMoveForwardXZ = SIMD3<Float>(0, 0, -1)
#if os(macOS)
private var prevPressedKeys: Set<InputSystem.KeyCode> = []
#endif
```

```swift
// Path: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Function: update(input:viewportRectPxTopLeft:)
// Purpose (after):
// - ←/→：basisRight
// - ↑/↓：basisForward（↑前进，↓后退）
// - projectedXZForwardRight：将 camera.forward/right 投影到 world XZ（worldUp=(0,1,0)）
// - DEBUG：按 M (keyCode=46) 热切换策略，便于对比手感
var mx: Float = 0
var my: Float = 0
if input.pressedKeys.contains(123) { mx -= 1 } // left
if input.pressedKeys.contains(124) { mx += 1 } // right
if input.pressedKeys.contains(125) { my -= 1 } // down = backward
if input.pressedKeys.contains(126) { my += 1 } // up   = forward

if mx != 0 || my != 0 {
    let basisRight: SIMD3<Float>
    let basisForward: SIMD3<Float>
    switch arrowMoveMapping {
    case .cameraRightUp:
        basisRight = camera.right
        basisForward = camera.up

    case .projectedXZForwardRight:
        let worldUp = SIMD3<Float>(0, 1, 0)
        var f = camera.forward
        f -= worldUp * simd_dot(f, worldUp) // project to XZ
        let fLen2 = simd_length_squared(f)
        if fLen2 > 1e-10 { cachedMoveForwardXZ = f / sqrt(fLen2) }
        let forwardXZ = cachedMoveForwardXZ
        let rightXZ = simd_normalize(simd_cross(forwardXZ, worldUp))
        basisRight = rightXZ
        basisForward = forwardXZ
    }
    objectPosition += basisRight * (mx * step) + basisForward * (my * step)
}
```

## Notes

- **投影到 XZ 的意义**：约束移动发生在 world “地面”上（不改变 Y），同时仍随相机 yaw/roll 改变左右/前进方向。
- **步长**：仍复用 `step = arrowKeyMoveStepPerDistance * camera.distance`。
