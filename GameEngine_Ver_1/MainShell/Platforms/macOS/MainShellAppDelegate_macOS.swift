#if os(macOS)
import AppKit

/// MainShellApp (AppKit) entrypoint.
///
/// Requirements:
/// - No SwiftUI.
/// - Treat Game/Editor like two apps under one shell.
///
/// NOTE:
/// This file name is platform-suffixed to avoid Xcode build conflicts like:
/// "Multiple commands produce .../MainShellAppDelegate.stringsdata".
@main
final class AppDelegate: NSObject, NSApplicationDelegate {
    private static let sharedDelegate = AppDelegate()
    private var window: NSWindow?

    static func main() {
        let app = NSApplication.shared
        app.delegate = sharedDelegate
        app.run()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        _ = notification
        NSApp.setActivationPolicy(.regular)

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 960, height: 540),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "MainShellApp"
        window.contentViewController = MainShellViewController_macOS()
        window.setContentSize(NSSize(width: 960, height: 540))
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        self.window = window
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        _ = sender
        return true
    }
}
#endif

