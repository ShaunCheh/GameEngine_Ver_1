20260215_193042_arrowkeys_move_stl_object_schemeA

## Summary

- **方向键移动 STL 模型对象（不是相机）**：在 `Nier2BScene` 中，用方向键平移 `objectPosition`，从而移动 `nier_2b.stl` 对象。
- **坐标系**：使用与 orbit yaw/pitch 相同的 **相机局部轴**（`camera.right / camera.up`），而不是世界轴、也不是模型局部轴。
- **输入模式（Scheme A）**：依赖当前输入系统的 **dirty-driven snapshot**（`serial` 变化才消费）与 macOS **key repeat**，每次 snapshot tick 移动一次。
- **步长**：`step = 0.02 * camera.distance`（示例：distance=3 → step=0.06 world units / tick）。

## 1) Nier2BScene：方向键平移 objectPosition（Scheme A）

### Before（无方向键移动；只能通过鼠标/触控操控相机与对象）

```swift
// Path: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Function: update(input:viewportRectPxTopLeft:)
// Purpose (before):
// - Scene 处理相机 zoom/orbit/pan/roll
// - macOS: 右键拖拽可旋转/平移对象（3.5 节）
// - 但没有方向键驱动的对象平移逻辑
// (此处省略：原代码在 roll 之后直接进入 3.5) Object manipulation)
```

### After（新增 3.4 节：方向键驱动 STL 对象沿 camera.right/up 平移）

```swift
// Path: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Function: update(input:viewportRectPxTopLeft:)
// Purpose (after):
// - 3.4) Arrow keys：在相机局部轴中移动 STL 对象（objectPosition）
// - Scheme A：每次 InputSnapshot 更新（serial 变化，通常来自 key repeat）移动一次
// - 使用 camera.right/camera.up（与 yaw/pitch 相同的轴），不是世界轴/模型轴
// - keyCode: left=123, right=124, down=125, up=126（macOS NSEvent.keyCode）
#if os(macOS)
// 3.4) Arrow keys: move the STL object in camera-local axes (Scheme A).
do {
    let step = arrowKeyMoveStepPerDistance * camera.distance
    var mx: Float = 0
    var my: Float = 0
    if input.pressedKeys.contains(123) { mx -= 1 } // left arrow
    if input.pressedKeys.contains(124) { mx += 1 } // right arrow
    if input.pressedKeys.contains(125) { my -= 1 } // down arrow
    if input.pressedKeys.contains(126) { my += 1 } // up arrow
    if mx != 0 || my != 0 {
        objectPosition += camera.right * (mx * step) + camera.up * (my * step)
    }
}
#endif
```

```swift
// Path: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Location: properties
// Purpose (after):
// - 将每次 tick 的移动量按 camera.distance 缩放，保证远近手感更一致
// - 注意：Scheme A 下“每秒速度”仍受系统 key repeat 频率影响
private let arrowKeyMoveStepPerDistance: Float = 0.02
```

