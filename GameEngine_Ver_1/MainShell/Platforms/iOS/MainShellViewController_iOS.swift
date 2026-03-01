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

    private var gameRuntime: EngineRuntime?
    private var editorRuntime: EngineRuntime?
    private var coordinator: AppCoordinator!
    private var loop: EngineLoop!

    private var gameFeedBackend: IOSPresentationFeedBackend?
    private var gameControlBackend: IOSPresentationControlBackend?

    private var editorFeedBackend: IOSPresentationFeedBackend?
    private var editorControlBackend: IOSPresentationControlBackend?

    /// Leaving policy used by the quick-tap toggle action.
    /// Long-press menu can change this policy (and also triggers a switch immediately).
    private var selectedLeavingPolicy: RuntimeExitPolicy = .pause

    private let modeButton: UIButton = {
        let b = UIButton(type: .system)
        b.setTitle("Editor", for: .normal)
        b.titleLabel?.font = .systemFont(ofSize: 13, weight: .semibold)
        b.backgroundColor = UIColor.black.withAlphaComponent(0.35)
        b.setTitleColor(.white, for: .normal)
        b.layer.cornerRadius = 10
        b.layer.masksToBounds = true
        b.contentEdgeInsets = UIEdgeInsets(top: 8, left: 10, bottom: 8, right: 10)
        b.accessibilityLabel = "Toggle Game/Editor"
        return b
    }()

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    override func loadView() {
        let root = UIView(frame: .zero)
        root.backgroundColor = .white
        root.addSubview(mtkView)
        root.addSubview(modeButton)

        mtkView.translatesAutoresizingMaskIntoConstraints = false
        modeButton.translatesAutoresizingMaskIntoConstraints = false

        NSLayoutConstraint.activate([
            mtkView.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            mtkView.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            mtkView.topAnchor.constraint(equalTo: root.topAnchor),
            mtkView.bottomAnchor.constraint(equalTo: root.bottomAnchor),

            modeButton.topAnchor.constraint(equalTo: root.safeAreaLayoutGuide.topAnchor, constant: 10),
            modeButton.trailingAnchor.constraint(equalTo: root.safeAreaLayoutGuide.trailingAnchor, constant: -10),
        ])

        view = root
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        modeButton.addTarget(self, action: #selector(onToggleMode), for: .touchUpInside)
        if #available(iOS 13.0, *) {
            modeButton.addInteraction(UIContextMenuInteraction(delegate: self))
        }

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

        guard let initialGame = ensureGameRuntime() else {
            fatalError("Failed to create initial Game runtime")
        }

        mtkView.ingress = initialGame.inputIngress

        coordinator = AppCoordinator(gameRuntime: initialGame)
        coordinator.makeGameRuntime = { [weak self] in
            guard let self else { return nil }
            return self.ensureGameRuntime()
        }
        coordinator.makeEditorRuntime = { [weak self] in
            guard let self else { return nil }
            if let existing = self.editorRuntime { return existing }

            let rt = EngineRuntime(
                mtkView: self.mtkView,
                viewportPolicy: .singleFullScreen(.fitNoCrop),
                game: EditorStubGameInstance(),
                makePresentationFeed: { [weak self] store, events in
                    let feed = IOSPresentationFeedBackend(store: store, events: events)
                    self?.editorFeedBackend = feed
                    return feed
                },
                makePresentationControl: { [weak self] _events in
                    let ctrl = IOSPresentationControlBackend()
                    self?.editorControlBackend = ctrl
                    return ctrl
                }
            )
            self.editorRuntime = rt
            return rt
        }

        loop = EngineLoop(driver: coordinator)
        mtkView.delegate = loop
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)

        bindPlatformBackendsForActiveMode()

