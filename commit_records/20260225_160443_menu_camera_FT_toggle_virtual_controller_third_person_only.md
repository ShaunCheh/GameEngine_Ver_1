20260225_160443_menu_camera_FT_toggle_virtual_controller_third_person_only

## 时间戳（来自系统 `date` 命令）

```bash
# File: commit_records/20260225_160443_menu_camera_FT_toggle_virtual_controller_third_person_only.md
# Command: date +%Y%m%d_%H%M%S
20260225_160443
# Command: date
2026年 2月25日 星期三 16时04分43秒 CST
```

## 需求

- 在菜单里增加 **F / T** 对应的模式切换（Fly / Third Person）。
- iOS 的系统虚拟手柄（`GCVirtualController`）**仅在 Third Person 模式下显示**（并且菜单显示时不应遮挡/拦截菜单触摸）。

## 根因与设计取舍

### 1) iOS 没有硬件键盘，F/T 模式切换必须有 UI 入口

之前 `Nier2BScene.update(...)` 里 F/T 的模式切换主要是键盘热键；iOS 侧要通过 DebugMenu 暴露同语义的切换入口。

### 2) 虚拟手柄的显示/隐藏需要“Scene 状态 → 平台层”桥接

虚拟手柄属于平台 UI，但它的显示条件（是否 Third Person、是否菜单在顶层）属于引擎运行态。

因此增加 `GameScene.wantsVirtualController` 作为 **Scene → Runtime → iOSViewController** 的单向信号：
- Scene 决定“是否需要虚拟手柄”
- Runtime 在每帧末尾基于 SceneStack TOP 决定最终是否显示
- iOSViewController 执行 `connect()/disconnect()`（主线程）以展示/隐藏系统虚拟手柄

---

## 修改前 / 修改后（关键代码）

### A) `Nier2BScene`：在 DebugMenu 添加相机模式切换（Fly / Third Person）

#### 修改前

```swift
// File: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Type: Nier2BScene
// Function: debugMenuSections()
// 功能（修改前）：DebugMenu 仅包含“渲染 / Render”分区，没有相机/模式切换入口。
func debugMenuSections() -> [DebugMenuSection] {
    [
        DebugMenuSection(
            id: "nier2b.render",
            title: "渲染 / Render",
            order: 100,
            nodes: { [weak self] in
                self?.debugMenuRenderNodes() ?? []
            }
        ),
    ]
}
```

#### 修改后

```swift
// File: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Type: Nier2BScene
// Function: debugMenuSections() / debugMenuCameraNodes()
// 功能（修改后）：新增“相机 / Camera”分区，通过 toggle 暴露 Fly(F) / Third Person(T) 模式切换。
func debugMenuSections() -> [DebugMenuSection] {
    [
        DebugMenuSection(
            id: "nier2b.camera",
            title: "相机 / Camera",
            order: 90,
            nodes: { [weak self] in
                self?.debugMenuCameraNodes() ?? []
            }
        ),
        DebugMenuSection(
            id: "nier2b.render",
            title: "渲染 / Render",
            order: 100,
            nodes: { [weak self] in
                self?.debugMenuRenderNodes() ?? []
            }
        ),
    ]
}

private func debugMenuCameraNodes() -> [DebugMenuNode] {
    [
        .toggleBool(
            id: "nier2b.camera.fly",
            title: "飞行相机 / Fly (F)",
            get: { [weak self] in
                guard let self else { return false }
                return self.cameraMode == .fly
            },
            set: { [weak self] newValue in
                self?.setFlyEnabled(newValue)
            }
        ),
        .toggleBool(
            id: "nier2b.camera.thirdPerson",
            title: "第三人称 / Third Person (T)",
            get: { [weak self] in
                guard let self else { return false }
                return self.cameraMode == .thirdPerson
            },
            set: { [weak self] newValue in
                guard let self else { return }
                self.setThirdPersonEnabled(newValue, pressedKeysForSync: self.prevPressedKeys)
            }
        ),
    ]
}
```

---

### B) `Nier2BScene`：抽出可复用的模式切换函数，菜单与键盘共用（避免双实现漂移）

#### 修改前

