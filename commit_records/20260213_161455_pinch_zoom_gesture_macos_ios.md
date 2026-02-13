20260213_161455_pinch_zoom_gesture_macos_ios

## 目的

将“缩放（zoom）”从 **双指上下/左右滚动（scrollWheel）** 切换为真正的 **双指捏合缩放**：

- **macOS**：触控板 pinch → `magnify(with:)`
- **iOS**：双指捏合 → `UIPinchGestureRecognizer`

并在引擎侧改为消费统一的 **`magnificationDelta`** 来改变相机 `distance`，不再使用 `scrollDelta` 触发缩放。

## 修改文件

- `GameEngine_Ver_1/Input/InputSystem.swift`
- `GameEngine_Ver_1/Platforms/macOS/macOSViewController.swift`
- `GameEngine_Ver_1/Platforms/iOS/iOSContentView.swift`
- `GameEngine_Ver_1/Runtime/CubeDemoScene.swift`

---

## `GameEngine_Ver_1/Input/InputSystem.swift`

### 修改前：仅 scroll/rotate（无 pinch magnify）

```swift
// Path: GameEngine_Ver_1/Input/InputSystem.swift
// Type: InputSystem.InputSnapshot
// Purpose (before): 无“捏合缩放”输入通道，缩放只能走 scrollDelta（scrollWheel）。

struct InputSnapshot: Equatable {
    var serial: UInt64 = 0
    var pointerDeltaPx: CGPoint = .zero
    var scrollDelta: CGPoint = .zero
    var rotationDeltaRad: Double = 0
    var pressedMouseButtons: Set<MouseButton> = []
    var pressedKeys: Set<KeyCode> = []
    var touches: [TouchPoint] = []
}
```

### 修改后：新增 magnificationDelta + ingress API

```swift
// Path: GameEngine_Ver_1/Input/InputSystem.swift
// Type: InputSystem.InputSnapshot
// Purpose (after):
// - magnificationDelta：dimensionless 增量（积累到 drainSnapshot）
// - 约定：delta > 0 表示“zoom in”（内容变大/相机更近）

struct InputSnapshot: Equatable {
    var serial: UInt64 = 0
    var pointerDeltaPx: CGPoint = .zero
    var scrollDelta: CGPoint = .zero
    /// Pinch / magnify gesture delta (dimensionless), accumulated since last snapshot drain.
    /// Convention: positive means "zoom in" (content larger, camera closer).
    var magnificationDelta: Double = 0
    /// Rotation gesture delta (radians), accumulated since last snapshot drain.
    var rotationDeltaRad: Double = 0
    var pressedMouseButtons: Set<MouseButton> = []
    var pressedKeys: Set<KeyCode> = []
    var touches: [TouchPoint] = []
}
```

```swift
// Path: GameEngine_Ver_1/Input/InputSystem.swift
// Type: InputIngressPort / InputIngress
// Purpose (after): 平台层通过 onMagnifyDeltaLogical 写入 magnificationDelta。

protocol InputIngressPort: AnyObject {
    func onPointerDeltaLogical(_ d: CGPoint)
    func onScrollLogical(_ d: CGPoint)
    func onMagnifyDeltaLogical(_ delta: CGFloat)
    func onRotateDeltaRadiansLogical(_ deltaRadians: CGFloat)
    // ...
}

final class InputIngress: InputIngressPort {
    func onMagnifyDeltaLogical(_ delta: CGFloat) {
        store.recordMagnificationDelta(Double(delta))
        events.publish(InputSystem.InputDirty())
    }
}
```

---

## `GameEngine_Ver_1/Platforms/macOS/macOSViewController.swift`

### 修改前：缩放只能走 scrollWheel（双指滚动）

```swift
// Path: GameEngine_Ver_1/Platforms/macOS/macOSViewController.swift
// Type: macOSMTKContentView
// Function: scrollWheel(with:)
// Purpose (before): 双指上下/左右移动产生 scrollWheel，进入 scrollDelta（以前用于 zoom）。

override func scrollWheel(with event: NSEvent) {
    ingress?.onScrollLogical(.init(x: event.scrollingDeltaX, y: event.scrollingDeltaY))
}
```

### 修改后：新增 magnify(with:) 作为捏合缩放入口

