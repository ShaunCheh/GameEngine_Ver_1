20260107_171051_ios_appdelegate_directWindow

## Commit message（可复制）

```text
# .git/COMMIT_EDITMSG
fix(iOS): AppDelegate 直建 UIWindow，禁用 Scene Manifest

- iOSAppDelegate: didFinishLaunching 中直接创建 UIWindow 并使用 iOSViewController
- 注释 scene-based configurationForConnecting（不再依赖 SceneDelegate）
- project.pbxproj: 关闭 UIApplicationSceneManifest 生成（改走 App-based lifecycle）
- 修复 didFinishLaunching 缺少显式 return（return true）
```

## 变更摘要

- **iOS**：从 Scene-based lifecycle 切换到 App-based lifecycle（直接在 `AppDelegate` 创建 `UIWindow`）。
- **配置**：关闭 Info.plist 的 `UIApplicationSceneManifest` 自动生成，确保系统不会优先走 SceneDelegate 生命周期。
- **修复**：补上 `didFinishLaunchingWithOptions` 的显式 `return true`，避免编译报错 `Missing return in instance method expected to return 'Bool'`。

## 关键代码

### 1) iOS：在 AppDelegate 内直接创建 UIWindow（并显式 return）

```swift
// GameEngine_Ver_1/Platforms/iOS/iOSAppDelegate.swift
// Function: AppDelegate.application(_:didFinishLaunchingWithOptions:)
// Purpose: iOS App-based lifecycle 入口；创建 UIWindow，并把 iOSViewController 设为 rootViewController。
#if os(iOS) || os(visionOS)
import UIKit

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    // Purpose: 持有 UIWindow，避免被释放导致黑屏
    var window: UIWindow?

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        let window = UIWindow(frame: UIScreen.main.bounds)
        window.rootViewController = iOSViewController()
        window.makeKeyAndVisible()
        self.window = window
        return true
    }

//    // Scene-based lifecycle（已按需求注释掉）
//    func application(
//        _ application: UIApplication,
//        configurationForConnecting connectingSceneSession: UISceneSession,
//        options: UIScene.ConnectionOptions
//    ) -> UISceneConfiguration {
//        let config = UISceneConfiguration(
//            name: "Default Configuration",
//            sessionRole: connectingSceneSession.role
//        )
//        config.delegateClass = SceneDelegate.self
//        return config
//    }
}
#endif
```

### 2) 关闭 Scene Manifest 自动生成（避免走 SceneDelegate）

```text
# GameEngine_Ver_1.xcodeproj/project.pbxproj
# Key: INFOPLIST_KEY_UIApplicationSceneManifest_Generation
"INFOPLIST_KEY_UIApplicationSceneManifest_Generation[sdk=iphoneos*]" = NO;
"INFOPLIST_KEY_UIApplicationSceneManifest_Generation[sdk=iphonesimulator*]" = NO;
```


