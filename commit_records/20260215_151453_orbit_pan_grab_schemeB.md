20260215_151453_orbit_pan_grab_schemeB

## Summary

- **新增功能**：在当前的 **screen-space orbit**（yaw 绕 camera.up / pitch 绕 camera.right）相机模式下，加入 **pan**。
- **方案B（Grab Pan）落地**：通过 **射线与平面求交**（平面：过 `camera.target`、法线为 `camera.forward`）计算 `target` 的平移量，让被“抓住”的点尽量保持在屏幕指针/双指中心下方。
- **交互映射**：
  - **macOS**：触摸板 **双指滚动** → pan（以当前光标位置为 anchor；无光标则用 viewport 中心兜底）
  - **iOS**：**双指拖拽**（两指 centroid）→ pan
- **系统性数据流**：Platform → `InputSystem`（新增 pointer 绝对位置 + 统一 scroll delta 为 px/y-down）→ `EngineRuntime`（透传 viewport rect）→ Scene（grab-pan）→ `OrbitCamera.target`。

## 1) 输入系统：增加 pointer 绝对位置（px）+ 统一 scroll delta 语义

### Before（InputSnapshot 无 pointerPosition；scrollDelta 未统一为 px/y-down）

```swift
// Path: GameEngine_Ver_1/Input/InputSystem.swift
// Type: InputSystem.InputSnapshot
// Purpose (before): 只有 pointerDeltaPx（相对位移），没有 pointerPosition（绝对位置）；grab-pan 无法定位屏幕 anchor 点。
struct InputSnapshot: Equatable {
    var serial: UInt64 = 0
    var pointerDeltaPx: CGPoint = .zero
    var scrollDelta: CGPoint = .zero
    // ...
}

protocol InputIngressPort: AnyObject {
    func onPointerDeltaLogical(_ d: CGPoint)
    func onScrollLogical(_ d: CGPoint)
    // ...
}
```

### After（新增 pointerPositionPx/hasPointerPositionPx；新增 onPointerPositionLogical；scrollDelta 统一为 px/y-down）

```swift
// Path: GameEngine_Ver_1/Input/InputSystem.swift
// Types: InputSystem.InputSnapshot / InputIngressPort / InputIngress
// Purpose (after):
// - pointerPositionPx：最新指针绝对位置（top-left origin, y down），用于 grab-pan/picking。
// - scrollDelta：在 InputIngress 里统一成 “像素单位 + y-down” 方便与其它 px 输入一致。
struct InputSnapshot: Equatable {
    var serial: UInt64 = 0
    var pointerDeltaPx: CGPoint = .zero
    var pointerPositionPx: CGPoint = .zero
    var hasPointerPositionPx: Bool = false
    var scrollDelta: CGPoint = .zero
    // ...
}

protocol InputIngressPort: AnyObject {
    func onPointerDeltaLogical(_ d: CGPoint)
    func onPointerPositionLogical(_ p: CGPoint)
    func onScrollLogical(_ d: CGPoint)
    // ...
}

final class InputIngress: InputIngressPort {
    func onPointerPositionLogical(_ p: CGPoint) {
        let s = scaleProvider()
        store.setPointerPositionPx(.init(x: p.x * s, y: p.y * s))
        events.publish(InputSystem.InputDirty())
    }

    func onScrollLogical(_ d: CGPoint) {
        // Unify scroll delta to pixels, y down-positive (matches pointerDeltaPx convention).
        let s = scaleProvider()
        store.recordScrollDelta(.init(x: d.x * s, y: -d.y * s))
        events.publish(InputSystem.InputDirty())
    }
}
```

## 2) macOS：注入 pointer 绝对位置（并在 scrollWheel 时更新 anchor）

### Before（只喂 pointerDelta；scrollWheel 只喂 scroll）

```swift
// Path: GameEngine_Ver_1/Platforms/macOS/macOSViewController.swift
// Type: macOSMTKContentView
// Function: ingestPointer / scrollWheel
// Purpose (before): 无法得到 cursor 在屏幕上的 anchor 点。
private func ingestPointer(_ event: NSEvent) {
    ingress?.onPointerDeltaLogical(.init(x: event.deltaX, y: -event.deltaY))
}

override func scrollWheel(with event: NSEvent) {
    ingress?.onScrollLogical(.init(x: event.scrollingDeltaX, y: event.scrollingDeltaY))
}
```

### After（将 locationInWindow 转成 view 坐标 + top-left/y-down，注入 onPointerPositionLogical）

```swift
// Path: GameEngine_Ver_1/Platforms/macOS/macOSViewController.swift
// Type: macOSMTKContentView
// Function: ingestPointer(_:) / scrollWheel(with:)
// Purpose (after):
// - 每次鼠标移动/拖拽时更新 pointerPosition（grab-pan anchor）。
// - scrollWheel 时也更新一次 pointerPosition，保证滚动 pan 以当前光标为中心。
private func ingestPointer(_ event: NSEvent) {
    ingress?.onPointerDeltaLogical(.init(x: event.deltaX, y: -event.deltaY))

    if let window, let contentView = window.contentView {
        let pInContent = contentView.convert(event.locationInWindow, from: nil)
        let pInSelf = convert(pInContent, from: contentView)
        let yDown = bounds.size.height - pInSelf.y
        ingress?.onPointerPositionLogical(.init(x: pInSelf.x, y: yDown))
    }
}

override func scrollWheel(with event: NSEvent) {
    if let window, let contentView = window.contentView {
        let pInContent = contentView.convert(event.locationInWindow, from: nil)
        let pInSelf = convert(pInContent, from: contentView)
        let yDown = bounds.size.height - pInSelf.y
        ingress?.onPointerPositionLogical(.init(x: pInSelf.x, y: yDown))
    }
    ingress?.onScrollLogical(.init(x: event.scrollingDeltaX, y: event.scrollingDeltaY))
}
```

