//
//  SceneDelegate.swift
//  GameEngine_Ver_1
//
//  iOS / iPadOS / visionOS：
//  - 在 scene 生命周期中创建 UIWindow
//  - 设置 RootViewController 为窗口根控制器（不依赖 SwiftUI）
//
//  Created by Shaun on 2026/1/7.
//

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


