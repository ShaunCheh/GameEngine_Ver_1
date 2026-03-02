#if os(iOS)
import UIKit

/// iOS-only orientation policy (platform layer).
///
/// Intent:
/// - Keep orientation decisions OUT of engine/game logic.
/// - Engine expresses desired `PresentationSystem.OrientationLock`.
/// - Platform maps that to a UIKit orientation mask, persists boot preference, and triggers rotation.
enum IOSOrientationPolicy {
    static let userDefaultsKeyForceLandscapeOnLaunch = "GameEngine_Ver_1.forceLandscapeOnLaunch"

    /// Persistent boot preference: whether we force landscape when the app enters the game.
    ///
    /// Default: true (typical game behavior).
    static var forceLandscapeOnLaunch: Bool {
        get {
            (UserDefaults.standard.object(forKey: userDefaultsKeyForceLandscapeOnLaunch) as? Bool) ?? true
        }
        set {
            UserDefaults.standard.set(newValue, forKey: userDefaultsKeyForceLandscapeOnLaunch)
        }
    }

    /// Current app-wide supported orientation mask (dynamic).
    ///
    /// Used by AppDelegate `supportedInterfaceOrientationsFor`.
    static var supportedMask: UIInterfaceOrientationMask = .allButUpsideDown

    static func mask(for lock: PresentationSystem.OrientationLock) -> UIInterfaceOrientationMask {
        switch lock {
        case .unlock:
            // Safe default: allow portrait + both landscapes; exclude upside-down unless explicitly needed.
            // (Info.plist for iPhone also typically excludes upside-down.)
            if UIDevice.current.userInterfaceIdiom == .pad {
                return .all
            }
            return .allButUpsideDown
        case .portraitOnly:
            return .portrait
        case .landscapeOnly:
            return .landscape
        }
    }

    static func apply(lock: PresentationSystem.OrientationLock) {
        supportedMask = mask(for: lock)
    }
}
#endif

