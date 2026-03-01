#if os(iOS) || os(visionOS)
import UIKit

/// MainShellApp (UIKit) entrypoint.
///
/// Requirements:
/// - No SwiftUI.
/// - Treat Game/Editor like two apps under one shell.
@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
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
        _ = application
        _ = launchOptions

#if os(iOS)
        let initialLock: PresentationSystem.OrientationLock =
            IOSOrientationPolicy.forceLandscapeOnLaunch ? .landscapeOnly : .unlock
        IOSOrientationPolicy.apply(lock: initialLock)
#endif

        let window = UIWindow(frame: UIScreen.main.bounds)
        window.rootViewController = MainShellViewController_iOS()
        window.backgroundColor = .white
        window.makeKeyAndVisible()
        self.window = window
        return true
    }
}
#endif

