20260225_152408_ios_gcvirtualcontroller_virtual_controller_input_bridge

## 时间戳（来自系统 `date` 命令）

```bash
# File: commit_records/20260225_152408_ios_gcvirtualcontroller_virtual_controller_input_bridge.md
# Command: date +%Y%m%d_%H%M%S
20260225_152408
# Command: date
2026年 2月25日 星期三 15时24分08秒 CST
```

## 需求

- 在 iOS 上添加一层“虚拟按钮/方向键”（方案4）：使用系统 `GCVirtualController`。
- 需要能驱动现有 `Nier2BScene` 的第三人称玩法：**进入第三人称** + **移动** + **跳跃**。

## 根因（为什么只加虚拟按钮不够）

### 1) 第三人称输入消费被 `#if os(macOS)` 屏蔽，iOS 注入 `pressedKeys` 不会生效

`ThirdPersonControllerSystem.computeIntent(...)` 里 WASD/Space 的读取原先只在 macOS 编译与消费。

### 2) `Nier2BScene` 的第三人称切换（T=17）也被 `#if os(macOS)` 包裹，iOS 无法进入第三人称模式

即使能注入按键，也会因为切换逻辑不执行而永远停留在 orbit/fly。

---

## 修改内容概览

- **新增** `IOSVirtualControllerManager`（iOS 15+）：配置 `GCInputDirectionPad + GCInputButtonA + GCInputButtonY`，将 dpad/buttons 映射成引擎内部 `pressedKeys`（通过 `InputAccumulatorStore.setKey` 注入）。
- **接入** `iOSViewController` 生命周期：`viewDidAppear` connect；`viewWillDisappear/deinit` disconnect；`willResignActive` 清键避免卡键。
- **根因修复**：解除第三人称关键输入消费的 macOS-only 条件编译（`ThirdPersonControllerSystem` + `Nier2BScene`）。

## 按键映射（默认）

- **DPad**：up/down/left/right → W/S/A/D（13/1/0/2）
- **ButtonA** → Space（49，Jump）
- **ButtonY** → T（17，切换 Third-person）

---

## 修改前 / 修改后（关键代码）

### A) 新增：iOS 虚拟手柄桥接器 `IOSVirtualControllerManager.swift`

#### 新增后（创建/连接 + elements 配置）

```swift
// File: GameEngine_Ver_1/Platforms/iOS/IOSVirtualControllerManager.swift
// Type: IOSVirtualControllerManager
// Function: connect()
// 功能（新增）：创建并连接系统虚拟手柄，配置 elements（DPad + A + Y），连接成功后绑定回调。
@available(iOS 15.0, *)
final class IOSVirtualControllerManager {
    // KeyCodes.default:
    // - A/S/D/W: 0/1/2/13
    // - Space: 49
    // - T: 17

    func connect() {
        // Avoid duplicating connections across view appear cycles.
        guard virtualController == nil else { return }

        let cfg = GCVirtualController.Configuration()
        cfg.elements = Set([
            GCInputDirectionPad,
            GCInputButtonA,
            GCInputButtonY,
        ])

        let vc = GCVirtualController(configuration: cfg)
        virtualController = vc

        vc.connect { [weak self] error in
            guard let self else { return }
            if let error {
                print("[IOSVirtualController] connect failed: \(error)")
                self.virtualController = nil
                return
            }
            self.bindHandlers()
        }
    }
}
```

#### 新增后（输入桥接：按钮事件 → `setKey(...)` 注入）

```swift
// File: GameEngine_Ver_1/Platforms/iOS/IOSVirtualControllerManager.swift
// Type: IOSVirtualControllerManager
// Function: bindHandlers() / bind(dpad:) / bind(button:key:)
// 功能（新增）：把 dpad/buttons 的 pressedChangedHandler 映射为引擎 pressedKeys（setKey）。
private func bindHandlers() {
    guard let controller = virtualController?.controller else { return }

    // Prefer extended gamepad if available.
    if let eg = controller.extendedGamepad {
        bind(dpad: eg.dpad)
        bind(button: eg.buttonA, key: keyCodes.jump)
        bind(button: eg.buttonY, key: keyCodes.toggleThirdPerson)
        return
    }
}

private func bind(dpad: GCControllerDirectionPad) {
    bind(button: dpad.left, key: keyCodes.moveLeft)
    bind(button: dpad.right, key: keyCodes.moveRight)
    bind(button: dpad.up, key: keyCodes.moveForward)
    bind(button: dpad.down, key: keyCodes.moveBackward)
}

private func bind(button: GCControllerButtonInput, key: InputSystem.KeyCode) {
    button.pressedChangedHandler = { [weak self] _btn, _value, pressed in
        guard let self else { return }
        self.setKey(key, pressed)
        self.publishInputDirty?()
    }
}
```