## 3) Runtime：把 viewport rect 透传给 Scene（方案B必须）

### Before（Scene.update 只有 input，无法获得 viewport 信息）

```swift
// Path: GameEngine_Ver_1/Runtime/EngineRuntime.swift
// Function: tickRenderFrame()
// Purpose (before): Scene 无法知道 viewport rect（screen->ray 需要）。
demoScene.update(input: input.current)
```

### After（从 ViewportSystem 取 main viewport rect，传给 Scene）

```swift
// Path: GameEngine_Ver_1/Runtime/EngineRuntime.swift
// Function: tickRenderFrame()
// Purpose (after): 透传 viewportRectPxTopLeft 给 Scene，用于射线计算。
let mainViewportRectPx: CGRect = viewports.layout.viewports.first?.rectPxTopLeft ?? .zero
demoScene.update(input: input.current, viewportRectPxTopLeft: mainViewportRectPx)
```

## 4) Scene：实现 Grab Pan（射线-平面求交，平移 OrbitCamera.target）

### Before（只有 rotate/zoom/roll，无 pan）

```swift
// Path: GameEngine_Ver_1/Runtime/CubeDemoScene.swift
// Function: update(input:)
// Purpose (before): 未实现 pan。
func update(input: InputSystem.InputSnapshot) {
    // zoom / rotate / roll
}
```

### After（macOS：scroll pan；iOS：双指 centroid pan）

```swift
// Path: GameEngine_Ver_1/Runtime/CubeDemoScene.swift
// Function: update(input:viewportRectPxTopLeft:)
// Purpose (after):
// - macOS: input.scrollDelta（px/y-down）+ pointerPositionPx 作为 prev/curr screen point
// - iOS: 两指平均点（centroid）的 prev/curr 作为 screen point
func update(input: InputSystem.InputSnapshot, viewportRectPxTopLeft: CGRect) {
    // ...
    if viewportRectPxTopLeft.size.width > 0, viewportRectPxTopLeft.size.height > 0 {
        if input.scrollDelta != .zero {
            let anchorPx: CGPoint = input.hasPointerPositionPx
                ? input.pointerPositionPx
                : .init(x: viewportRectPxTopLeft.midX, y: viewportRectPxTopLeft.midY)
            let prev = anchorPx
            let curr = CGPoint(x: anchorPx.x + input.scrollDelta.x,
                               y: anchorPx.y + input.scrollDelta.y)
            applyGrabPan(prevPx: prev, currPx: curr, viewportRectPxTopLeft: viewportRectPxTopLeft)
        }

        if let (prevAvg, currAvg) = consumeTwoTouchPanPrevCurrAvgPx(from: input.touches) {
            applyGrabPan(prevPx: prevAvg, currPx: currAvg, viewportRectPxTopLeft: viewportRectPxTopLeft)
        }
    }
    // ...
}
```

### Grab Pan 核心：在 view space 做射线-平面求交，再转回 world 平移 target

```swift
// Path: GameEngine_Ver_1/Runtime/CubeDemoScene.swift
// Function: applyGrabPan(prevPx:currPx:viewportRectPxTopLeft:)
// Purpose:
// - 用 fovY/aspect 将屏幕点映射到 view-space 射线方向 d（相机位于 view-space 原点）\n+// - 取平面 z = targetVS.z（等价于过 target 且法线为 camera.forward 的平面）\n+// - 交点 P = d * t，其中 t = zPlane / d.z\n+// - deltaVS = Pprev - Pcurr\n+// - deltaWorld = right*deltaVS.x + up*deltaVS.y\n+// - camera.target += deltaWorld\n+private func applyGrabPan(prevPx: CGPoint, currPx: CGPoint, viewportRectPxTopLeft vp: CGRect) {\n+    let w = Float(vp.size.width)\n+    let h = Float(vp.size.height)\n+    let aspect = w / h\n+    let tanHalfFovY = tan(lens.fovYRadians * 0.5)\n+    let tanHalfFovX = tanHalfFovY * aspect\n+\n+    // screen(px top-left) -> view-space ray dir\n+    // ndcX in [-1,1], ndcY in [-1,1] with y up\n+    // d = normalize((ndcX*tanHalfFovX, ndcY*tanHalfFovY, -1))\n+\n+    // plane depth in view space\n+    let tv4 = camera.viewMatrix * SIMD4<Float>(camera.target.x, camera.target.y, camera.target.z, 1)\n+    let zPlane = tv4.z\n+\n+    // intersect & translate\n+    // deltaWorld = camera.right * deltaVS.x + camera.up * deltaVS.y\n+    // camera.target += deltaWorld\n+}\n+```\n+\n+> 同样的 pan 逻辑也同步加到了 `Nier2BScene.swift`，保证新场景相机交互与立方体场景一致。\n+\n+## Notes\n+\n+- **方向调校**：若实际体验 pan 方向与直觉相反，只需要在生成 `curr` 时翻转 `scrollDelta` 或在 `deltaWorld` 上取负即可（单点调整）。\n+- **Trackpad vs 鼠标滚轮**：如需只让触摸板双指滚动触发，可在 macOS 侧用 `event.hasPreciseScrollingDeltas` 过滤。\n+\n*** End Patch"}
