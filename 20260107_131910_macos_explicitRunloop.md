20260107_131910_macos_explicitRunloop

## 变更目的

- **macOS**：在 `AppDelegate` 模式下**显式启动 runloop**（`NSApplication.run()`），并避免 `NSApplication.delegate` 弱引用导致 delegate 提前释放，从而确保 `applicationDidFinishLaunching(_:)` 能稳定触发并创建窗口。

## 修改点概述

- **修改文件**：`GameEngine_Ver_1/AppDelegate.swift`
- **修改范围（macOS 条件编译段）**：
  - 新增 `private static let sharedDelegate = AppDelegate()`：用于强引用持有 delegate
  - 新增 `static func main()`：显式创建/配置 `NSApplication` 并调用 `run()` 启动事件循环
  - `main()` 中 `app.delegate = sharedDelegate`：绑定 delegate，确保启动回调触发

## 关键代码

```swift
// GameEngine_Ver_1/AppDelegate.swift
// Function: AppDelegate.main()
// Purpose: macOS 显式启动 runloop：绑定 delegate 后调用 NSApplication.run()；
//          使用 static 强引用持有 delegate，避免 delegate 被提前释放导致窗口创建回调不触发。
#if os(macOS)
import AppKit

@main
final class AppDelegate: NSObject, NSApplicationDelegate {
    // 保持强引用：NSApplication.delegate 是弱引用，避免 delegate 被提前释放导致回调不触发
    private static let sharedDelegate = AppDelegate()

    // Function: main()
    // Purpose: 显式启动 macOS runloop
    static func main() {
        let app = NSApplication.shared
        app.delegate = sharedDelegate
        app.run()
    }

    // Function: applicationDidFinishLaunching(_:)
    // Purpose: 在启动完成回调中创建并展示 NSWindow（窗口创建逻辑在此处实现）
    func applicationDidFinishLaunching(_ notification: Notification) {
        // ... create window ...
    }
}
#endif
```