#### 新增后（生命周期健壮性：清键避免卡键）

```swift
// File: GameEngine_Ver_1/Platforms/iOS/IOSVirtualControllerManager.swift
// Type: IOSVirtualControllerManager
// Function: clearAllMappedKeys()
// 功能（新增）：生命周期切换/断连时清键，避免“卡键一直按下”。
func clearAllMappedKeys() {
    setKey(keyCodes.moveLeft, false)
    setKey(keyCodes.moveRight, false)
    setKey(keyCodes.moveForward, false)
    setKey(keyCodes.moveBackward, false)
    setKey(keyCodes.jump, false)
    setKey(keyCodes.toggleThirdPerson, false)
    publishInputDirty?()
}
```

---

### B) iOS 入口接入：`iOSViewController` 生命周期 connect / disconnect

#### 修改前

```swift
// File: GameEngine_Ver_1/Platforms/iOS/iOSViewController.swift
// Type: iOSViewController
// Function: viewDidAppear(_:)
// 功能（修改前）：仅 bind presentation + 请求横屏 + refreshSample；没有虚拟手柄接入。
override func viewDidAppear(_ animated: Bool) {
    super.viewDidAppear(animated)

    feedBackend.bind(view: view, scene: view.window?.windowScene)
    controlBackend.bind(scene: view.window?.windowScene, rootViewController: self)

#if os(iOS)
    let lock: PresentationSystem.OrientationLock =
        IOSOrientationPolicy.forceLandscapeOnLaunch ? .landscapeOnly : .unlock
    runtime.presentation.enqueueOrientationLock(lock)
    runtime.presentation.flushControlCommands()
#endif
    runtime.refreshPresentationSample()
}
```

#### 修改后

```swift
// File: GameEngine_Ver_1/Platforms/iOS/iOSViewController.swift
// Type: iOSViewController
// Function: viewDidAppear(_:) / viewWillDisappear(_:) / onAppWillResignActive()
// 功能（修改后）：创建并 connect 系统虚拟手柄；退后台清键；离开页面 disconnect，避免卡键/重复连接。
#if os(iOS)
@available(iOS 15.0, *)
private var virtualController: IOSVirtualControllerManager?

@objc private func onAppWillResignActive() {
    if #available(iOS 15.0, *) {
        virtualController?.clearAllMappedKeys()
    }
}

override func viewWillDisappear(_ animated: Bool) {
    super.viewWillDisappear(animated)
    if #available(iOS 15.0, *) {
        virtualController?.disconnect()
        virtualController = nil
    }
}

override func viewDidAppear(_ animated: Bool) {
    super.viewDidAppear(animated)

    feedBackend.bind(view: view, scene: view.window?.windowScene)
    controlBackend.bind(scene: view.window?.windowScene, rootViewController: self)

    let lock: PresentationSystem.OrientationLock =
        IOSOrientationPolicy.forceLandscapeOnLaunch ? .landscapeOnly : .unlock
    runtime.presentation.enqueueOrientationLock(lock)
    runtime.presentation.flushControlCommands()

    if #available(iOS 15.0, *) {
        if virtualController == nil {
            virtualController = IOSVirtualControllerManager(
                setKey: { [weak runtime] keyCode, isDown in
                    runtime?.inputStore.setKey(keyCode, isDown: isDown)
                },
                publishInputDirty: { [weak runtime] in
                    runtime?.events.publish(InputSystem.InputDirty())
                }
            )
        }
        virtualController?.connect()
    }

    runtime.refreshPresentationSample()
}
#endif
```

---

### C) 根因修复：`ThirdPersonControllerSystem` 解除 macOS-only 输入消费

#### 修改前

```swift
// File: GameEngine_Ver_1/Systems/ThirdPersonControllerSystem.swift
// Type: ThirdPersonControllerSystem
// Function: computeIntent(world:input:entity:)
// 功能（修改前）：WASD/Space 只在 macOS 下编译与消费；iOS pressedKeys 注入无效。
#if os(macOS)
let kA = 0, kS = 1, kD = 2, kW = 13
if input.pressedKeys.contains(kD) { move.x += 1 }
if input.pressedKeys.contains(kA) { move.x -= 1 }
if input.pressedKeys.contains(kW) { move.y += 1 }
if input.pressedKeys.contains(kS) { move.y -= 1 }

let kSpace = 49
jumpEdge = input.pressedKeys.contains(kSpace) && !c.prevPressedKeys.contains(kSpace)
#endif
```

#### 修改后

