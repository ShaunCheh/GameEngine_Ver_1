20260301_184344_mainshellapp_host_app_entry_and_routing

本记录用于总结本次将“启动入口 + 外层 Host App（MainShell）+ 渲染帧路由（EngineLoop→Coordinator）”落地的修改情况，**不涉及 target 调整**（仍在当前 `GameEngine_Ver_1` target 内完成）。

时间戳来源（系统命令）：

```bash
# Command: date +%Y%m%d_%H%M%S
20260301_184344
```

---

## 改动目标（本次范围）
- **不引入 SwiftUI**（仅 UIKit / AppKit）。
- **暂时不动 target**：在当前 `GameEngine_Ver_1` target 基础上，把启动入口改为“外部 Host App（MainShell）”。
- 让现有 Game Engine（`EngineRuntime + Nier2BGameInstance()`）仍能运行，但渲染 tick 由外层协调器路由，为后续 Game↔Editor 切换/暂停/后台继续/终止打基础。

---

## 修改前：启动入口与渲染驱动（概念上）
### iOS
- 入口文件：`GameEngine_Ver_1/Platforms/iOS/iOSAppDelegate.swift`
- 根控制器：`GameEngine_Ver_1/Platforms/iOS/iOSViewController.swift`（创建 `MTKView`、`EngineRuntime`、`EngineLoop`）

### macOS
- 入口文件：`GameEngine_Ver_1/Platforms/macOS/macOSAppDelegate.swift`
- 根控制器：`GameEngine_Ver_1/Platforms/macOS/macOSViewController.swift`（创建 `MTKView`、`EngineRuntime`、`EngineLoop`）

### 渲染帧驱动
- `EngineLoop` 直接持有 `EngineRuntime`，每帧直接调用 `runtime.tickRenderFrame()`。

```swift
// File: GameEngine_Ver_1/Runtime/EngineLoop.swift
// Function: EngineLoop.draw(in:)
// Purpose (before): MTKView 每帧直接驱动 EngineRuntime.tickRenderFrame()
final class EngineLoop: NSObject, MTKViewDelegate {
    private let runtime: EngineRuntime
    init(runtime: EngineRuntime) { self.runtime = runtime; super.init() }
    func draw(in view: MTKView) { runtime.tickRenderFrame() }
    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) { runtime.refreshPresentationSample() }
}
```

---

## 修改后：MainShell 作为外部 Host App 启动入口 + Coordinator 路由渲染

### 1) 新增 MainShell 启动入口（UIKit/AppKit，无 SwiftUI）
#### iOS/visionOS：MainShell UIKit `@main`
- 新入口文件：`GameEngine_Ver_1/MainShell/Platforms/iOS/MainShellAppDelegate.swift`
- 新根控制器：`GameEngine_Ver_1/MainShell/Platforms/iOS/MainShellViewController_iOS.swift`

```swift
// File: GameEngine_Ver_1/MainShell/Platforms/iOS/MainShellAppDelegate.swift
// Class: AppDelegate
// Function: application(_:didFinishLaunchingWithOptions:)
// Purpose: MainShell（外部 Host App）创建 UIWindow，并用 MainShell 根控制器承载 MTKView
@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        let window = UIWindow(frame: UIScreen.main.bounds)
        window.rootViewController = MainShellViewController_iOS()
        window.makeKeyAndVisible()
        self.window = window
        return true
    }
}
```

#### macOS：MainShell AppKit `@main`
- 新入口文件：`GameEngine_Ver_1/MainShell/Platforms/macOS/MainShellAppDelegate_macOS.swift`
- 新根控制器：`GameEngine_Ver_1/MainShell/Platforms/macOS/MainShellViewController_macOS.swift`

