#if canImport(UIKit) && !os(watchOS)
import UIKit
#if canImport(MetalKit)
import MetalKit
#endif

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

        let screenScale = max(1.0, view.window?.screen.scale ?? UIScreen.main.scale)
        let safe = view.safeAreaInsets

        // Important: During app launch / background->foreground transitions, `view.bounds` can be 0
        // or temporarily report a pre-rotation size. For Metal rendering, the most reliable ground
        // truth is the drawable size (pixels).
        let pixelSize: CGSize? = {
#if canImport(MetalKit)
            if let mtk = view as? MTKView {
                let ds = mtk.drawableSize
                if ds.width > 1, ds.height > 1 { return ds }
            }
#endif
            let b = view.bounds.size
            let px = CGSize(width: b.width * screenScale, height: b.height * screenScale)
            if px.width > 1, px.height > 1 { return px }
            return nil
        }()
        guard let pixelSize else { return }

        // Derive an effective scale that matches the actual drawable size.
        //
        // Why:
        // - Touch locations arrive in VIEW logical coordinates (points).
        // - Engine input/UI/picking consumes pixel coordinates (px) by multiplying by `display.scale`.
        // - On some iPadOS setups, `MTKView.drawableSize` may not match `bounds * screenScale` if
        //   contentScaleFactor/contentsScale is not what we expect, causing click/pick offsets.
        let effectiveScale: CGFloat = {
            let b = view.bounds.size
            if b.width > 1, b.height > 1 {
                let sx = pixelSize.width / b.width
                let sy = pixelSize.height / b.height
                if sx.isFinite, sy.isFinite, sx > 0.25, sy > 0.25 {
                    // Use an average; this should be stable even if one axis is slightly off due to rounding.
                    return max(1.0, (sx + sy) * 0.5)
                }
            }
            return max(1.0, view.contentScaleFactor)
        }()

#if DEBUG
        // Purpose: iPadOS 点击/拾取错位定位
        // - 重点观察：screenScale vs effectiveScale，以及 drawableSize 是否等于 bounds*effectiveScale
        if let mtk = view as? MTKView {
            let b = view.bounds.size
            if b.width > 1, b.height > 1 {
                let sx = pixelSize.width / b.width
                let sy = pixelSize.height / b.height
                let ds = mtk.drawableSize
                if abs(sx - screenScale) > 0.01 || abs(sy - screenScale) > 0.01 {
                    print("[Presentation.iOS] scaleMismatch screen=\(screenScale) effective=\(effectiveScale) bounds=\(b) drawableSize=\(ds) sx=\(sx) sy=\(sy) contentScaleFactor=\(view.contentScaleFactor)")
                }
            }
        }
#endif

        let logical = CGSize(width: pixelSize.width / effectiveScale, height: pixelSize.height / effectiveScale)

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
            scale: effectiveScale,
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
    private weak var rootViewController: UIViewController?

    func bind(scene: UIWindowScene?, rootViewController: UIViewController?) {
        self.scene = scene
        self.rootViewController = rootViewController
    }

    func requestOrientationLock(_ lock: PresentationSystem.OrientationLock) -> PresentationSystem.RequestResult {
#if os(iOS)
        let mask = IOSOrientationPolicy.mask(for: lock)
        IOSOrientationPolicy.supportedMask = mask

        let targetScene: UIWindowScene? = {
            if let scene { return scene }
            let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            return scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first
        }()

        if #available(iOS 16.0, *), let targetScene {
            let prefs = UIWindowScene.GeometryPreferences.iOS(interfaceOrientations: mask)
            targetScene.requestGeometryUpdate(prefs) { error in
                print("requestGeometryUpdate failed: \(error)")
            }
        }

        if #available(iOS 16.0, *) {
            rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
        }
        UIViewController.attemptRotationToDeviceOrientation()
        return .ok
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
