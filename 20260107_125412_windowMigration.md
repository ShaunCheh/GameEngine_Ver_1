20260107_125412_windowMigration

## 目的

- **跨 macOS / iOS / iPadOS**：不再使用 SwiftUI 的 `WindowGroup` 启动窗口。
- **完全移除 SwiftUI 依赖**：不 `import SwiftUI`，不使用 `UIHostingController/NSHostingView`。
- **各平台使用传统方式创建窗口**：
  - **macOS**：直接创建 `NSWindow`，并运行 `NSApplication` 的事件循环。
  - **iOS / iPadOS**：使用 `UIApplicationDelegate + UIWindowSceneDelegate`，在 `SceneDelegate` 中创建 `UIWindow`。

## 变更摘要（文件级）

- **删除**
  - `GameEngine_Ver_1/GameEngine_Ver_1App.swift`：原 SwiftUI `@main App` 入口（`WindowGroup`）。
  - `GameEngine_Ver_1/MainWindowController.swift`：曾引入的 `NSWindowController` 方案（后续改为“直接建 NSWindow”）。

- **新增 / 修改**
  - `GameEngine_Ver_1/MacMain.swift`：macOS 专用入口（不使用 AppDelegate），直接创建 `NSWindow` 并 `NSApp.run()`。
  - `GameEngine_Ver_1/AppDelegate.swift`：iOS/iPadOS/visionOS 的 `UIApplicationDelegate` 入口（为 Scene 配置 `SceneDelegate`）。
  - `GameEngine_Ver_1/SceneDelegate.swift`：iOS/iPadOS/visionOS 在 `scene(_:willConnectTo:options:)` 中创建 `UIWindow`。
  - `GameEngine_Ver_1/ContentView.swift`：不再是 SwiftUI View；改为：
    - `RootViewController`（UIKit）作为 iOS/iPadOS/visionOS 根控制器
    - `MainViewController`（AppKit）作为 macOS 窗口内容控制器

## 关键实现

### macOS：直接创建 `NSWindow`（无 AppDelegate）

```swift
// GameEngine_Ver_1/MacMain.swift
// Function: MacMain.main()
// Purpose: macOS 入口；不使用 NSApplicationDelegate，直接创建 NSWindow 并启动事件循环。
#if os(macOS)
import AppKit

@main
enum MacMain {
    // 保持强引用，避免 window 被释放后窗口消失
    private static var window: NSWindow?

    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 960, height: 540),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )

        window.title = "GameEngine_Ver_1"
        window.contentViewController = MainViewController()

        // Fix: 避免只剩标题栏（内容区尺寸塌缩到 0）
        window.setContentSize(NSSize(width: 960, height: 540))
        window.center()
        window.makeKeyAndOrderFront(nil)

        // 关闭窗口时自动退出（替代 applicationShouldTerminateAfterLastWindowClosed）
        NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification,
            object: window,
            queue: .main
        ) { _ in
            NSApp.terminate(nil)
        }

        app.activate(ignoringOtherApps: true)

        MacMain.window = window
        app.run()
    }
}
#endif
```

### iOS / iPadOS：在 SceneDelegate 中创建 `UIWindow`

```swift
// GameEngine_Ver_1/SceneDelegate.swift
// Function: SceneDelegate.scene(_:willConnectTo:options:)
// Purpose: iOS/iPadOS 传统窗口创建；从 UIWindowScene 创建 UIWindow 并设置根控制器。
#if os(iOS) || os(visionOS)
import UIKit

final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?

    func scene(
        _ scene: UIScene,
        willConnectTo session: UISceneSession,
        options connectionOptions: UIScene.ConnectionOptions
    ) {
        guard let windowScene = scene as? UIWindowScene else { return }

        let window = UIWindow(windowScene: windowScene)
        window.rootViewController = RootViewController()
        window.makeKeyAndVisible()
        self.window = window
    }
}
#endif
```

```swift
// GameEngine_Ver_1/AppDelegate.swift
// Function: AppDelegate.application(_:configurationForConnecting:options:)
// Purpose: 指定 UISceneConfiguration，并绑定 SceneDelegate（保证系统能走到 scene 生命周期）。
#if os(iOS) || os(visionOS)
import UIKit

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        configurationForConnecting connectingSceneSession: UISceneSession,
        options: UIScene.ConnectionOptions
    ) -> UISceneConfiguration {
        let config = UISceneConfiguration(
            name: "Default Configuration",
            sessionRole: connectingSceneSession.role
        )
        config.delegateClass = SceneDelegate.self
        return config
    }
}
#endif
```

### UI：纯 UIKit / AppKit（无 SwiftUI）

```swift
// GameEngine_Ver_1/ContentView.swift
// Function: RootViewController.viewDidLoad()
// Purpose: iOS/iPadOS/visionOS 的根界面；用 UILabel + AutoLayout 显示文本。
#if canImport(UIKit) && !os(watchOS)
import UIKit

final class RootViewController: UIViewController {
    override func viewDidLoad() {
        super.viewDidLoad()

        view.backgroundColor = .systemBackground

        let label = UILabel()
        label.translatesAutoresizingMaskIntoConstraints = false
        label.text = "Hello, world!"
        label.font = .systemFont(ofSize: 24, weight: .semibold)
        label.textColor = .label
        label.numberOfLines = 0
        label.textAlignment = .center

        view.addSubview(label)

        NSLayoutConstraint.activate([
            label.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            label.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            label.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 24),
            label.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -24),
        ])
    }
}
#endif
```

```swift
// GameEngine_Ver_1/ContentView.swift
// Function: MainViewController.loadView()
// Purpose: macOS 窗口内容；创建 NSView 并居中显示文字，提供 preferredContentSize 防止窗口内容区为 0。
#if os(macOS)
import AppKit

final class MainViewController: NSViewController {
    override func loadView() {
        let rootView = NSView(frame: NSRect(x: 0, y: 0, width: 960, height: 540))
        rootView.wantsLayer = true
        rootView.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        view = rootView

        preferredContentSize = NSSize(width: 960, height: 540)

        let label = NSTextField(labelWithString: "Hello, world!")
        label.translatesAutoresizingMaskIntoConstraints = false
        label.alignment = .center
        label.font = NSFont.systemFont(ofSize: 24, weight: .semibold)
        label.textColor = NSColor.labelColor

        rootView.addSubview(label)

        NSLayoutConstraint.activate([
            label.centerXAnchor.constraint(equalTo: rootView.centerXAnchor),
            label.centerYAnchor.constraint(equalTo: rootView.centerYAnchor),
            label.leadingAnchor.constraint(greaterThanOrEqualTo: rootView.leadingAnchor, constant: 24),
            label.trailingAnchor.constraint(lessThanOrEqualTo: rootView.trailingAnchor, constant: -24),
        ])
    }
}
#endif
```

## 已知注意点

- 由于项目 target 同时包含 `xros/xrsimulator`，iOS 入口处用条件编译把 `visionOS` 也纳入 UIKit 启动链路（以避免没有入口导致无法编译）。如果你明确不需要 visionOS，可以再把相关 `os(visionOS)` 条件去掉或单独处理。


