//
//  AppDelegate.swift
//  GameEngine_Ver_1
//
//  iOS / iPadOS / visionOS 入口：
//  - 使用 UIApplicationDelegate 提供 Scene 配置
//  - 绑定 SceneDelegate 以走传统的 UIWindow 创建流程（不依赖 SwiftUI）
//
//  Created by Shaun on 2026/1/7.
//

#if os(iOS) || os(visionOS)
import UIKit

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    // App-based lifecycle：由 AppDelegate 持有窗口（当禁用 Scene Manifest 时生效）
    var window: UIWindow?

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        // 直接使用 iOSContentView.swift 里的 iOSViewController 作为根控制器（不走 SceneDelegate）
        let window = UIWindow(frame: UIScreen.main.bounds)
        window.rootViewController = iOSViewController()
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


