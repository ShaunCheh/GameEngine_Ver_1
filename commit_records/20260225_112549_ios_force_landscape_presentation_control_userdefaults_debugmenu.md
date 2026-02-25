20260225_112549_ios_force_landscape_presentation_control_userdefaults_debugmenu

## 时间戳（来自系统 `date` 命令）

```bash
# File: commit_records/20260225_112549_ios_force_landscape_presentation_control_userdefaults_debugmenu.md
# Command: date +%Y%m%d_%H%M%S
20260225_112549
```

## 目标

在 iOS 上进入游戏后，按常规游戏体验**强制横屏**，并将“启动时强制横屏”做成一个**可持久化 bool**，同时遵循分层边界：

- **引擎侧**：只表达 `PresentationSystem.OrientationLock`（锁横屏/解锁等）
- **平台层（iOS）**：负责 UIKit 的方向 mask、触发旋转、iOS16+ 的 geometry update、iOS15- 的 fallback
- **UI（DebugMenu）**：提供 toggle（写入 UserDefaults，并立即发起 OrientationLock 请求）

## 修改前（关键问题点）

### 1) iOS 平台控制后端缺少 rootVC，且强依赖 `UIWindowScene`

```swift
// File: GameEngine_Ver_1/Platforms/iOS/IOSPresentationBackends.swift
// Type: IOSPresentationControlBackend
// Function: bind(scene:) / requestOrientationLock(_:)
// 功能（修改前）：
// - bind 只绑定 UIWindowScene
// - requestOrientationLock 依赖 iOS16+ 的 requestGeometryUpdate；iOS15- 直接返回 unsupported
final class IOSPresentationControlBackend: PresentationSystem.PresentationControlPort {
    private weak var scene: UIWindowScene?

    func bind(scene: UIWindowScene?) { self.scene = scene }

    func requestOrientationLock(_ lock: PresentationSystem.OrientationLock) -> PresentationSystem.RequestResult {
#if os(iOS)
        guard let scene else { return .failed("No UIWindowScene bound") }

        if #available(iOS 16.0, *) {
            let mask: UIInterfaceOrientationMask = {
                switch lock {
                case .unlock:
                    return .all
                case .portraitOnly:
                    return .portrait
                case .landscapeOnly:
                    return .landscape
                }
            }()

            let prefs = UIWindowScene.GeometryPreferences.iOS(interfaceOrientations: mask)
            scene.requestGeometryUpdate(prefs) { error in
                print("requestGeometryUpdate failed: \(error)")
            }
            return .ok
        } else {
            return .unsupported
        }
#else
        return .unsupported
#endif
    }
}
```

### 2) AppDelegate 不提供动态 supportedInterfaceOrientations（无法运行时切换）

```swift
// File: GameEngine_Ver_1/Platforms/iOS/iOSAppDelegate.swift
// Type: AppDelegate
// 功能（修改前）：未实现 application(_:supportedInterfaceOrientationsFor:)，系统无法读取动态 mask。
final class AppDelegate: UIResponder, UIApplicationDelegate {
    var window: UIWindow?

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        // 直接使用 iOSContentView.swift 里的 iOSViewController 作为根控制器（不走 SceneDelegate）
        let window = UIWindow(frame: UIScreen.main.bounds)
        window.rootViewController = iOSViewController()
        // window.rootViewController = UINavigationController(rootViewController: iOSViewController())
        // 不设置背景色，甚至不会触发-[UIApplication sendEvent:]
        // window.backgroundColor = .systemBackground
       window.backgroundColor = .white
    //    window.backgroundColor = .clear
        window.makeKeyAndVisible()
        self.window = window

        return true
    }
}
```

### 3) iOSViewController 未在启动时通过 PresentationSystem 发起方向锁请求

```swift
// File: GameEngine_Ver_1/Platforms/iOS/iOSViewController.swift
// Type: iOSViewController
// Function: viewDidAppear(_:)
// 功能（修改前）：仅 bind feed/control，并 refresh；没有启动时强制横屏逻辑，也没有可持久化开关。
override func viewDidAppear(_ animated: Bool) {
    super.viewDidAppear(animated)
    feedBackend.bind(view: view, scene: view.window?.windowScene)
    controlBackend.bind(scene: view.window?.windowScene)
    runtime.refreshPresentationSample()
}
```

## 修改后（平台化：UserDefaults + PresentationSystem + DebugMenu）

### 1) 新增 iOS 平台策略：`IOSOrientationPolicy`（持久化开关 + 当前 mask + lock->mask 映射）