```swift
// File: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Type: Nier2BScene
// Function: update(input:viewportRectPxTopLeft:)
// 功能（修改前）：F/T 的切换逻辑在 update(...) 内直接写大段 switch；菜单侧无法复用。
let toggleThirdPersonKeyCode = 17
if input.pressedKeys.contains(toggleThirdPersonKeyCode), !prevKeys.contains(toggleThirdPersonKeyCode) {
    switch cameraMode {
    case .thirdPerson:
        // ThirdPerson -> Orbit ...
        // ...
    case .orbit:
        // Orbit -> ThirdPerson ...
        // ... 同步 controller / rig / 物理体 ...
    case .fly:
        // Fly -> ThirdPerson ...
        // ... 同步 controller / rig / 物理体 ...
    }
}
```

#### 修改后

```swift
// File: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Type: Nier2BScene
// Function: update(input:viewportRectPxTopLeft:) / setFlyEnabled(_:) / setThirdPersonEnabled(_:pressedKeysForSync:)
// 功能（修改后）：F/T 热键与菜单 toggle 共用同一套切换函数，确保行为一致；并允许注入 pressedKeys 做边沿同步。
// macOS: Toggle Fly camera (F)
let toggleFlyKeyCode = 3
if input.pressedKeys.contains(toggleFlyKeyCode), !prevKeys.contains(toggleFlyKeyCode) {
    setFlyEnabled(cameraMode != .fly)
}

// Toggle Third-person (T)
let toggleThirdPersonKeyCode = 17
if input.pressedKeys.contains(toggleThirdPersonKeyCode), !prevKeys.contains(toggleThirdPersonKeyCode) {
    setThirdPersonEnabled(cameraMode != .thirdPerson, pressedKeysForSync: input.pressedKeys)
}

private func setFlyEnabled(_ enabled: Bool) {
    // ... Orbit <-> Fly, ThirdPerson -> Fly ...
}

private func setThirdPersonEnabled(_ enabled: Bool, pressedKeysForSync: Set<InputSystem.KeyCode>) {
    // ... Orbit/Fly <-> ThirdPerson ...
    // ... ThirdPersonControllerSystem.syncPrevPressedKeys(... pressedKeysForSync) ...
    // ... syncCharacterBodyFromObjectPosition() ...
}
```

---

### C) `GameScene`：新增 `wantsVirtualController`（Scene → Runtime 信号）

#### 修改前

```swift
// File: GameEngine_Ver_1/Runtime/Scenes/GameScene.swift
// Type: GameScene
// Function: (protocol)
// 功能（修改前）：没有虚拟手柄显示偏好字段，Runtime 无法根据 Scene 状态控制 iOS 平台虚拟手柄显示/隐藏。
protocol GameScene: AnyObject, DebugMenuSectionProviding {
    var wantsPointerLockedToCenter: Bool { get }
    // ...
}
```

#### 修改后

```swift
// File: GameEngine_Ver_1/Runtime/Scenes/GameScene.swift
// Type: GameScene
// Function: (protocol) / (extension default)
// 功能（修改后）：新增 wantsVirtualController，默认 false；由具体 Scene（例如 Nier2BScene）覆写。
protocol GameScene: AnyObject, DebugMenuSectionProviding {
    var wantsPointerLockedToCenter: Bool { get }

    /// Whether this scene wants an on-screen virtual controller (iOS).
    /// EngineRuntime may use this to show/hide platform virtual controls.
    var wantsVirtualController: Bool { get }
    // ...
}

extension GameScene {
    var wantsVirtualController: Bool { false }
}
```

---

### D) `Nier2BScene`：仅在 Third Person 时请求显示虚拟手柄

#### 修改前

```swift
// File: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Type: Nier2BScene
// Function: (property)
// 功能（修改前）：没有 wantsVirtualController，Runtime 无从判断何时显示系统虚拟手柄。
// (no such property)
```

#### 修改后

```swift
// File: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Type: Nier2BScene
// Function: wantsVirtualController
// 功能（修改后）：仅 Third Person 模式下显示系统虚拟手柄（用于移动/跳跃）。
var wantsVirtualController: Bool {
    cameraMode == .thirdPerson
}
```

---

### E) `EngineRuntime`：每帧末尾计算 TOP Scene 的 wantsVirtualController 并回调到平台层

#### 修改前