```swift
// Path: GameEngine_Ver_1/Platforms/macOS/macOSViewController.swift
// Type: macOSMTKContentView
// Function: magnify(with:)
// Purpose (after):
// - 触控板 pinch 缩放事件入口
// - event.magnification 本身就是“delta”（dimensionless），直接喂给 onMagnifyDeltaLogical

override func magnify(with event: NSEvent) {
    ingress?.onMagnifyDeltaLogical(CGFloat(event.magnification))
}
```

> 注：`scrollWheel(with:)` 仍然会产生 `scrollDelta`，但 **缩放逻辑已不再消费 scrollDelta**（见 `CubeDemoScene`），因此双指上下/左右滚动不会再触发 zoom。

---

## `GameEngine_Ver_1/Platforms/iOS/iOSContentView.swift`

### 修改前：无 pinch 手势

```swift
// Path: GameEngine_Ver_1/Platforms/iOS/iOSContentView.swift
// Type: iOSMTKContentView
// Purpose (before): 仅处理 touch forward + 旋转手势（roll），无 pinch（zoom）。

final class iOSMTKContentView: MTKView {
    weak var ingress: InputIngressPort?

    override init(frame: CGRect, device: MTLDevice?) {
        super.init(frame: frame, device: device)
        isMultipleTouchEnabled = true

        let rotate = UIRotationGestureRecognizer(target: self, action: #selector(onRotateGesture(_:)))
        rotate.cancelsTouchesInView = false
        addGestureRecognizer(rotate)
    }
}
```

### 修改后：新增 UIPinchGestureRecognizer（双指捏合缩放）

```swift
// Path: GameEngine_Ver_1/Platforms/iOS/iOSContentView.swift
// Type: iOSMTKContentView
// Function: onPinchGesture(_:)
// Purpose (after):
// - UIPinchGestureRecognizer 的 scale 是“累计值”
// - 这里转成增量 delta = scale - 1，并在每次 changed 后把 scale 重置为 1，实现“增量输入”

override init(frame: CGRect, device: MTLDevice?) {
    super.init(frame: frame, device: device)
    isMultipleTouchEnabled = true

    // Two-finger pinch -> camera zoom (distance).
    let pinch = UIPinchGestureRecognizer(target: self, action: #selector(onPinchGesture(_:)))
    pinch.cancelsTouchesInView = false
    addGestureRecognizer(pinch)

    // Two-finger rotation -> camera roll (Z axis around view direction).
    let rotate = UIRotationGestureRecognizer(target: self, action: #selector(onRotateGesture(_:)))
    rotate.cancelsTouchesInView = false
    addGestureRecognizer(rotate)
}

@objc private func onPinchGesture(_ g: UIPinchGestureRecognizer) {
    guard let ingress else { return }

    switch g.state {
    case .began:
        g.scale = 1
    case .changed:
        // Convention: delta > 0 means "zoom in" (content larger).
        let delta = g.scale - 1
        if delta != 0 {
            ingress.onMagnifyDeltaLogical(delta)
        }
        g.scale = 1
    case .ended, .cancelled, .failed:
        g.scale = 1
    default:
        break
    }
}
```

---

## `GameEngine_Ver_1/Runtime/CubeDemoScene.swift`

### 修改前：zoom 由 scrollDelta.y 驱动（双指滚动）

```swift
// Path: GameEngine_Ver_1/Runtime/CubeDemoScene.swift
// Function: CubeDemoScene.update(input:)
// Purpose (before): 将 scrollDelta.y 作为 zoom 输入源（macOS 双指滚动会触发）。

private let zoomSpeedUnitsPerScrollPx: Float = 0.01

// 1) Zoom (scroll wheel / trackpad scroll)
if input.scrollDelta.y != 0 {
    camera.distance -= Float(input.scrollDelta.y) * zoomSpeedUnitsPerScrollPx
    camera.distance = max(minDistance, min(maxDistance, camera.distance))
}
```

### 修改后：zoom 由 magnificationDelta 驱动（双指捏合）

```swift
// Path: GameEngine_Ver_1/Runtime/CubeDemoScene.swift
// Function: CubeDemoScene.update(input:)
// Purpose (after):
// - 仅消费 magnificationDelta 进行 zoom
// - 不再使用 scrollDelta 触发缩放，因此双指上下/左右滚动不会再 zoom

private let zoomSpeedUnitsPerMagnifyDelta: Float = 6.0

// 1) Zoom (pinch / magnify)
if input.magnificationDelta != 0 {
    camera.distance -= Float(input.magnificationDelta) * zoomSpeedUnitsPerMagnifyDelta
    camera.distance = max(minDistance, min(maxDistance, camera.distance))
}
```

