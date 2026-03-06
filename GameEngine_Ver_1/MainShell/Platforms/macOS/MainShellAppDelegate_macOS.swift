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

        // Ensure the window is resizable and not implicitly locked by content sizing.
        // - Some setups can end up with a fixed-size window if content min/max sizes collapse.
        // - We keep a reasonable minimum and an effectively unbounded maximum.
        window.styleMask.insert(.resizable)
        // Keep enough vertical space for editor panels that pin to bottom (e.g. FBX panel).
        window.contentMinSize = NSSize(width: 640, height: 420)
        window.contentMaxSize = NSSize(width: 100_000, height: 100_000)

        // Initial default size (user can resize freely afterwards).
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

