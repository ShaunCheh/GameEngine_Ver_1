import Foundation
import MetalKit

#if os(iOS) || os(visionOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

/// MotionEditor engine (host) implementation.
///
/// Responsibilities:
/// - Own platform integration (Presentation feed/control backends, MTKView wiring)
/// - Own core host services (EventBus, PresentationSystem, ViewportSystem, InputSystem, AssetManager, Renderer)
/// - Call the editor runtime to produce a `RenderFrame` each tick
final class MotionEditorEngine: ShellEngine {
    let events = EventBus()

    private let displayStore: PresentationSystem.LatestDisplayStateStore
    private let inputStore: InputSystem.InputAccumulatorStore

    private let presentation: PresentationSystem
    private let viewports: ViewportSystem
    private let input: InputSystem

    private let presentationFeed: PresentationSystem.PresentationFeedPort
    private let presentationControl: PresentationSystem.PresentationControlPort?

    let inputIngress: InputIngressPort?

    private let renderSurface: RenderSurface
    private let assets: AssetManager
    private let renderer: Renderer

    private let toolState = MotionEditorToolState()
    var tools: MotionEditorToolState { toolState }

    private let runtime: MotionEditorRuntime

#if os(iOS) || os(visionOS)
    private let feedBackend: IOSPresentationFeedBackend
    private let controlBackend: IOSPresentationControlBackend
    private var fbxButton: UIButton?
    private var fbxPanel: MotionEditorFbxImportPanelView_iOS?
#elseif os(macOS)
    private let feedBackend: MacPresentationFeedBackend
    private let controlBackend: MacPresentationControlBackend
    private var gizmoPanel: MotionEditorGizmoPanelView_macOS?
    private var fbxButton: NSButton?
    private var fbxPanel: MotionEditorFbxImportPanelView_macOS?
#endif

    init(
        mtkView: MTKView,
        viewportPolicy: ViewportSystem.ViewportPolicy,
        inputSamplingMode: InputSystem.InputSamplingMode = .frameSampled,
        runtime: MotionEditorRuntime
    ) {
        // Configure MTKView features needed for 3D rendering.
        mtkView.depthStencilPixelFormat = .depth32Float
        mtkView.clearDepth = 1.0

        // MSAA (anti-aliasing): must be set before creating pipeline states in Renderer.
        let desiredSampleCount: Int = {
#if os(iOS) || os(tvOS) || os(visionOS)
            return 2
#else
            return 4
#endif
        }()
        if let dev = mtkView.device, dev.supportsTextureSampleCount(desiredSampleCount) {
            mtkView.sampleCount = desiredSampleCount
        } else if let dev = mtkView.device, dev.supportsTextureSampleCount(2) {
            mtkView.sampleCount = 2
        } else {
            mtkView.sampleCount = 1
        }

        let initial = PresentationSystem.DisplayState(
            windowLogicalSize: .zero,
            scale: 1,
            safeAreaInsets: .init(),
            orientation: .unknown
        )

        self.displayStore = PresentationSystem.LatestDisplayStateStore(initial: initial)
        self.inputStore = InputSystem.InputAccumulatorStore()

        self.presentation = PresentationSystem(initial: initial, store: displayStore, events: events)
        self.viewports = ViewportSystem(initialDisplay: initial, policy: viewportPolicy, events: events)
        self.input = InputSystem(store: inputStore, events: events, samplingMode: inputSamplingMode)

        let ingress = InputIngress(store: inputStore, events: events, scaleProvider: { [weak presentation] in
            presentation?.state.scale ?? 1
        })
        self.inputIngress = ingress

#if os(iOS) || os(visionOS)
        let feed = IOSPresentationFeedBackend(store: displayStore, events: events)
        let ctrl = IOSPresentationControlBackend()
        self.feedBackend = feed
        self.controlBackend = ctrl
        self.presentationFeed = feed
        self.presentationControl = ctrl
#elseif os(macOS)
        let feed = MacPresentationFeedBackend(store: displayStore, events: events)
        let ctrl = MacPresentationControlBackend()
        self.feedBackend = feed
        self.controlBackend = ctrl
        self.presentationFeed = feed
        self.presentationControl = ctrl
#else
        self.presentationFeed = MotionEditorNoopPresentationFeed()
        self.presentationControl = nil
#endif

        self.presentation.bindControlPort(presentationControl)

        self.renderSurface = RenderSurface(mtkView: mtkView, events: events)

        guard let dev = mtkView.device else {
            fatalError("MTKView.device must be set before creating AssetManager / Renderer")
        }
        self.assets = AssetManager(device: dev)
        self.renderer = Renderer(mtkView: mtkView, viewports: viewports, assets: self.assets)

        self.runtime = runtime
    }

    // MARK: - ShellEngine

    func tickRenderFrame() {
        events.drain()
        presentation.flushControlCommands()
        input.commitFrame()

        let rawInput = input.current
        let display = presentation.state

        let hostCtx = MotionEditorHostFrameContext(
            display: display,
            viewportLayout: viewports.layout,
            rawInput: rawInput,
            assets: assets,
            tools: toolState,
            requestPointerCapture: { [weak self] mode in
                guard let self else { return }
                self.presentation.enqueuePointerCapture(mode)
                self.presentation.flushControlCommands()
            },
            requestPick: { [weak self] req in
                guard let self else { return }
                self.renderer.requestPick(req)
            },
            takeLatestPickResults: { [weak self] in
                guard let self else { return [] }
                return self.renderer.takeLatestPickResults()
            }
        )

        let frame = runtime.tick(ctx: hostCtx)
        renderer.drawFrame(frame: frame)
    }

