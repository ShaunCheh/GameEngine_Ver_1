//
//  AppDelegate.swift
//  GameEngine_Ver_1
//
//  Created by Shaun on 2026/1/7.
//

#if os(iOS) || os(visionOS)
import UIKit

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        true
    }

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

#if os(macOS)
import AppKit
// import Cocoa

@main
final class AppDelegate: NSObject, NSApplicationDelegate {
    // 保持强引用：NSApplication.delegate 是弱引用，避免 delegate 被提前释放导致回调不触发
    private static let sharedDelegate = AppDelegate()

    // 保持强引用，避免 window 被释放后窗口消失
    private var window: NSWindow?

    // Function: main()
    // Purpose: 显式启动 macOS runloop：手动创建并绑定 delegate，然后调用 NSApplication.run()。
    static func main() {
        let app = NSApplication.shared
        app.delegate = sharedDelegate
        app.run()
    }

    // Function: applicationDidFinishLaunching(_:)
    // Purpose: macOS 入口；使用传统 NSApplicationDelegate，在启动时创建 NSWindow 并显示。
    func applicationDidFinishLaunching(_ notification: Notification) {
        print(">>> didFinishLaunching called")
        NSApp.setActivationPolicy(.regular)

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

        NSApp.activate(ignoringOtherApps: true)

        self.window = window
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}
#endif
