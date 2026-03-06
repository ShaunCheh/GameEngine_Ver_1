#if os(macOS)
import AppKit
import MetalKit

/// MainShell root controller for macOS.
///
/// Owns:
/// - MTKView
/// - Game engine instance (currently EngineRuntimeShellEngine + Nier2BGameInstance)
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

    private var gameEngine: EngineRuntimeShellEngine?
    private var editorEngine: MotionEditorEngine?
    private var coordinator: AppCoordinator!
    private var loop: EngineLoop!

    /// Leaving policy used by the quick-click toggle action.
    /// Long-press / right-click menu can invoke a specific policy (and updates this selection).
    private var selectedLeavingPolicy: RuntimeExitPolicy = .pause

    private let modeButton: NSButton = {
        let b = NSButton(title: "Editor", target: nil, action: nil)
        b.bezelStyle = .rounded
        b.controlSize = .small
        b.font = NSFont.systemFont(ofSize: 12, weight: .semibold)
        b.wantsLayer = true
        b.layer?.cornerRadius = 8
        return b
    }()

    private var focusObservers: [NSObjectProtocol] = []

    override func loadView() {
        let root = NSView(frame: mtkView.frame)
        root.wantsLayer = true
        root.addSubview(mtkView)
        root.addSubview(modeButton)

        mtkView.translatesAutoresizingMaskIntoConstraints = false
        modeButton.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            mtkView.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            mtkView.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            mtkView.topAnchor.constraint(equalTo: root.topAnchor),
            mtkView.bottomAnchor.constraint(equalTo: root.bottomAnchor),

            modeButton.topAnchor.constraint(equalTo: root.topAnchor, constant: 10),
            modeButton.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -10),
        ])

        view = root
        // Do not set `preferredContentSize` here:
        // - It can participate in content-based sizing and accidentally lock the window size on macOS.
        // - The AppDelegate sets an initial window content size; after that the user should be able to resize freely.
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        modeButton.target = self
        modeButton.action = #selector(onToggleMode)

        // Long-press menu (macOS): press-and-hold on the floating button.
        let press = NSPressGestureRecognizer(target: self, action: #selector(onModeButtonPressOrRightClick(_:)))
        press.minimumPressDuration = 0.35
        modeButton.addGestureRecognizer(press)

        // Right-click menu on the floating button.
        let rightClick = NSClickGestureRecognizer(target: self, action: #selector(onModeButtonPressOrRightClick(_:)))
        rightClick.buttonMask = 0x2 // right mouse
        modeButton.addGestureRecognizer(rightClick)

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

    override func viewDidAppear() {
        super.viewDidAppear()
        installFocusObserversIfNeeded()

        if let window = view.window {
            bindPlatformBackendsForActiveMode(window: window)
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
            forName: NSWindow.didBecomeKeyNotification,
            object: window,
            queue: .main
        ) { [weak self] _ in
            self?.coordinator.onAppDidBecomeActive()
        })

        focusObservers.append(NotificationCenter.default.addObserver(
            forName: NSWindow.didResignKeyNotification,
            object: window,
            queue: .main
        ) { [weak self] _ in
            self?.coordinator.onAppWillResignActive()
        })
    }

    private func uninstallFocusObservers() {
        for o in focusObservers {
            NotificationCenter.default.removeObserver(o)
        }
        focusObservers.removeAll()
    }

    @objc private func onToggleMode() {
        toggleMode(leavingPolicy: selectedLeavingPolicy)
    }

    private func updateModeButtonTitle() {
        modeButton.title = (coordinator.activeMode == .game) ? "Editor" : "Game"
    }

    private func toggleMode(leavingPolicy: RuntimeExitPolicy) {
        let leavingMode = coordinator.activeMode
        let next: AppMode = (coordinator.activeMode == .game) ? .editor : .game

        // Unbind leaving engine first to avoid NSWindow.delegate contention and stale platform state.
        switch leavingMode {
        case .game:
            gameEngine?.unbind()
        case .editor:
            editorEngine?.unbind()
        }

        coordinator.switchMode(to: next, leavingPolicy: leavingPolicy)

        if leavingPolicy == .terminate {
            switch leavingMode {
            case .game:
                terminateGameEngine()
            case .editor:
                terminateEditorEngine()
            }
        }

        if let window = view.window {
            bindPlatformBackendsForActiveMode(window: window)
        }
        updateModeButtonTitle()
    }

    @objc private func onModeButtonPressOrRightClick(_ g: NSGestureRecognizer) {
        // Only show menu when gesture is recognized (avoid repeated popups while pressing).
        if let press = g as? NSPressGestureRecognizer, press.state != .began { return }

        let nextName = (coordinator.activeMode == .game) ? "Editor" : "Game"
        let menu = NSMenu(title: "SwitchMenu")

        func addItem(_ title: String, policy: RuntimeExitPolicy) {
            let item = NSMenuItem(title: title, action: #selector(onSelectLeavingPolicyAndSwitch(_:)), keyEquivalent: "")
            item.target = self
            switch policy {
            case .pause: item.tag = 0
            case .backgroundContinue: item.tag = 1
            case .terminate: item.tag = 2
            }
            menu.addItem(item)
        }

        addItem("Switch to \(nextName) (pause)", policy: .pause)
        addItem("Switch to \(nextName) (background continue)", policy: .backgroundContinue)
        addItem("Switch to \(nextName) (terminate)", policy: .terminate)

        let p = g.location(in: view)
        menu.popUp(positioning: nil, at: p, in: view)
    }

    @objc private func onSelectLeavingPolicyAndSwitch(_ sender: NSMenuItem) {
        let policy: RuntimeExitPolicy = {
            switch sender.tag {
            case 1: return .backgroundContinue
            case 2: return .terminate
            default: return .pause
            }
        }()
        selectedLeavingPolicy = policy
        toggleMode(leavingPolicy: policy)
    }

    private func bindPlatformBackendsForActiveMode(window: NSWindow) {
        switch coordinator.activeMode {
        case .game:
            guard let eng = ensureGameEngine() else { return }
            mtkView.ingress = eng.inputIngress
            eng.bind(view: view, window: window)
        case .editor:
            guard let eng = ensureEditorEngine() else { return }
            mtkView.ingress = eng.inputIngress
            eng.bind(view: view, window: window)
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
    }
}
#endif

