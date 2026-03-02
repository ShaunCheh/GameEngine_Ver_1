#if os(iOS)
import Foundation

/// iOS-only persistent layout policy for on-screen virtual controls.
enum IOSVirtualControlsLayoutPolicy {
    static let userDefaultsKeyLayoutV1 = "GameEngine_Ver_1.virtualControlsLayout.v1"

    private static var cached: VirtualControlsLayout? = nil

    static var layout: VirtualControlsLayout {
        get {
            if let cached { return cached }
            if let data = UserDefaults.standard.data(forKey: userDefaultsKeyLayoutV1),
               let decoded = try? JSONDecoder().decode(VirtualControlsLayout.self, from: data) {
                cached = decoded
                return decoded
            }
            let def = VirtualControlsLayout.default()
            cached = def
            return def
        }
        set {
            cached = newValue
            if let data = try? JSONEncoder().encode(newValue) {
                UserDefaults.standard.set(data, forKey: userDefaultsKeyLayoutV1)
            }
        }
    }

    static func resetToDefault() {
        layout = VirtualControlsLayout.default()
    }
}
#endif

