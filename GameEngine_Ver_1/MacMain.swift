//
//  MacMain.swift
//  GameEngine_Ver_1
//
//  macOS 入口：不使用 NSApplicationDelegate/AppDelegate，直接创建 NSWindow 并运行事件循环。
//
//  Created by Shaun on 2026/1/7.
//

#if os(macOS)
import AppKit

@main
enum MacMain {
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

        window.center()
        window.title = "GameEngine_Ver_1"
        window.contentViewController = MainViewController()
        // 避免 contentViewController 的 preferredContentSize / fittingSize 为 0 导致窗口内容区塌缩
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


