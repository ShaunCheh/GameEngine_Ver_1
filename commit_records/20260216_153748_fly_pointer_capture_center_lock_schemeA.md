20260216_153748_fly_pointer_capture_center_lock_schemeA

## Summary

- **实施方案A（系统性）**：通过 `PresentationSystem` 的 **control port**（engine->platform 下行请求）实现 Fly 模式的 **指针捕获**：macOS 下锁定光标到窗口中心并隐藏，避免光标跑出窗口。\n
- **EngineRuntime 每帧驱动捕获状态**：根据 scene 的 `cameraMode`（Fly/Orbit）切换 `.lockedCenter/.free`，并在 `onFocusLost()` 强制释放。\n
- **修复编译错误**：`CGAssociateMouseAndMouseCursorPosition` 需要 `boolean_t(Int32)` 参数，不能直接传 `Bool`；改为传 `0/1`。\n

---

## 1) PresentationSystem：新增 PointerCaptureMode + requestPointerCapture（系统边界）

### Before（只有 orientation/windowSize 控制，没有指针捕获请求）

```swift
// Path: GameEngine_Ver_1/Presentation/PresentationCore.swift
// Types: PresentationControlPort / ControlCommand
// Purpose (before): engine->platform 下行控制仅支持窗口尺寸/方向锁。
protocol PresentationControlPort: AnyObject {
    func requestOrientationLock(_ lock: OrientationLock) -> RequestResult
    func requestWindowLogicalSize(_ size: CGSize) -> RequestResult
}

enum ControlCommand: Equatable {
    case setOrientationLock(OrientationLock)
    case setWindowLogicalSize(CGSize)
}
```

### After（新增指针捕获请求，并走 enqueue->flush）

```swift
// Path: GameEngine_Ver_1/Presentation/PresentationCore.swift
// Types: PointerCaptureMode / PresentationControlPort / ControlCommand
// Purpose (after):
// - PointerCaptureMode: free / lockedCenter
// - ControlPort 增加 requestPointerCapture\n
// - PresentationSystem 增加 enqueuePointerCapture，并在 flushControlCommands 执行
enum PointerCaptureMode: Equatable { case free, lockedCenter }

protocol PresentationControlPort: AnyObject {
    func requestOrientationLock(_ lock: OrientationLock) -> RequestResult
    func requestWindowLogicalSize(_ size: CGSize) -> RequestResult
    func requestPointerCapture(_ mode: PointerCaptureMode) -> RequestResult
}

enum ControlCommand: Equatable {
    case setOrientationLock(OrientationLock)
    case setWindowLogicalSize(CGSize)
    case setPointerCapture(PointerCaptureMode)
}
```

---

## 2) Nier2BScene：暴露“Fly 是否需要锁定光标”的意图

### After（新增 wantsPointerLockedToCenter）

```swift
// Path: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Purpose (after):
// - Scene 作为“意图来源”：Fly 模式需要 pointer capture。\n
// - EngineRuntime 读取该 flag 并下发到 PresentationSystem。
var wantsPointerLockedToCenter: Bool {
    cameraMode == .fly
}
```

---

## 3) EngineRuntime：每帧切换 pointer capture；失焦释放

### Before（不控制指针捕获，光标可能跑出窗口）

```swift
// Path: GameEngine_Ver_1/Runtime/EngineRuntime.swift
// Function: tickRenderFrame() / onFocusLost()
// Purpose (before): 只 drain/flush/poll input + scene update + render，无 cursor capture。
events.drain()
presentation.flushControlCommands()
input.commitFrame()
demoScene.update(...)
renderer.drawFrame(...)
```

### After（Fly 模式锁中心，Orbit 模式释放；失焦强制 free）

```swift
// Path: GameEngine_Ver_1/Runtime/EngineRuntime.swift
// Function: tickRenderFrame() / onFocusLost()
// Purpose (after):
// - 每帧根据 scene 意图 enqueuePointerCapture\n
// - 立即 flush 一次，让按键切换 Fly 当帧生效\n
// - 失焦时强制释放，避免 cursor 长期隐藏/解除关联
demoScene.update(...)

let captureMode: PresentationSystem.PointerCaptureMode =
    demoScene.wantsPointerLockedToCenter ? .lockedCenter : .free
presentation.enqueuePointerCapture(captureMode)
presentation.flushControlCommands()

func onFocusLost() {
    input.resetAll()
    presentation.enqueuePointerCapture(.free)
    presentation.flushControlCommands()
}
```

---

## 4) macOS：MacPresentationControlBackend 实现“锁中心 + 隐藏 + 解除关联”

### Before（ControlBackend 只支持 window size）

```swift
// Path: GameEngine_Ver_1/Platforms/macOS/MacPresentationBackends.swift
// Type: MacPresentationControlBackend
// Purpose (before): 仅实现 requestWindowLogicalSize/requestOrientationLock。
final class MacPresentationControlBackend: PresentationSystem.PresentationControlPort {
    private weak var window: NSWindow?
    func bind(window: NSWindow?) { self.window = window }
    func requestWindowLogicalSize(_ size: CGSize) -> PresentationSystem.RequestResult { /* ... */ }
}
```

### After（新增 bind(view:) + requestPointerCapture + warp/dissociate/hide）

```swift
// Path: GameEngine_Ver_1/Platforms/macOS/MacPresentationBackends.swift
// Type: MacPresentationControlBackend
// Functions: requestPointerCapture / acquirePointerCaptureLockedCenter / releasePointerCapture
// Purpose (after):
// - lockedCenter:\n
//   1) warp 到 view 中心\n
//   2) CGAssociateMouseAndMouseCursorPosition(0) 解除关联（仍能收到 delta）\n
//   3) NSCursor.hide()\n
// - free:\n
//   1) CGAssociateMouseAndMouseCursorPosition(1)\n
//   2) NSCursor.unhide()
func bind(window: NSWindow?, view: NSView?) {
    self.window = window
    self.view = view
}

func requestPointerCapture(_ mode: PresentationSystem.PointerCaptureMode) -> PresentationSystem.RequestResult {
    switch mode {
    case .free: return releasePointerCapture()
    case .lockedCenter: return acquirePointerCaptureLockedCenter()
    }
}
```

#### 编译错误修复（Bool -> boolean_t）

```swift
// Path: GameEngine_Ver_1/Platforms/macOS/MacPresentationBackends.swift
// Function: acquirePointerCaptureLockedCenter / releasePointerCapture
// Purpose:
// - CGAssociateMouseAndMouseCursorPosition expects boolean_t (Int32)\n
// - Use 0/1 instead of Bool
if CGAssociateMouseAndMouseCursorPosition(0) != .success { /* ... */ }
_ = CGAssociateMouseAndMouseCursorPosition(1)
```

---

## 5) macOS：绑定 view 给 ControlBackend（用于算中心）

```swift
// Path: GameEngine_Ver_1/Platforms/macOS/macOSViewController.swift
// Function: viewDidAppear()
// Purpose (after): 让 ControlBackend 拿到 view/window，计算窗口中心并 warp。
controlBackend.bind(window: window, view: view)
```

---

## 6) iOS：requestPointerCapture 返回 unsupported

```swift
// Path: GameEngine_Ver_1/Platforms/iOS/IOSPresentationBackends.swift
// Type: IOSPresentationControlBackend
// Purpose (after): iOS 不支持类似 macOS 的系统 cursor capture，返回 unsupported。
func requestPointerCapture(_ mode: PresentationSystem.PointerCaptureMode) -> PresentationSystem.RequestResult {
    .unsupported
}
```

