---
name: ios_force_landscape_presentation_control
overview: 将 iOS “启动后强制横屏”收敛为平台层能力：引擎只发 `PresentationSystem.OrientationLock` 请求；iOS 平台后端负责更新允许方向、触发旋转（iOS16+ geometry update，iOS15- attemptRotation）。并提供一个持久化 bool（UserDefaults）+ DebugMenu toggle（立即生效）。
todos:
  - id: add-ios-orientation-policy
    content: 新增 IOSOrientationPolicy（mask + UserDefaults 持久化 bool + lock->mask 映射）
    status: pending
  - id: appdelegate-supported-orientations
    content: AppDelegate 实现 supportedInterfaceOrientationsFor 并在启动时初始化 mask
    status: pending
  - id: control-backend-bind-rootvc
    content: IOSPresentationControlBackend.bind 扩展绑定 rootVC；requestOrientationLock 同步 mask + iOS16 geometry update + iOS15 attemptRotation fallback
    status: pending
  - id: ios-viewcontroller-startup-lock
    content: iOSViewController 绑定 rootVC 后按持久化 bool 发一次 OrientationLock 并 flush
    status: pending
  - id: debug-menu-toggle
    content: MenuScene 增加 iOS 平台 section：forceLandscapeOnLaunch toggle（持久化+立即 requestOrientationLock）
    status: pending
  - id: runtime-buildcontext-wire
    content: EngineRuntime 注入 MenuScene BuildContext 的 requestOrientationLock 等回调
    status: pending
  - id: typecheck
    content: swiftc -typecheck 验证编译通过
    status: pending
isProject: false
---

# iOS 启动强制横屏（平台层）+ 持久化 bool + DebugMenu

## 目标

- iOS 启动进入游戏后：默认强制横屏（landscape），表现符合常规游戏。
- 增加 `forceLandscapeOnLaunch` 持久化 bool（UserDefaults），可在 DebugMenu 中切换，且**立即生效**。
- 分层边界：引擎侧只发 `PresentationSystem.enqueueOrientationLock(...)`；真正旋转/锁方向在 iOS 平台层执行。

## 关键现状（将复用）

- 已存在引擎→平台控制口：`PresentationSystem.enqueueOrientationLock` → `PresentationControlPort.requestOrientationLock`（见 `GameEngine_Ver_1/Presentation/PresentationCore.swift`）。
- iOS 平台控制后端已实现 iOS16+ `UIWindowScene.requestGeometryUpdate`（见 `GameEngine_Ver_1/Platforms/iOS/IOSPresentationBackends.swift`），但缺少 rootVC 绑定，iOS15- 无法触发旋转更新。

## 实施步骤

### 1) 新增：iOS 方向策略存储（mask + UserDefaults bool）

- 新增文件（平台层）：`GameEngine_Ver_1/Platforms/iOS/IOSOrientationPolicy.swift`
  - `static let userDefaultsKeyForceLandscapeOnLaunch = "..."`
  - `static var forceLandscapeOnLaunch: Bool`（默认 `true`，读写 `UserDefaults.standard`）
  - `static var supportedMask: UIInterfaceOrientationMask`（当前允许方向，运行时可变）
  - `static func mask(for lock: PresentationSystem.OrientationLock) -> UIInterfaceOrientationMask`

### 2) AppDelegate：让系统查询“当前允许方向”时走平台策略

- 修改 `GameEngine_Ver_1/Platforms/iOS/iOSAppDelegate.swift`
  - 添加 `application(_:supportedInterfaceOrientationsFor:) -> UIInterfaceOrientationMask`（仅 iOS 编译）返回 `IOSOrientationPolicy.supportedMask`
  - 在 `didFinishLaunchingWithOptions` 早期根据 `forceLandscapeOnLaunch` 初始化 `supportedMask`（减少启动时竖屏窗口先出现的概率）

### 3) iOSViewController：绑定 control backend 的 rootVC，并在启动时发一次 OrientationLock

- 修改 `GameEngine_Ver_1/Platforms/iOS/iOSViewController.swift`
  - 将 `controlBackend.bind(...)` 扩展为传入 `rootViewController: self`
  - `viewDidAppear` 中：
    - 读取 `IOSOrientationPolicy.forceLandscapeOnLaunch`
    - `runtime.presentation.enqueueOrientationLock(force ? .landscapeOnly : .unlock)`
    - `runtime.presentation.flushControlCommands()` 立即生效

### 4) IOSPresentationControlBackend：扩展 bind(rootVC) + iOS15- fallback（attemptRotation）

- 修改 `GameEngine_Ver_1/Platforms/iOS/IOSPresentationBackends.swift`
  - `bind(scene:)` → `bind(scene: UIWindowScene?, rootViewController: UIViewController?)`
  - `requestOrientationLock(_:)`：
    - 更新 `IOSOrientationPolicy.supportedMask`（方案二的“动态允许方向”本质，平台层落地）
    - iOS16+ 且 scene 有值：调用 `requestGeometryUpdate`（更强制）
    - 始终 best-effort：`rootVC?.setNeedsUpdateOfSupportedInterfaceOrientations()` + `UIViewController.attemptRotationToDeviceOrientation()`

### 5) DebugMenu：提供持久化 toggle（立即生效）

- 修改 `GameEngine_Ver_1/Runtime/Scenes/MenuScene.swift`
  - 在菜单 sections 中新增 `DebugMenuSection(id:"platform.ios", title:"平台 / Platform", ...)`（仅 iOS 编译）
  - 节点包含：
    - `toggleBool`："启动强制横屏 / Force Landscape on Launch"（get/set UserDefaults）
    - set 时：
      - 写入 `IOSOrientationPolicy.forceLandscapeOnLaunch`
      - 通过回调请求 `.landscapeOnly` / `.unlock` 以立即生效
- 修改 `GameEngine_Ver_1/Runtime/EngineRuntime.swift`
  - 扩展 `MenuScene.BuildContext`：新增 `platform` 回调（如 `requestOrientationLock`）或直接新增闭包字段
  - 构造 BuildContext 时注入：
    - `requestOrientationLock: { lock in self.presentation.enqueueOrientationLock(lock); self.presentation.flushControlCommands() }`

## 验证

- `swiftc -typecheck GameEngine_Ver_1/**/*.swift`
- 运行到 iOS：
  - 首次进入后应强制横屏（默认 true）
  - 在菜单 toggle 关闭后允许竖屏（unlock），再次开启立刻回到横屏

## 影响文件

- `GameEngine_Ver_1/Platforms/iOS/IOSOrientationPolicy.swift`（新增）
- `GameEngine_Ver_1/Platforms/iOS/iOSAppDelegate.swift`
- `GameEngine_Ver_1/Platforms/iOS/iOSViewController.swift`
- `GameEngine_Ver_1/Platforms/iOS/IOSPresentationBackends.swift`
- `GameEngine_Ver_1/Runtime/Scenes/MenuScene.swift`
- `GameEngine_Ver_1/Runtime/EngineRuntime.swift`

