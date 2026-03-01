#if canImport(UIKit) && !os(watchOS)
import UIKit
import MetalKit

/// MainShell root controller for iOS/visionOS.
///
/// Owns:
/// - MTKView
/// - GameEngine runtime (currently EngineRuntime + Nier2BGameInstance)
/// - AppCoordinator (for future mode switching)
final class MainShellViewController_iOS: UIViewController {
    private let mtkView: iOSMTKContentView = {
        let v = iOSMTKContentView(frame: .zero, device: MTLCreateSystemDefaultDevice())
        v.isUserInteractionEnabled = true
        v.clearColor = .init(red: 0.95, green: 0.96, blue: 0.98, alpha: 1.0)
        v.backgroundColor = .white
        v.isPaused = false
        v.enableSetNeedsDisplay = false
        return v
    }()

    private var runtime: EngineRuntime!
    private var coordinator: AppCoordinator!
    private var loop: EngineLoop!

    private var feedBackend: IOSPresentationFeedBackend!
    private var controlBackend: IOSPresentationControlBackend!

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    override func loadView() {
        view = mtkView
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(onAppDidBecomeActive),
            name: UIApplication.didBecomeActiveNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(onAppWillResignActive),
            name: UIApplication.willResignActiveNotification,
            object: nil
        )

        runtime = EngineRuntime(
            mtkView: mtkView,
            viewportPolicy: .singleFullScreen(.fitNoCrop),
            game: Nier2BGameInstance(),
            makePresentationFeed: { [weak self] store, events in
                let feed = IOSPresentationFeedBackend(store: store, events: events)
                self?.feedBackend = feed
                return feed
            },
            makePresentationControl: { [weak self] _events in
                let ctrl = IOSPresentationControlBackend()
                self?.controlBackend = ctrl
                return ctrl
            }
        )

        mtkView.ingress = runtime.inputIngress

        coordinator = AppCoordinator(gameRuntime: runtime)
        loop = EngineLoop(driver: coordinator)
        mtkView.delegate = loop
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)

        feedBackend.bind(view: view, scene: view.window?.windowScene)
        controlBackend.bind(scene: view.window?.windowScene, rootViewController: self)

#if os(iOS)
        let lock: PresentationSystem.OrientationLock =
            IOSOrientationPolicy.forceLandscapeOnLaunch ? .landscapeOnly : .unlock
        runtime.presentation.enqueueOrientationLock(lock)
        runtime.presentation.flushControlCommands()
#endif

        coordinator.refreshPresentationSample()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        coordinator.refreshPresentationSample()
    }

    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        coordinator.refreshPresentationSample()
    }

    override func viewWillTransition(to size: CGSize, with coordinator: UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)
        coordinator.animate(alongsideTransition: nil) { [weak self] _ in
            self?.coordinator.refreshPresentationSample()
        }
    }

    @objc private func onAppDidBecomeActive() {
        coordinator.refreshPresentationSample()
    }

    @objc private func onAppWillResignActive() {
        coordinator.onFocusLost()
    }
}
#endif

