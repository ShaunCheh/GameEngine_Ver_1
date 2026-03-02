#if canImport(UIKit) && !os(watchOS)
import UIKit
import MetalKit

/// MainShell root controller for iOS/visionOS.
///
/// Owns:
/// - MTKView
/// - Game engine instance (currently EngineRuntimeShellEngine + Nier2BGameInstance)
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

    private let splitView = EditorSplitContainerView_iOS()

    private var gameEngine: EngineRuntimeShellEngine?
    private var editorEngine: MotionEditorEngine?
    private var editorPanel: MotionEditorGizmoPanelView_iOS?
    private var coordinator: AppCoordinator!
    private var loop: EngineLoop!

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
        root.addSubview(splitView)
        root.addSubview(modeButton)

        splitView.translatesAutoresizingMaskIntoConstraints = false
        modeButton.translatesAutoresizingMaskIntoConstraints = false

        // Metal view is hosted inside the split container.
        splitView.metalHostView.addSubview(mtkView)
        mtkView.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            mtkView.leadingAnchor.constraint(equalTo: splitView.metalHostView.leadingAnchor),
            mtkView.trailingAnchor.constraint(equalTo: splitView.metalHostView.trailingAnchor),
            mtkView.topAnchor.constraint(equalTo: splitView.metalHostView.topAnchor),
            mtkView.bottomAnchor.constraint(equalTo: splitView.metalHostView.bottomAnchor),
        ])

        NSLayoutConstraint.activate([
            splitView.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            splitView.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            splitView.topAnchor.constraint(equalTo: root.topAnchor),
            splitView.bottomAnchor.constraint(equalTo: root.bottomAnchor),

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

        guard let initialGame = ensureGameEngine() else {
            fatalError("Failed to create initial Game engine")
        }

        mtkView.ingress = initialGame.inputIngress

        coordinator = AppCoordinator(gameEngine: initialGame)
        coordinator.makeGameEngine = { [weak self] in
            guard let self else { return nil }
            return self.ensureGameEngine()
        }
        coordinator.makeEditorEngine = { [weak self] in
            guard let self else { return nil }
            return self.ensureEditorEngine()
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
        gameEngine?.requestOrientationLock(lock)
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

        // Unbind leaving engine first to avoid stale platform delegates/state.
        switch leavingMode {
        case .game:
            gameEngine?.unbind()
        case .editor:
            editorEngine?.unbind()
        }

        coordinator.switchMode(to: next, leavingPolicy: leavingPolicy)

        // If terminating the leaving mode, drop strong references in the shell so resources can be released.
        if leavingPolicy == .terminate {
            switch leavingMode {
            case .game:
                terminateGameEngine()
            case .editor:
                terminateEditorEngine()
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
            guard let eng = ensureGameEngine() else { return }
            mtkView.ingress = eng.inputIngress
            splitView.setPanelVisible(false, animated: true)
            // Bind presentation sampling to the actual render surface view (mtkView),
            // not the full root view, so drawableSize and viewport layout track split resizing.
            eng.bind(view: mtkView, scene: scene, rootViewController: rootVC)
        case .editor:
            guard let eng = ensureEditorEngine() else { return }
            mtkView.ingress = eng.inputIngress
            // Show panel as a sibling view in the split container (not overlay on Metal).
            splitView.setPanelVisible(true, animated: true)
            if editorPanel == nil {
                editorPanel = MotionEditorGizmoPanelView_iOS(tools: eng.tools)
            }
            splitView.setPanelContentView(editorPanel)
            // Bind presentation sampling to the actual render surface view (mtkView),
            // not the full root view, so drawableSize and viewport layout track split resizing.
            eng.bind(view: mtkView, scene: scene, rootViewController: rootVC)
        }
    }

    private func ensureGameEngine() -> EngineRuntimeShellEngine? {
        if let existing = gameEngine { return existing }
        let eng = EngineRuntimeShellEngine(
            mtkView: mtkView,
            viewportPolicy: .singleFullScreen(.fitNoCrop),
            game: Nier2BGameInstance()
        )
        gameEngine = eng
        return eng
    }

    private func ensureEditorEngine() -> MotionEditorEngine? {
        if let existing = editorEngine { return existing }
        let eng = MotionEditorEngine(
            mtkView: mtkView,
            viewportPolicy: .singleFullScreen(.fitNoCrop),
            runtime: MotionEditorPhase1Runtime()
        )
        editorEngine = eng
        return eng
    }

    private func terminateGameEngine() {
        gameEngine?.unbind()
        gameEngine = nil
    }

    private func terminateEditorEngine() {
        editorEngine?.unbind()
        editorEngine = nil
        editorPanel = nil
        splitView.setPanelContentView(nil)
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

