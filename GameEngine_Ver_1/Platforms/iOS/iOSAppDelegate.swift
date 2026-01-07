//
//  AppDelegate.swift
//  GameEngine_Ver_1
//
//  iOS / iPadOS / visionOS 入口：
//  - SwiftUI App 生命周期（@main struct ...: App）
//  - 在 WindowGroup 中用 UIViewControllerRepresentable 承载 iOSViewController
//  - 同文件保留 Legacy UIKit AppDelegate 入口实现（不再作为 @main）
//
//  Created by Shaun on 2026/1/7.
//

#if os(iOS) || os(visionOS)
import UIKit
import SwiftUI

// @main
struct GameEngine_iOSApp: App {
    // @UIApplicationDelegateAdaptor(AppDelegate.self) var delegate
    var body: some Scene {
        WindowGroup {
            // delegate.window
            iOSViewControllerSwiftUIHost().ignoresSafeArea()
        }
    }
}

@main
// Legacy UIKit 入口：保留原实现，但不再作为 @main（SwiftUI-way 入口已在上方启用）
final class AppDelegate: UIResponder, UIApplicationDelegate {
// final class AppDelegate: NSObject, UIApplicationDelegate {
    // App-based lifecycle：由 AppDelegate 持有窗口（当禁用 Scene Manifest 时生效）
    var window: UIWindow?

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        // 直接使用 iOSContentView.swift 里的 iOSViewController 作为根控制器（不走 SceneDelegate）
        let window = UIWindow(frame: UIScreen.main.bounds)
        // window.rootViewController = iOSViewController()
        window.rootViewController = UINavigationController(rootViewController: iOSViewController())
        // 不设置背景色，甚至不会触发-[UIApplication sendEvent:]
        // window.backgroundColor = .systemBackground
        // window.backgroundColor = .red
        window.backgroundColor = .white
        window.makeKeyAndVisible()
        self.window = window

        debugPrintWindowState(tag: "didFinishLaunching")
        return true
    }

    func applicationDidBecomeActive(_ application: UIApplication) {
        debugPrintWindowState(tag: "didBecomeActive")
    }

    private func debugPrintWindowState(tag: String) {
        let keyWindow = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap { $0.windows }
            .first { $0.isKeyWindow }

        print("[AppDelegate][\(tag)] self.window?.isKeyWindow=\(String(describing: self.window?.isKeyWindow))")
        print("[AppDelegate][\(tag)] self.window?.windowScene=\(String(describing: self.window?.windowScene))")
        print("[AppDelegate][\(tag)] UIApplication keyWindow=\(String(describing: keyWindow))")
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        print("AppDelegate touchBegan")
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

private struct iOSViewControllerSwiftUIHost: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> iOSViewController {
        iOSViewController()
    }

    func updateUIViewController(_ uiViewController: iOSViewController, context: Context) {
        // UIKit 控制器自身维护状态；SwiftUI 侧不做增量更新即可
    }
}
#endif


