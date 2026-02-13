20260213_160137_add_roll_gesture_and_fix_macos_rotate_direction

## 本次记录的“两个修改”

1. **新增 Z 轴旋转（roll）**  
   - Z 轴定义：**指向 camera center 的法向（view direction / camera.forward）**  
   - 手势来源：iOS 双指旋转（`UIRotationGestureRecognizer`），macOS 触控板双指旋转（`NSEvent.rotate(with:)`）  
   - 数据链路：平台手势 → `InputSystem.rotationDeltaRad` → `OrbitCamera.rotate(... rollRadians:)`

2. **修正 macOS 旋转方向与视觉相反的问题**  
   - 现象：macOS 上两指旋转的方向与屏幕上看到的 roll 方向相反；iOS 正常  
   - 修复：在 macOS 入口处对 `event.rotation` 取反号（仅 macOS）

## 修改文件列表

- `GameEngine_Ver_1/Input/InputSystem.swift`
- `GameEngine_Ver_1/Platforms/iOS/iOSContentView.swift`
- `GameEngine_Ver_1/Platforms/macOS/macOSViewController.swift`
- `GameEngine_Ver_1/Runtime/OrbitCamera.swift`
- `GameEngine_Ver_1/Runtime/CubeDemoScene.swift`

---

## 修改 1：新增 Z 轴旋转（roll）

### 1.1 输入系统：新增 rotationDeltaRad（弧度增量）

#### 修改前

```swift
// Path: GameEngine_Ver_1/Input/InputSystem.swift
// Type: InputSystem.InputSnapshot
// Purpose (before): 无“旋转手势增量”，仅有 pointer/scroll/touch 等。

struct InputSnapshot: Equatable {
    var serial: UInt64 = 0
    var pointerDeltaPx: CGPoint = .zero
    var scrollDelta: CGPoint = .zero
    var pressedMouseButtons: Set<MouseButton> = []
    var pressedKeys: Set<KeyCode> = []
    var touches: [TouchPoint] = []
}
```

#### 修改后

```swift
// Path: GameEngine_Ver_1/Input/InputSystem.swift
// Type: InputSystem.InputSnapshot
// Purpose (after): 增加 rotationDeltaRad（radians），在 drainSnapshot 后清零。

struct InputSnapshot: Equatable {
    var serial: UInt64 = 0
    var pointerDeltaPx: CGPoint = .zero
    var scrollDelta: CGPoint = .zero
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
// Purpose (after): 提供统一入口 onRotateDeltaRadiansLogical，并写入 accumulator store。

protocol InputIngressPort: AnyObject {
    func onPointerDeltaLogical(_ d: CGPoint)
    func onScrollLogical(_ d: CGPoint)
    func onRotateDeltaRadiansLogical(_ deltaRadians: CGFloat)
    // ...
}

final class InputIngress: InputIngressPort {
    func onRotateDeltaRadiansLogical(_ deltaRadians: CGFloat) {
        store.recordRotationDeltaRad(Double(deltaRadians))
        events.publish(InputSystem.InputDirty())
    }
}
```

### 1.2 iOS：双指旋转手势注入 rotationDeltaRad

#### 修改前

```swift
// Path: GameEngine_Ver_1/Platforms/iOS/iOSContentView.swift
// Type: iOSMTKContentView
// Purpose (before): 仅 forward touches；没有 UIRotationGestureRecognizer。

final class iOSMTKContentView: MTKView {
    weak var ingress: InputIngressPort?

    override init(frame: CGRect, device: MTLDevice?) {
        super.init(frame: frame, device: device)
        isMultipleTouchEnabled = true
    }
}
```

#### 修改后

```swift
// Path: GameEngine_Ver_1/Platforms/iOS/iOSContentView.swift
// Type: iOSMTKContentView
// Function: onRotateGesture(_:)
// Purpose (after):
// - UIRotationGestureRecognizer 输出的是累计 rotation（rad）
// - 这里转成“增量 delta”，喂给 ingress.onRotateDeltaRadiansLogical(delta)

final class iOSMTKContentView: MTKView {
    weak var ingress: InputIngressPort?
    private var lastRotationRad: CGFloat = 0

    override init(frame: CGRect, device: MTLDevice?) {
        super.init(frame: frame, device: device)
        isMultipleTouchEnabled = true

        // Two-finger rotation -> camera roll (Z axis around view direction).
        let rotate = UIRotationGestureRecognizer(target: self, action: #selector(onRotateGesture(_:)))
        rotate.cancelsTouchesInView = false
        addGestureRecognizer(rotate)
    }

    @objc private func onRotateGesture(_ g: UIRotationGestureRecognizer) {
        guard let ingress else { return }
        switch g.state {
        case .began:
            lastRotationRad = g.rotation
        case .changed:
            let delta = g.rotation - lastRotationRad
            lastRotationRad = g.rotation
            if delta != 0 {
                ingress.onRotateDeltaRadiansLogical(delta)
            }
        case .ended, .cancelled, .failed:
            lastRotationRad = 0
        default:
            break
        }
    }
}
```

### 1.3 macOS：触控板旋转事件注入 rotationDeltaRad（新增 rotate(with:)）

#### 修改前

