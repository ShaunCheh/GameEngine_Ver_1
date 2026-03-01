//
//  AppDelegate.swift
//  GameEngine_Ver_1
//
//  iOS / iPadOS / visionOS 入口：
//  - 纯 UIKit AppDelegate 入口（不引入 SwiftUI）
//
//  Created by Shaun on 2026/1/7.
//

#if os(iOS) || os(visionOS)
import UIKit

/// Legacy engine app entry (no longer @main).
///
/// Main app entry is implemented by MainShell under `MainShell/Platforms/iOS/*`.
final class EngineAppDelegate_Legacy: UIResponder, UIApplicationDelegate {
    // App-based lifecycle：由 AppDelegate 持有窗口（当禁用 Scene Manifest 时生效）
    var window: UIWindow?

#if os(iOS)
    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        IOSOrientationPolicy.supportedMask
    }
#endif

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
#if os(iOS)
        // Initialize orientation mask as early as possible to reduce the chance of showing portrait first.
        let initialLock: PresentationSystem.OrientationLock =
            IOSOrientationPolicy.forceLandscapeOnLaunch ? .landscapeOnly : .unlock
        IOSOrientationPolicy.apply(lock: initialLock)
#endif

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


//    // Scene-based lifecycle（当前按你的要求先注释掉）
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


