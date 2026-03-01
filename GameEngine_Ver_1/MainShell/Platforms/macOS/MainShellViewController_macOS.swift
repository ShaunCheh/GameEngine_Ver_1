#if os(macOS)
import AppKit
import MetalKit

/// MainShell root controller for macOS.
///
/// Owns:
/// - MTKView
/// - GameEngine runtime (currently EngineRuntime + Nier2BGameInstance)
/// - AppCoordinator (for future mode switching)
final class MainShellViewController_macOS: NSViewController {
    private let mtkView: macOSMTKContentView = {
        let v = macOSMTKContentView(
            frame: NSRect(x: 0, y: 0, width: 960, height: 540),
            device: MTLCreateSystemDefaultDevice()
        )
        v.wantsLayer = true
        v.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        v.clearColor = .init(red: 0.95, green: 0.96, blue: 0.98, alpha: 1.0)
        v.isPaused = false
        v.enableSetNeedsDisplay = false
        return v
    }()

    private var runtime: EngineRuntime!
    private var coordinator: AppCoordinator!
    private var loop: EngineLoop!

    private var feedBackend: MacPresentationFeedBackend!
    private var controlBackend: MacPresentationControlBackend!

    private var focusObservers: [NSObjectProtocol] = []

    override func loadView() {
        view = mtkView
        preferredContentSize = NSSize(width: 960, height: 540)
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        runtime = EngineRuntime(
            mtkView: mtkView,
            viewportPolicy: .singleFullScreen(.fitNoCrop),
            game: Nier2BGameInstance(),
            makePresentationFeed: { [weak self] store, events in
                let feed = MacPresentationFeedBackend(store: store, events: events)
                self?.feedBackend = feed
                return feed
            },
            makePresentationControl: { [weak self] _events in
                let ctrl = MacPresentationControlBackend()
                self?.controlBackend = ctrl
                return ctrl
            }
        )

        mtkView.ingress = runtime.inputIngress

        coordinator = AppCoordinator(gameRuntime: runtime)
        loop = EngineLoop(driver: coordinator)
        mtkView.delegate = loop
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        installFocusObserversIfNeeded()

        if let window = view.window {
            feedBackend.bind(view: view, window: window)
            controlBackend.bind(window: window, view: view)
            coordinator.refreshPresentationSample()
        }

        view.window?.makeFirstResponder(view)
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        coordinator.refreshPresentationSample()
    }

    override func viewWillDisappear() {
        super.viewWillDisappear()
        uninstallFocusObservers()
    }

    deinit {
        uninstallFocusObservers()
    }

    private func installFocusObserversIfNeeded() {
        guard focusObservers.isEmpty else { return }
        guard let window = view.window else { return }

        focusObservers.append(NotificationCenter.default.addObserver(
            forName: NSWindow.didResignKeyNotification,
            object: window,
            queue: .main
        ) { [weak self] _ in
            self?.coordinator.onFocusLost()
        })
    }

    private func uninstallFocusObservers() {
        for o in focusObservers {
            NotificationCenter.default.removeObserver(o)
        }
        focusObservers.removeAll()
    }
}
#endif

