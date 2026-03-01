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

    private var gameRuntime: EngineRuntime?
    private var editorRuntime: EngineRuntime?
    private var coordinator: AppCoordinator!
    private var loop: EngineLoop!

    private var gameFeedBackend: MacPresentationFeedBackend?
    private var gameControlBackend: MacPresentationControlBackend?

    private var editorFeedBackend: MacPresentationFeedBackend?
    private var editorControlBackend: MacPresentationControlBackend?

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
        preferredContentSize = NSSize(width: 960, height: 540)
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
                    let feed = MacPresentationFeedBackend(store: store, events: events)
                    self?.editorFeedBackend = feed
                    return feed
                },
                makePresentationControl: { [weak self] _events in
                    let ctrl = MacPresentationControlBackend()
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
        coordinator.switchMode(to: next, leavingPolicy: leavingPolicy)

        if leavingPolicy == .terminate {
            switch leavingMode {
            case .game:
                terminateGameRuntime()
            case .editor:
                terminateEditorRuntime()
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
            guard let rt = ensureGameRuntime() else { return }
            mtkView.ingress = rt.inputIngress
            gameFeedBackend?.bind(view: view, window: window)
            gameControlBackend?.bind(window: window, view: view)
        case .editor:
            _ = coordinator.makeEditorRuntime?()
            if let rt = editorRuntime {
                mtkView.ingress = rt.inputIngress
            }
            editorFeedBackend?.bind(view: view, window: window)
            editorControlBackend?.bind(window: window, view: view)
        }
    }

    private func ensureGameRuntime() -> EngineRuntime? {
        if let existing = gameRuntime { return existing }
        let rt = EngineRuntime(
            mtkView: mtkView,
            viewportPolicy: .singleFullScreen(.fitNoCrop),
            game: Nier2BGameInstance(),
            makePresentationFeed: { [weak self] store, events in
                let feed = MacPresentationFeedBackend(store: store, events: events)
                self?.gameFeedBackend = feed
                return feed
            },
            makePresentationControl: { [weak self] _events in
                let ctrl = MacPresentationControlBackend()
                self?.gameControlBackend = ctrl
                return ctrl
            }
        )
        gameRuntime = rt
        return rt
    }

    private func terminateGameRuntime() {
        gameFeedBackend?.unbind()
        gameControlBackend?.bind(window: nil, view: nil)
        gameFeedBackend = nil
        gameControlBackend = nil
        gameRuntime = nil
    }

    private func terminateEditorRuntime() {
        editorFeedBackend?.unbind()
        editorControlBackend?.bind(window: nil, view: nil)
        editorFeedBackend = nil
        editorControlBackend = nil
        editorRuntime = nil
    }
}
#endif