```swift
// File: GameEngine_Ver_1/Runtime/EngineRuntime.swift
// Type: EngineRuntime
// Function: tickRenderFrame()
// 功能（修改前）：没有 iOS 虚拟手柄显示/隐藏回调；iOS 端只能“总是 connect”或“总是 disconnect”。
// (no iOS virtual controller hook)
```

#### 修改后

```swift
// File: GameEngine_Ver_1/Runtime/EngineRuntime.swift
// Type: EngineRuntime
// Function: tickRenderFrame()
// 功能（修改后）：以 SceneStack TOP Scene 为准决定虚拟手柄是否显示：MenuScene 在顶层时强制隐藏，避免拦截菜单触摸。
#if os(iOS)
var onVirtualControllerVisibilityChanged: ((Bool) -> Void)? {
    didSet { virtualControllerVisibilityDirty = true }
}
private var lastWantsVirtualController: Bool = false
private var virtualControllerVisibilityDirty: Bool = true
#endif

// ...

#if os(iOS)
// Only consider the TOP scene's preference:
// - If MenuScene is on top, we hide virtual controls to avoid intercepting menu touches.
// - When the menu closes, the underlying scene becomes top and can re-enable controls.
let wantsVC = sceneStack.top.wantsVirtualController
if virtualControllerVisibilityDirty || wantsVC != lastWantsVirtualController {
    virtualControllerVisibilityDirty = false
    lastWantsVirtualController = wantsVC
    onVirtualControllerVisibilityChanged?(wantsVC)
}
#endif
```

---

### F) `iOSViewController`：接入 Runtime 回调，主线程 connect/disconnect

#### 修改前

```swift
// File: GameEngine_Ver_1/Platforms/iOS/iOSViewController.swift
// Type: iOSViewController
// Function: viewDidAppear(_:)
// 功能（修改前）：viewDidAppear 中直接 connect 虚拟手柄（导致无法按模式/菜单状态动态显示/隐藏）。
if #available(iOS 15.0, *) {
    if virtualController == nil {
        virtualController = IOSVirtualControllerManager(/* ... */)
    }
    virtualController?.connect()
}
```

#### 修改后

```swift
// File: GameEngine_Ver_1/Platforms/iOS/iOSViewController.swift
// Type: iOSViewController
// Function: viewDidAppear(_:)
// 功能（修改后）：由 EngineRuntime 推送 visible 信号，iOS 端主线程 connect/disconnect（避免 UI 线程问题）。
if #available(iOS 15.0, *) {
    if virtualController == nil {
        virtualController = IOSVirtualControllerManager(/* ... */)
    }
    runtime.onVirtualControllerVisibilityChanged = { [weak self] visible in
        guard let self else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            if visible {
                self.virtualController?.connect()
            } else {
                self.virtualController?.disconnect()
            }
        }
    }
}
```

---

### G) `IOSVirtualControllerManager`：移除 Y（不再在虚拟手柄里做模式切换），仅保留 DPad + A(Jump)

#### 修改前

```swift
// File: GameEngine_Ver_1/Platforms/iOS/IOSVirtualControllerManager.swift
// Type: IOSVirtualControllerManager
// Function: connect()
// 功能（修改前）：elements 包含 GCInputButtonY，并把 Y 映射为 T(keyCode=17) 用于切换 Third Person。
cfg.elements = Set([
    GCInputDirectionPad,
    GCInputButtonA,
    GCInputButtonY,
])
```

#### 修改后

```swift
// File: GameEngine_Ver_1/Platforms/iOS/IOSVirtualControllerManager.swift
// Type: IOSVirtualControllerManager
// Function: connect()
// 功能（修改后）：虚拟手柄只负责移动/跳跃；模式切换统一通过菜单（Fly/Third Person）。
cfg.elements = Set([
    GCInputDirectionPad,
    GCInputButtonA,
])
```

---

## 验证要点（iOS）

1. 打开菜单 → 在“相机 / Camera”里切换 **Third Person (T)**。
2. 关闭菜单后，屏幕出现系统虚拟手柄（DPad + A）。
3. 再次打开菜单时，虚拟手柄应隐藏（避免拦截菜单触摸）。
4. 从菜单切回 Orbit/Fly 后，关闭菜单虚拟手柄不再显示。