    func refreshPresentationSample() {
        presentationFeed.refreshSample()
    }

    func onFocusLost() {
        input.resetAll()
        runtime.onFocusLost()
        // Always release pointer capture when losing focus.
        presentation.enqueuePointerCapture(.free)
        presentation.flushControlCommands()
    }

    func shutdown() {
        unbind()
    }

    func requestOrientationLock(_ lock: PresentationSystem.OrientationLock) {
        presentation.enqueueOrientationLock(lock)
        presentation.flushControlCommands()
    }

#if os(iOS) || os(visionOS)
    func bind(view: UIView, scene: UIWindowScene?, rootViewController: UIViewController?) {
        feedBackend.bind(view: view, scene: scene)
        controlBackend.bind(scene: scene, rootViewController: rootViewController)

        if fbxButton == nil {
            let b = UIButton(type: .system)
            b.setTitle("FBX", for: .normal)
            b.titleLabel?.font = .systemFont(ofSize: 13, weight: .semibold)
            b.backgroundColor = UIColor.tertiarySystemFill
            b.layer.cornerRadius = 12
            b.clipsToBounds = true
            b.translatesAutoresizingMaskIntoConstraints = false
            b.addTarget(self, action: #selector(onFbxButtonTapped_iOS), for: .touchUpInside)
            view.addSubview(b)

            NSLayoutConstraint.activate([
                b.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 12),
                b.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 12),
                b.heightAnchor.constraint(equalToConstant: 36),
                b.widthAnchor.constraint(equalToConstant: 72),
            ])

            fbxButton = b
        }

        if fbxPanel == nil {
            let p = MotionEditorFbxImportPanelView_iOS(tools: tools)
            p.translatesAutoresizingMaskIntoConstraints = false
            p.isHidden = true
            p.onRequestClose = { [weak self] in
                self?.fbxPanel?.isHidden = true
            }
            view.addSubview(p)

            NSLayoutConstraint.activate([
                p.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 12),
                p.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 56),
                p.widthAnchor.constraint(equalToConstant: 360),
                p.bottomAnchor.constraint(lessThanOrEqualTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -12),
            ])

            fbxPanel = p
        }
    }

    func unbind() {
        feedBackend.unbind()
        controlBackend.bind(scene: nil, rootViewController: nil)

        fbxPanel?.removeFromSuperview()
        fbxPanel = nil
        fbxButton?.removeFromSuperview()
        fbxButton = nil
    }

    @objc private func onFbxButtonTapped_iOS() {
        fbxPanel?.isHidden = false
        tools.appendFbxImportLogLine("[UI] tap FBX button")
        tools.enqueue(.fbxImportRunA2_2A)
    }
#elseif os(macOS)
    func bind(view: NSView, window: NSWindow) {
        feedBackend.bind(view: view, window: window)
        controlBackend.bind(window: window, view: view)

        if gizmoPanel == nil {
            let panel = MotionEditorGizmoPanelView_macOS(tools: tools)
            panel.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(panel)
            NSLayoutConstraint.activate([
                panel.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -12),
                panel.topAnchor.constraint(equalTo: view.topAnchor, constant: 56),
                panel.widthAnchor.constraint(equalToConstant: 280),
            ])
            gizmoPanel = panel
        }

        if fbxButton == nil {
            let b = NSButton(title: "FBX", target: self, action: #selector(onFbxButtonTapped_macOS(_:)))
            b.bezelStyle = .texturedRounded
            b.font = NSFont.systemFont(ofSize: 12, weight: .semibold)
            b.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(b)
            NSLayoutConstraint.activate([
                b.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 12),
                b.topAnchor.constraint(equalTo: view.topAnchor, constant: 12),
            ])
            fbxButton = b
        }

        if fbxPanel == nil {
            let p = MotionEditorFbxImportPanelView_macOS(tools: tools)
            p.translatesAutoresizingMaskIntoConstraints = false
            p.isHidden = true
            p.onRequestClose = { [weak self] in
                self?.fbxPanel?.isHidden = true
            }
            view.addSubview(p)
            let minH = p.heightAnchor.constraint(greaterThanOrEqualToConstant: 320)
            // Allow the panel to shrink below its preferred minimum if the window is small,
            // while still preferring a usable height when possible.
            minH.priority = NSLayoutConstraint.Priority.defaultLow

            NSLayoutConstraint.activate([
                p.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 12),
                p.topAnchor.constraint(equalTo: view.topAnchor, constant: 56),
                p.widthAnchor.constraint(equalToConstant: 360),

                // Keep the panel bottom pinned so it tracks window height changes immediately.
                p.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -12),
                minH,
            ])
            fbxPanel = p
        }
    }

    func unbind() {
        feedBackend.unbind()
        controlBackend.bind(window: nil, view: nil)

        gizmoPanel?.removeFromSuperview()
        gizmoPanel = nil

        fbxPanel?.removeFromSuperview()
        fbxPanel = nil
        fbxButton?.removeFromSuperview()
        fbxButton = nil
    }

    @objc private func onFbxButtonTapped_macOS(_ sender: NSButton) {
        _ = sender
        fbxPanel?.isHidden = false
        tools.appendFbxImportLogLine("[UI] tap FBX button")
        tools.enqueue(.fbxImportRunA2_2A)
    }
#else
    func unbind() {}
#endif
}

#if !(os(iOS) || os(macOS) || os(visionOS))
/// Fallback no-op feed for unsupported platforms.
private final class MotionEditorNoopPresentationFeed: PresentationSystem.PresentationFeedPort {
    func refreshSample() {}
    func unbind() {}
}
#endif

