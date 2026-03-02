//
//  AppDelegate.swift
//  GameEngine_Ver_1
//
//  macOS 入口：
//  - 使用 NSApplicationDelegate
//  - 在 AppDelegate 内显式启动 runloop（NSApplication.run）
//  - 在 applicationDidFinishLaunching 中创建 NSWindow 并设置内容控制器（不依赖 SwiftUI）
//
//  Created by Shaun on 2026/1/7.
//

#if os(macOS)
import AppKit

/// Legacy engine app entry (no longer @main).
///
/// Main app entry is implemented by MainShell under `MainShell/Platforms/macOS/*`.
final class EngineAppDelegate_Legacy: NSObject, NSApplicationDelegate {
    // 保持强引用：NSApplication.delegate 是弱引用，避免 delegate 被提前释放导致回调不触发
    private static let sharedDelegate = EngineAppDelegate_Legacy()

    // 保持强引用，避免 window 被释放后窗口消失
    private var window: NSWindow?

    // Function: main()
    // Purpose: 显式启动 macOS runloop：绑定 delegate 后调用 NSApplication.run()
    static func main() {
        let app = NSApplication.shared
        app.delegate = sharedDelegate
        app.run()
    }

    // Function: applicationDidFinishLaunching(_:)
    // Purpose: 创建并展示主窗口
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