```swift
// File: GameEngine_Ver_1/Platforms/iOS/IOSOrientationPolicy.swift
// Type: IOSOrientationPolicy
// 功能：
// - forceLandscapeOnLaunch：UserDefaults 持久化启动偏好（默认 true）
// - supportedMask：当前运行时允许方向 mask（由 platform 控制后端更新）
// - mask(for:)：把引擎的 OrientationLock 映射到 UIKit mask
#if os(iOS)
import UIKit

/// iOS-only orientation policy (platform layer).
///
/// Intent:
/// - Keep orientation decisions OUT of engine/game logic.
/// - Engine expresses desired `PresentationSystem.OrientationLock`.
/// - Platform maps that to a UIKit orientation mask, persists boot preference, and triggers rotation.
enum IOSOrientationPolicy {
    static let userDefaultsKeyForceLandscapeOnLaunch = "GameEngine_Ver_1.forceLandscapeOnLaunch"

    /// Persistent boot preference: whether we force landscape when the app enters the game.
    ///
    /// Default: true (typical game behavior).
    static var forceLandscapeOnLaunch: Bool {
        get {
            (UserDefaults.standard.object(forKey: userDefaultsKeyForceLandscapeOnLaunch) as? Bool) ?? true
        }
        set {
            UserDefaults.standard.set(newValue, forKey: userDefaultsKeyForceLandscapeOnLaunch)
        }
    }

    /// Current app-wide supported orientation mask (dynamic).
    ///
    /// Used by AppDelegate `supportedInterfaceOrientationsFor`.
    static var supportedMask: UIInterfaceOrientationMask = .allButUpsideDown

    static func mask(for lock: PresentationSystem.OrientationLock) -> UIInterfaceOrientationMask {
        switch lock {
        case .unlock:
            // Safe default: allow portrait + both landscapes; exclude upside-down unless explicitly needed.
            // (Info.plist for iPhone also typically excludes upside-down.)
            if UIDevice.current.userInterfaceIdiom == .pad {
                return .all
            }
            return .allButUpsideDown
        case .portraitOnly:
            return .portrait
        case .landscapeOnly:
            return .landscape
        }
    }

    static func apply(lock: PresentationSystem.OrientationLock) {
        supportedMask = mask(for: lock)
    }
}
#endif
```

### 2) AppDelegate：动态返回 supported orientations，并在启动早期初始化 mask

```swift
// File: GameEngine_Ver_1/Platforms/iOS/iOSAppDelegate.swift
// Type: AppDelegate
// Function: application(_:supportedInterfaceOrientationsFor:)
// 功能：系统查询支持方向时，返回 IOSOrientationPolicy.supportedMask（实现运行时可变）。
func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
    IOSOrientationPolicy.supportedMask
}
```

```swift
// File: GameEngine_Ver_1/Platforms/iOS/iOSAppDelegate.swift
// Function: application(_:didFinishLaunchingWithOptions:)
// 功能：尽早根据持久化偏好初始化 supportedMask，减少“先竖屏出现再旋转”的概率。
let initialLock: PresentationSystem.OrientationLock =
    IOSOrientationPolicy.forceLandscapeOnLaunch ? .landscapeOnly : .unlock
IOSOrientationPolicy.apply(lock: initialLock)
```

### 3) IOSPresentationControlBackend：扩展 bind 绑定 rootVC，并提供 iOS16+/iOS15- 双路径

```swift
// File: GameEngine_Ver_1/Platforms/iOS/IOSPresentationBackends.swift
// Type: IOSPresentationControlBackend
// Function: bind(scene:rootViewController:)
// 功能：绑定 rootVC 以便在 iOS15- 仍能触发 attemptRotation（iOS16+ 可额外 setNeedsUpdate...）。
func bind(scene: UIWindowScene?, rootViewController: UIViewController?) {
    self.scene = scene
    self.rootViewController = rootViewController
}
```

```swift
// File: GameEngine_Ver_1/Platforms/iOS/IOSPresentationBackends.swift
// Function: requestOrientationLock(_:)
// 功能：
// - 更新 IOSOrientationPolicy.supportedMask（动态允许方向）
// - iOS16+：requestGeometryUpdate（更强制）
// - best-effort：setNeedsUpdateOfSupportedInterfaceOrientations + attemptRotation（覆盖 iOS15-）
let mask = IOSOrientationPolicy.mask(for: lock)
IOSOrientationPolicy.supportedMask = mask

let targetScene: UIWindowScene? = {
    if let scene { return scene }
    let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
    return scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first
}()

if #available(iOS 16.0, *), let targetScene {
    let prefs = UIWindowScene.GeometryPreferences.iOS(interfaceOrientations: mask)
    targetScene.requestGeometryUpdate(prefs) { error in
        print("requestGeometryUpdate failed: \(error)")
    }
}

if #available(iOS 16.0, *) {
    rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
}
UIViewController.attemptRotationToDeviceOrientation()
```