#if os(iOS)
        let lock: PresentationSystem.OrientationLock =
            IOSOrientationPolicy.forceLandscapeOnLaunch ? .landscapeOnly : .unlock
        gameRuntime?.presentation.enqueueOrientationLock(lock)
        gameRuntime?.presentation.flushControlCommands()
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
        coordinator.onAppDidBecomeActive()
    }

    @objc private func onAppWillResignActive() {
        coordinator.onAppWillResignActive()
    }

    @objc private func onToggleMode() {
        toggleMode(leavingPolicy: selectedLeavingPolicy)
    }

    private func updateModeButtonTitle() {
        // Title indicates the NEXT mode (action), not the current mode.
        let title = (coordinator.activeMode == .game) ? "Editor" : "Game"
        modeButton.setTitle(title, for: .normal)
    }

    private func toggleMode(leavingPolicy: RuntimeExitPolicy) {
        let leavingMode = coordinator.activeMode
        let next: AppMode = (coordinator.activeMode == .game) ? .editor : .game
        coordinator.switchMode(to: next, leavingPolicy: leavingPolicy)

        // If terminating the leaving mode, drop strong references in the shell so resources can be released.
        if leavingPolicy == .terminate {
            switch leavingMode {
            case .game:
                terminateGameRuntime()
            case .editor:
                terminateEditorRuntime()
            }
        }

        bindPlatformBackendsForActiveMode()
        updateModeButtonTitle()
    }

    private func bindPlatformBackendsForActiveMode() {
        let scene = view.window?.windowScene
        let rootVC: UIViewController = self

        switch coordinator.activeMode {
        case .game:
            guard let rt = ensureGameRuntime() else { return }
            mtkView.ingress = rt.inputIngress
            gameFeedBackend?.bind(view: view, scene: scene)
            gameControlBackend?.bind(scene: scene, rootViewController: rootVC)
        case .editor:
            // Ensure Editor runtime exists before binding.
            _ = coordinator.makeEditorRuntime?()
            if let rt = editorRuntime {
                mtkView.ingress = rt.inputIngress
            }
            editorFeedBackend?.bind(view: view, scene: scene)
            editorControlBackend?.bind(scene: scene, rootViewController: rootVC)
        }
    }

    private func ensureGameRuntime() -> EngineRuntime? {
        if let existing = gameRuntime { return existing }
        let rt = EngineRuntime(
            mtkView: mtkView,
            viewportPolicy: .singleFullScreen(.fitNoCrop),
            game: Nier2BGameInstance(),
            makePresentationFeed: { [weak self] store, events in
                let feed = IOSPresentationFeedBackend(store: store, events: events)
                self?.gameFeedBackend = feed
                return feed
            },
            makePresentationControl: { [weak self] _events in
                let ctrl = IOSPresentationControlBackend()
                self?.gameControlBackend = ctrl
                return ctrl
            }
        )
        gameRuntime = rt
        return rt
    }

    private func terminateGameRuntime() {
        gameFeedBackend?.unbind()
        gameControlBackend?.bind(scene: nil, rootViewController: nil)
        gameFeedBackend = nil
        gameControlBackend = nil
        gameRuntime = nil
    }

    private func terminateEditorRuntime() {
        editorFeedBackend?.unbind()
        editorControlBackend?.bind(scene: nil, rootViewController: nil)
        editorFeedBackend = nil
        editorControlBackend = nil
        editorRuntime = nil
    }
}

@available(iOS 13.0, *)
extension MainShellViewController_iOS: UIContextMenuInteractionDelegate {
    func contextMenuInteraction(
        _ interaction: UIContextMenuInteraction,
        configurationForMenuAtLocation location: CGPoint
    ) -> UIContextMenuConfiguration? {
        _ = interaction
        _ = location

        // Long-press menu: choose leaving policy + perform the switch immediately.
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
            guard let self else { return UIMenu(title: "", children: []) }

            let nextName = (self.coordinator.activeMode == .game) ? "Editor" : "Game"

            func makeAction(_ title: String, policy: RuntimeExitPolicy) -> UIAction {
                UIAction(title: title) { [weak self] _ in
                    guard let self else { return }
                    self.selectedLeavingPolicy = policy
                    self.toggleMode(leavingPolicy: policy)
                }
            }

            return UIMenu(
                title: "Switch to \(nextName) (leaving policy)",
                children: [
                    makeAction("Pause", policy: .pause),
                    makeAction("Background continue", policy: .backgroundContinue),
                    makeAction("Terminate", policy: .terminate),
                ]
            )
        }
    }
}
#endif