```swift
// File: GameEngine_Ver_1/MainShell/Platforms/macOS/MainShellAppDelegate_macOS.swift
// Class: AppDelegate
// Function: applicationDidFinishLaunching(_:)
// Purpose: MainShell（外部 Host App）创建 NSWindow，并使用 MainShell 根控制器承载 MTKView
@main
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        let window = NSWindow(/* ... */)
        window.contentViewController = MainShellViewController_macOS()
        window.makeKeyAndOrderFront(nil)
        self.window = window
    }
}
```

### 2) 将原 Platforms 入口降级为 Legacy（不再 `@main`）
目的是：**在不动 target 的前提下**，确保启动入口从 `Platforms/*` 转移到 `MainShell/Platforms/*`。

- iOS：`GameEngine_Ver_1/Platforms/iOS/iOSAppDelegate.swift`
  - `@main AppDelegate` → `EngineAppDelegate_Legacy`（无 `@main`）
- macOS：`GameEngine_Ver_1/Platforms/macOS/macOSAppDelegate.swift`
  - `@main AppDelegate` → `EngineAppDelegate_Legacy`（无 `@main`）

```swift
// File: GameEngine_Ver_1/Platforms/iOS/iOSAppDelegate.swift
// Class: EngineAppDelegate_Legacy
// Purpose: 保留旧入口实现，但不再作为 @main；主入口已迁移到 MainShell
final class EngineAppDelegate_Legacy: UIResponder, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        let window = UIWindow(frame: UIScreen.main.bounds)
        window.rootViewController = iOSViewController()
        window.makeKeyAndVisible()
        self.window = window
        return true
    }
}
```

### 3) 引入外层协调器 `AppCoordinator`（为切换/暂停/后台继续/终止做骨架）
新增文件：`GameEngine_Ver_1/MainShell/AppCoordinator.swift`

关键点：
- **把 Game 与 Editor 当作“两个 App”**（两个 slot）。
- 支持离开时策略：`pause / backgroundContinue / terminate`。
- 在非前台时：**不转发渲染 tick**（避免后台继续时触碰渲染/Drawable）。

```swift
// File: GameEngine_Ver_1/MainShell/AppCoordinator.swift
// Class: AppCoordinator
// Function: switchMode(to:leavingPolicy:)
// Purpose: 切换模式时，离开的 runtime 可选择 pause/backgroundContinue/terminate
final class AppCoordinator: NSObject, EngineLoopDriver {
    func switchMode(to newMode: AppMode, leavingPolicy: RuntimeExitPolicy) {
        // 1) leavingSlot.runtime?.onFocusLost() 释放输入/指针捕获
        // 2) 根据 leavingPolicy 设定 slot 状态或释放 runtime
        // 3) 进入新 mode，必要时通过 factory 创建 runtime，再置为 foregroundActive
    }
}
```

### 4) 改造 `EngineLoop`：从“直连 EngineRuntime”变成“可路由 driver”
修改文件：`GameEngine_Ver_1/Runtime/EngineLoop.swift`

目的：
- **MTKViewDelegate 的 draw/resize 事件不再绑定某个具体 runtime**。
- 允许外层（Coordinator）决定“本帧要不要推进渲染”（例如 paused/background 时不推进）。
- 仍保留 `convenience init(runtime:)`，以兼容老代码/便于渐进迁移。

```swift
// File: GameEngine_Ver_1/Runtime/EngineLoop.swift
// Protocol: EngineLoopDriver
// Purpose: 把 draw/resize 回调抽象为 driver，使外壳可路由渲染 tick
protocol EngineLoopDriver: AnyObject {
    func engineLoopDraw(in view: MTKView)
    func engineLoop(_ view: MTKView, drawableSizeWillChange size: CGSize)
}

// File: GameEngine_Ver_1/Runtime/EngineLoop.swift
// Class: EngineLoop
// Function: draw(in:)
// Purpose (after): MTKView 每帧调用 driver，由外层决定是否推进 runtime
final class EngineLoop: NSObject, MTKViewDelegate {
    private weak var driver: EngineLoopDriver?
    init(driver: EngineLoopDriver) { self.driver = driver; super.init() }
    func draw(in view: MTKView) { driver?.engineLoopDraw(in: view) }
}
```

