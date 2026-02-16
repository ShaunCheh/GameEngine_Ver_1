#if canImport(UIKit) && !os(watchOS)
import UIKit

final class IOSPresentationFeedBackend: PresentationSystem.PresentationFeedPort {
    private let store: PresentationSystem.LatestDisplayStateStore
    private let events: EventBus

    private weak var view: UIView?
    private weak var scene: UIWindowScene?

    init(store: PresentationSystem.LatestDisplayStateStore, events: EventBus) {
        self.store = store
        self.events = events
    }

    func bind(view: UIView, scene: UIWindowScene?) {
        self.view = view
        self.scene = scene
        refreshSample()
    }

    func refreshSample() {
        guard let view else { return }

        let logical = view.bounds.size
        let scale = view.window?.screen.scale ?? UIScreen.main.scale
        let safe = view.safeAreaInsets

        let orientation: PresentationSystem.Orientation2D = {
#if os(iOS)
            let ws = view.window?.windowScene ?? scene
            switch ws?.interfaceOrientation {
            case .some(.portrait), .some(.portraitUpsideDown):
                return .portrait
            case .some(.landscapeLeft), .some(.landscapeRight):
                return .landscape
            default:
                return .unknown
            }
#else
            return .unknown
#endif
        }()

        store.write(.init(
            windowLogicalSize: logical,
            scale: scale,
            safeAreaInsets: .init(top: safe.top, left: safe.left, bottom: safe.bottom, right: safe.right),
            orientation: orientation
        ))
        events.publish(PresentationSystem.PresentationDirty())
    }

    func unbind() {
        view = nil
        scene = nil
    }
}

final class IOSPresentationControlBackend: PresentationSystem.PresentationControlPort {
    private weak var scene: UIWindowScene?

    func bind(scene: UIWindowScene?) { self.scene = scene }

    func requestOrientationLock(_ lock: PresentationSystem.OrientationLock) -> PresentationSystem.RequestResult {
#if os(iOS)
        guard let scene else { return .failed("No UIWindowScene bound") }

        if #available(iOS 16.0, *) {
            let mask: UIInterfaceOrientationMask = {
                switch lock {
                case .unlock:
                    return .all
                case .portraitOnly:
                    return .portrait
                case .landscapeOnly:
                    return .landscape
                }
            }()

            let prefs = UIWindowScene.GeometryPreferences.iOS(interfaceOrientations: mask)
            scene.requestGeometryUpdate(prefs) { error in
                print("requestGeometryUpdate failed: \(error)")
            }
            return .ok
        } else {
            return .unsupported
        }
#else
        return .unsupported
#endif
    }

    func requestWindowLogicalSize(_ size: CGSize) -> PresentationSystem.RequestResult {
        .unsupported
    }

    func requestPointerCapture(_ mode: PresentationSystem.PointerCaptureMode) -> PresentationSystem.RequestResult {
        // iOS does not support system cursor capture in the same way as macOS.
        .unsupported
    }
}
#endif
