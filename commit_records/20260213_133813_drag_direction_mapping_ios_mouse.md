20260213_133813_drag_direction_mapping_ios_mouse

## 背景 / 目标

在 orbit 相机旋转中心与视图矩阵基底修正之后，出现了新的交互问题：

- **鼠标左右/上下拖拽的“看到的旋转方向”与直觉相反**  
  例如拖左却看起来像物体向右转（等价于相机向左绕）。
- **iOS 单指上下方向与 macOS 鼠标上下方向的体感不一致**（同一套公式在 iOS 上仍被感知为“颠倒”）。

目标是把拖拽方向映射为“直接操控物体”的直觉（direct manipulation），并对 **touch 与 mouse 做分源处理**：

- **水平拖拽**：拖左 = 看到物体向左转（等价相机绕 target 向右 orbit）
- **垂直拖拽**：按平台手感分别处理（mouse 与 touch 的 pitch 符号可不同）

## 修改文件

- `GameEngine_Ver_1/Runtime/CubeDemoScene.swift`

## 修改前（混合输入源 + 方向不符合预期）

```swift
// Path: GameEngine_Ver_1/Runtime/CubeDemoScene.swift
// Function: CubeDemoScene.update(input:)
// Purpose (before):
// - 将 iOS touch 与 macOS mouse 的 delta 混合成 rotateDeltaPx
// - 统一交给 applyScreenSpaceOrbitDrag(dx,dy) 处理

func update(input: InputSystem.InputSnapshot) {
    // ...

    // 2) Rotation (drag)
    var rotateDeltaPx = CGPoint.zero

    // iOS: single touch move rotates (ignore when multi-touch active)
    if !input.touches.isEmpty {
        rotateDeltaPx = consumeSingleTouchRotateDeltaPx(from: input.touches)
    }

    // macOS: left mouse drag rotates
    if input.pressedMouseButtons.contains(.left) {
        rotateDeltaPx.x += input.pointerDeltaPx.x
        rotateDeltaPx.y += input.pointerDeltaPx.y
    }

    if rotateDeltaPx.x != 0 || rotateDeltaPx.y != 0 {
        applyScreenSpaceOrbitDrag(dxPx: Float(rotateDeltaPx.x), dyPx: Float(rotateDeltaPx.y))
    }

    // ...
}
```

```swift
// Path: GameEngine_Ver_1/Runtime/CubeDemoScene.swift
// Function: CubeDemoScene.applyScreenSpaceOrbitDrag(dxPx:dyPx:)
// Purpose (before):
// - yaw 直接使用 +dx
// - pitch 使用 -dy（输入 y 为 down-positive）
// 在“直觉拖拽物体”语义下会产生“看到的旋转方向颠倒”的体感。

private func applyScreenSpaceOrbitDrag(dxPx: Float, dyPx: Float) {
    let yawRad = dxPx * rotationSpeedRadPerPx

    // Input Y is "down-positive" (UIKit / our macOS unification).
    // Dragging up should pitch up => negate dy.
    let pitchDeltaRad = -dyPx * rotationSpeedRadPerPx

    camera.rotate(yawRadians: yawRad, pitchRadians: pitchDeltaRad)
}
```

## 修改后（按输入源分离 + 方向映射可控）

核心变化：

- **touch 与 mouse 的旋转 delta 不再混合**
- `applyScreenSpaceOrbitDrag` 增加 `pitchSign` 参数，允许按输入源单独调节 pitch 方向
- 将 yaw 的符号改为 `-dx`：满足“拖左看起来物体向左转”（相机向右绕）

```swift
// Path: GameEngine_Ver_1/Runtime/CubeDemoScene.swift
// Function: CubeDemoScene.update(input:)
// Purpose (after):
// - 分别计算 touchRotateDeltaPx 与 mouseRotateDeltaPx
// - 对 touch 使用 pitchSign = -1（修正 iOS 单指上下体感）
// - 对 mouse 使用 pitchSign = +1（保持 macOS 鼠标体感）

func update(input: InputSystem.InputSnapshot) {
    // ...

    // 2) Rotation (drag)
    var touchRotateDeltaPx = CGPoint.zero
    var mouseRotateDeltaPx = CGPoint.zero

    if !input.touches.isEmpty {
        touchRotateDeltaPx = consumeSingleTouchRotateDeltaPx(from: input.touches)
    }

    if input.pressedMouseButtons.contains(.left) {
        mouseRotateDeltaPx = input.pointerDeltaPx
    }

    // Apply rotations per source so we can keep platform/input-specific feel.
    if touchRotateDeltaPx != .zero {
        // iOS touch feels inverted relative to mouse: flip pitch.
        applyScreenSpaceOrbitDrag(dxPx: Float(touchRotateDeltaPx.x),
                                  dyPx: Float(touchRotateDeltaPx.y),
                                  pitchSign: -1)
    }
    if mouseRotateDeltaPx != .zero {
        applyScreenSpaceOrbitDrag(dxPx: Float(mouseRotateDeltaPx.x),
                                  dyPx: Float(mouseRotateDeltaPx.y),
                                  pitchSign: 1)
    }

    // ...
}
```

```swift
// Path: GameEngine_Ver_1/Runtime/CubeDemoScene.swift
// Function: CubeDemoScene.applyScreenSpaceOrbitDrag(dxPx:dyPx:pitchSign:)
// Purpose (after):
// - yaw 使用 -dx：将“拖拽方向”映射为“看到的物体旋转方向”
// - pitch 使用 pitchSign * dy：允许按输入源（touch/mouse）微调上下方向

private func applyScreenSpaceOrbitDrag(dxPx: Float, dyPx: Float, pitchSign: Float) {
    // Convention: map screen drag direction to perceived rotation direction.
    // (Input Y is down-positive.)
    //
    // - Drag left  -> orbit right => object appears to rotate left  => yaw is -dx
    // - Drag right -> orbit left  => object appears to rotate right => yaw is -dx
    let yawRad = -dxPx * rotationSpeedRadPerPx

    // Pitch sign can be flipped per input source for UX consistency.
    let pitchDeltaRad = pitchSign * dyPx * rotationSpeedRadPerPx

    camera.rotate(yawRadians: yawRad, pitchRadians: pitchDeltaRad)
}
```

## 结果

- macOS：鼠标左右/上下拖拽与“看到的物体旋转方向”一致（不再颠倒）。
- iOS：单指上下方向通过 `pitchSign = -1` 单独修正，与预期手感一致。