```swift
// Path: GameEngine_Ver_1/Platforms/macOS/macOSViewController.swift
// Type: macOSMTKContentView
// Purpose (before): 仅 scrollWheel；没有 rotate(with:)。

override func scrollWheel(with event: NSEvent) {
    ingress?.onScrollLogical(.init(x: event.scrollingDeltaX, y: event.scrollingDeltaY))
}
```

#### 修改后（先新增 rotate(with:)）

```swift
// Path: GameEngine_Ver_1/Platforms/macOS/macOSViewController.swift
// Type: macOSMTKContentView
// Function: rotate(with:)
// Purpose (after): 触控板双指旋转 -> rotation delta（rad） -> ingress。
// Note: event.rotation 单位为“度”，此处转为“弧度”。

override func rotate(with event: NSEvent) {
    let rad = CGFloat(event.rotation) * (.pi / 180.0)
    ingress?.onRotateDeltaRadiansLogical(rad)
}
```

### 1.4 相机：支持 rollRadians（绕 camera.forward）

#### 修改前

```swift
// Path: GameEngine_Ver_1/Runtime/OrbitCamera.swift
// Type: OrbitCamera
// Function: rotate(yawRadians:pitchRadians:)
// Purpose (before): 仅支持 yaw/pitch（绕 camera.up / camera.right）。

func rotate(yawRadians: Float, pitchRadians: Float) {
    if yawRadians != 0 { /* ... */ }
    if pitchRadians != 0 { /* ... */ }
}
```

#### 修改后

```swift
// Path: GameEngine_Ver_1/Runtime/OrbitCamera.swift
// Type: OrbitCamera
// Function: rotate(yawRadians:pitchRadians:rollRadians:)
// Purpose (after): 增加 rollRadians，绕 camera.forward（view direction）旋转。

func rotate(yawRadians: Float, pitchRadians: Float, rollRadians: Float = 0) {
    if yawRadians != 0 {
        let axis = simd_normalize(up)
        orientation = simd_normalize(simd_quatf(angle: yawRadians, axis: axis) * orientation)
    }
    if pitchRadians != 0 {
        let axis = simd_normalize(right)
        orientation = simd_normalize(simd_quatf(angle: pitchRadians, axis: axis) * orientation)
    }
    if rollRadians != 0 {
        let axis = simd_normalize(forward)
        orientation = simd_normalize(simd_quatf(angle: rollRadians, axis: axis) * orientation)
    }
}
```

### 1.5 场景：消费 rotationDeltaRad 并调用 camera.roll

#### 修改前

```swift
// Path: GameEngine_Ver_1/Runtime/CubeDemoScene.swift
// Function: CubeDemoScene.update(input:)
// Purpose (before): 仅消费 yaw/pitch 拖拽；没有 roll。

if touchRotateDeltaPx != .zero {
    applyScreenSpaceOrbitDrag(dxPx: Float(touchRotateDeltaPx.x),
                              dyPx: Float(touchRotateDeltaPx.y),
                              pitchSign: -1)
}
if mouseRotateDeltaPx != .zero {
    applyScreenSpaceOrbitDrag(dxPx: Float(mouseRotateDeltaPx.x),
                              dyPx: Float(mouseRotateDeltaPx.y),
                              pitchSign: 1)
}
```

#### 修改后

```swift
// Path: GameEngine_Ver_1/Runtime/CubeDemoScene.swift
// Function: CubeDemoScene.update(input:)
// Purpose (after):
// - 增加 “Roll (Z axis)” 消费 rotationDeltaRad
// - direct manipulation: 因为 roll 的是“相机”，而看到的是“世界/物体”，因此取反号

// 3) Roll (Z axis): two-finger rotate gesture / trackpad rotate.
if input.rotationDeltaRad != 0 {
    // Direct manipulation: rotate gesture should match perceived object rotation.
    // Since we roll the CAMERA, the perceived world/object rotates opposite -> negate.
    let rollRad = -Float(input.rotationDeltaRad) * rollSpeedRadPerRad
    camera.rotate(yawRadians: 0, pitchRadians: 0, rollRadians: rollRad)
}
```

---

## 修改 2：修正 macOS 旋转方向与视觉相反

### 修改前（方向与 iOS/视觉相反）

```swift
// Path: GameEngine_Ver_1/Platforms/macOS/macOSViewController.swift
// Type: macOSMTKContentView
// Function: rotate(with:)
// Behavior (before): 直接使用 event.rotation 的方向。

override func rotate(with event: NSEvent) {
    let rad = CGFloat(event.rotation) * (.pi / 180.0)
    ingress?.onRotateDeltaRadiansLogical(rad)
}
```

### 修改后（macOS 入口反号以匹配 iOS/视觉）

```swift
// Path: GameEngine_Ver_1/Platforms/macOS/macOSViewController.swift
// Type: macOSMTKContentView
// Function: rotate(with:)
// Behavior (after): 仅 macOS 侧反号，使手势方向与屏幕看到的 roll 方向一致（与 iOS 对齐）。

override func rotate(with event: NSEvent) {
    // NSEvent rotation direction is opposite of our desired "direct manipulation" feel.
    // Flip it here (macOS-only) so it matches iOS perception.
    let rad = -CGFloat(event.rotation) * (.pi / 180.0)
    ingress?.onRotateDeltaRadiansLogical(rad)
}
```