### 4) iOSViewController：启动时读取 UserDefaults，走 PresentationSystem 发起 OrientationLock

```swift
// File: GameEngine_Ver_1/Platforms/iOS/iOSViewController.swift
// Type: iOSViewController
// Function: viewDidAppear(_:)
// 功能：
// - bind control backend 时把 rootVC=self 交给平台层
// - 启动时读取持久化开关，enqueueOrientationLock 并 flush，立即生效
override func viewDidAppear(_ animated: Bool) {
    super.viewDidAppear(animated)

    feedBackend.bind(view: view, scene: view.window?.windowScene)
    controlBackend.bind(scene: view.window?.windowScene, rootViewController: self)

#if os(iOS)
    // Boot-time orientation lock is a PLATFORM concern:
    // - preference persisted in UserDefaults
    // - request is issued through PresentationSystem (engine->platform port)
    let lock: PresentationSystem.OrientationLock =
        IOSOrientationPolicy.forceLandscapeOnLaunch ? .landscapeOnly : .unlock
    runtime.presentation.enqueueOrientationLock(lock)
    runtime.presentation.flushControlCommands()
#endif
    runtime.refreshPresentationSample()
}
```

### 5) DebugMenu：新增 iOS 平台开关（立即生效 + 持久化）

```swift
// File: GameEngine_Ver_1/Runtime/Scenes/MenuScene.swift
// Type: MenuScene.BuildContext
// 功能：注入平台请求回调（orientation lock），由 EngineRuntime 提供实现。
struct BuildContext {
    let display: PresentationSystem.DisplayState
    let windowSizePx: CGSize
    let rawPressedKeys: Set<InputSystem.KeyCode>

    let currentScene: GameScene
    let sceneStackDepth: Int
    let entries: [SceneEntry]

    /// Stack mutations (deferred).
    let enqueue: (SceneStackAction) -> Void

    /// Platform request: orientation lock (immediate effect).
    let requestOrientationLock: (PresentationSystem.OrientationLock) -> Void
}
```

```swift
// File: GameEngine_Ver_1/Runtime/EngineRuntime.swift
// Function: tickRenderFrame()（menuScene.buildUI 构造 BuildContext）
// 功能：将 requestOrientationLock 回调接到 PresentationSystem（并 flush），使菜单 toggle 立即生效。
menuScene.buildUI(ui: ui, ctx: MenuScene.BuildContext(
    display: display,
    windowSizePx: windowSizePx,
    rawPressedKeys: rawInput.pressedKeys,
    currentScene: current,
    sceneStackDepth: sceneStack.scenes.count,
    entries: menuSceneEntries,
    enqueue: { [weak self] action in
        self?.sceneStack.enqueue(action)
    },
    requestOrientationLock: { [weak self] lock in
        guard let self else { return }
        self.presentation.enqueueOrientationLock(lock)
        self.presentation.flushControlCommands()
    }
))
```

```swift
// File: GameEngine_Ver_1/Runtime/Scenes/MenuScene.swift
// Function: buildUI(ui:ctx:)
// 功能：iOS-only 平台 section：切换“启动强制横屏”后写入 UserDefaults，并立即请求 OrientationLock 生效。
sections.append(DebugMenuSection(
    id: "platform.ios",
    title: "平台 / Platform",
    order: 10,
    nodes: { [requestOrientationLock = ctx.requestOrientationLock] in
        [
            .toggleBool(
                id: "platform.ios.forceLandscapeOnLaunch",
                title: "启动强制横屏 / Force Landscape on Launch",
                get: { IOSOrientationPolicy.forceLandscapeOnLaunch },
                set: { newValue in
                    IOSOrientationPolicy.forceLandscapeOnLaunch = newValue
                    requestOrientationLock(newValue ? .landscapeOnly : .unlock)
                }
            )
        ]
    }
))
```

## 变更文件

- 新增：`GameEngine_Ver_1/Platforms/iOS/IOSOrientationPolicy.swift`
- 修改：
  - `GameEngine_Ver_1/Platforms/iOS/iOSAppDelegate.swift`
  - `GameEngine_Ver_1/Platforms/iOS/iOSViewController.swift`
  - `GameEngine_Ver_1/Platforms/iOS/IOSPresentationBackends.swift`
  - `GameEngine_Ver_1/Runtime/EngineRuntime.swift`
  - `GameEngine_Ver_1/Runtime/Scenes/MenuScene.swift`

## 验证

```bash
# File: (workspace)
# Command: swiftc -typecheck GameEngine_Ver_1/**/*.swift
# Result: success (warnings only)
```