### 5) MainShell 根控制器装配现有 GameEngine（仍是 EngineRuntime + Nier2BGameInstance）
#### iOS：`MainShellViewController_iOS`
- 文件：`GameEngine_Ver_1/MainShell/Platforms/iOS/MainShellViewController_iOS.swift`
- 关键装配步骤（函数：`viewDidLoad()`）：\n
  - 创建 `EngineRuntime(mtkView:..., game: Nier2BGameInstance(), ...)`\n
  - `mtkView.ingress = runtime.inputIngress`（输入进入引擎）\n
  - `coordinator = AppCoordinator(gameRuntime: runtime)`\n
  - `mtkView.delegate = EngineLoop(driver: coordinator)`（渲染经协调器路由）\n

```swift
// File: GameEngine_Ver_1/MainShell/Platforms/iOS/MainShellViewController_iOS.swift
// Class: MainShellViewController_iOS
// Function: viewDidLoad()
// Purpose: 外壳装配 EngineRuntime，并把 MTKView 的帧驱动交给 AppCoordinator 路由
override func viewDidLoad() {
    runtime = EngineRuntime(mtkView: mtkView,
                            viewportPolicy: .singleFullScreen(.fitNoCrop),
                            game: Nier2BGameInstance(),
                            makePresentationFeed: { /* ... */ },
                            makePresentationControl: { /* ... */ })
    mtkView.ingress = runtime.inputIngress
    coordinator = AppCoordinator(gameRuntime: runtime)
    mtkView.delegate = EngineLoop(driver: coordinator)
}
```

#### macOS：`MainShellViewController_macOS`
- 文件：`GameEngine_Ver_1/MainShell/Platforms/macOS/MainShellViewController_macOS.swift`
- 关键装配步骤（函数：`viewDidLoad()` + `viewDidAppear()`）：\n
  - 创建 `EngineRuntime`（同 iOS）\n
  - 绑定 `MacPresentationFeedBackend / MacPresentationControlBackend`\n
  - 将 `NSWindow.didResignKey` 事件转发为 `coordinator.onFocusLost()`\n

---

## 入口与依赖关系的“新启动链路”（简图）
```text
Platform(@main AppDelegate)
  -> MainShellRootViewController(创建 MTKView)
     -> EngineRuntime(mtkView, game=Nier2BGameInstance)
     -> AppCoordinator(gameRuntime=EngineRuntime)
     -> EngineLoop(driver=AppCoordinator) as MTKViewDelegate
        -> 每帧 draw -> AppCoordinator.engineLoopDraw -> EngineRuntime.tickRenderFrame()
```

---

## SwiftUI 相关确认（本次要求：不要引入 SwiftUI）
- `GameEngine_Ver_1/Platforms/iOS/iOSAppDelegate.swift` 已移除 `import SwiftUI` 与 `struct ...: App` 等 SwiftUI 入口。
- 新 MainShell 入口均为 UIKit/AppKit，不使用 SwiftUI。

---

## 备注与后续工作（未在本次完成）
- 当前 `AppCoordinator` 已提供 **pause/backgroundContinue/terminate** 的 slot 状态机骨架，但：\n
  - 尚未实现真正的 `backgroundTick`（后台继续的非渲染工作循环）。\n
  - 尚未接入真正的 Editor runtime（`editorSlot` 仍为空/待 factory）。\n
  - 尚未做“切换触发 UI/快捷键/菜单项”。\n
- 现有 `GameEngine_Ver_1/Platforms/iOS/iOSViewController.swift` 与 `GameEngine_Ver_1/Platforms/macOS/macOSViewController.swift` 仍保留（可作为 legacy 参考/或后续清理）。主启动入口已由 MainShell 接管。\n