```swift
// File: GameEngine_Ver_1/Systems/ThirdPersonControllerSystem.swift
// Type: ThirdPersonControllerSystem
// Function: computeIntent(world:input:entity:)
// 功能（修改后）：WASD/Space 作为“引擎内部 keyCode”跨平台消费；iOS 虚拟手柄注入 pressedKeys 后立即生效。
let kA = 0, kS = 1, kD = 2, kW = 13
if input.pressedKeys.contains(kD) { move.x += 1 }
if input.pressedKeys.contains(kA) { move.x -= 1 }
if input.pressedKeys.contains(kW) { move.y += 1 }
if input.pressedKeys.contains(kS) { move.y -= 1 }

let kSpace = 49
jumpEdge = input.pressedKeys.contains(kSpace) && !c.prevPressedKeys.contains(kSpace)
```

---

### D) 根因修复：`Nier2BScene` 第三人称切换跨平台 + `prevPressedKeys` 跨平台维护

#### D1) `prevPressedKeys` 字段：由 macOS-only → 跨平台

##### 修改前

```swift
// File: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Type: Nier2BScene
// Function: (property) prevPressedKeys
// 功能（修改前）：仅 macOS 编译；iOS 上不会维护边沿触发所需的 prev keys。
#if os(macOS)
private var prevPressedKeys: Set<InputSystem.KeyCode> = []
#endif
```

##### 修改后

```swift
// File: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Type: Nier2BScene
// Function: (property) prevPressedKeys
// 功能（修改后）：跨平台维护 prev keys，使 iOS 上 toggle（例如 T=17）可用且边沿语义一致。
private var prevPressedKeys: Set<InputSystem.KeyCode> = []
```

#### D2) `update(...)`：第三人称切换（T=17）由 macOS-only → 跨平台

##### 修改前

```swift
// File: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Type: Nier2BScene
// Function: update(input:viewportRectPxTopLeft:)
// 功能（修改前）：第三人称切换逻辑在 #if os(macOS) 内；iOS 无法切换到 thirdPerson。
#if os(macOS)
let prevKeys = prevPressedKeys
let worldUp = SIMD3<Float>(0, 0, 1)

let toggleThirdPersonKeyCode = 17
if input.pressedKeys.contains(toggleThirdPersonKeyCode), !prevKeys.contains(toggleThirdPersonKeyCode) {
    // ... switch cameraMode ...
}
#endif
```

##### 修改后

```swift
// File: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Type: Nier2BScene
// Function: update(input:viewportRectPxTopLeft:)
// 功能（修改后）：保留部分 macOS-only 调试/相机切换，但第三人称切换（T=17）跨平台生效。
let prevKeys = prevPressedKeys
let worldUp = SIMD3<Float>(0, 0, 1)

#if os(macOS)
// Toggle facing / fly camera (macOS only) ...
#endif

let toggleThirdPersonKeyCode = 17
if input.pressedKeys.contains(toggleThirdPersonKeyCode), !prevKeys.contains(toggleThirdPersonKeyCode) {
    // ... switch cameraMode ...
}
```

#### D3) `prevPressedKeys` 的逐帧更新：由 macOS-only → 跨平台

##### 修改前

```swift
// File: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Type: Nier2BScene
// Function: update(input:viewportRectPxTopLeft:)
// 功能（修改前）：只在 macOS 更新 prev keys。
#if os(macOS)
prevPressedKeys = input.pressedKeys
#endif
```

##### 修改后

```swift
// File: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Type: Nier2BScene
// Function: update(input:viewportRectPxTopLeft:)
// 功能（修改后）：跨平台更新 prev keys，保证 iOS 的边沿检测正确。
prevPressedKeys = input.pressedKeys
```

#### D4) 关闭菜单时同步 prev keys：由 macOS-only → 跨平台

##### 修改前

```swift
// File: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Type: Nier2BScene
// Function: onMenuVisibilityChanged(isVisible:rawPressedKeys:)
// 功能（修改前）：仅 macOS 防止“关菜单时按住键导致 toggle 边沿误触发”；iOS 无此保护。
#if os(macOS)
if !isVisible {
    prevPressedKeys = rawPressedKeys
}
#endif
```

##### 修改后

```swift
// File: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Type: Nier2BScene
// Function: onMenuVisibilityChanged(isVisible:rawPressedKeys:)
// 功能（修改后）：跨平台同步 prev keys，避免 iOS 上关菜单时出现 toggle 边沿误触发。
if !isVisible {
    prevPressedKeys = rawPressedKeys
}
```

---

## 验证要点（iOS 15+）

1. 启动后应显示系统虚拟手柄（DPad + A + Y）。
2. 点击 **Y**（映射为 T=17）切换进入 Third-person。
3. 使用 **DPad** 移动（WASD），按 **A** 跳跃（Space=49）。
4. 打开菜单时 SceneStack 会阻断下层输入；关闭菜单后不应出现“按住不放导致 toggle 误触发”的边沿问题。

