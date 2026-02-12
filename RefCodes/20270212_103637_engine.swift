//
// COMPLETE IMPLEMENTATION (Unified two-Port naming for Presentation)
// ------------------------------------------------------------------
// Unified naming rule for the split Presentation ports:
// - PresentationSystem.PresentationFeedPort     (UPSTREAM: platform -> engine facts)
// - PresentationSystem.PresentationControlPort  (DOWNSTREAM: engine -> platform requests)
//
// Concrete platform implementations follow the same "Presentation{PortRole}Backend" naming:
// - IOSPresentationFeedBackend / IOSPresentationControlBackend
// - MacPresentationFeedBackend / MacPresentationControlBackend
//
// Everything remains boundary-correct and "types live inside their owning System".
// ------------------------------------------------------------------

import Foundation
import CoreGraphics
import MetalKit

// ============================================================
// 0) Eventing (with Dirty dedup)
// ============================================================

protocol Event {}

final class EventBus {
    private var queue: [Event] = []
    private var handlers: [ObjectIdentifier: [(Event)->Void]] = [:]
    private var dedup: Set<ObjectIdentifier> = []

    func publish(_ e: Event) {
        if e is PresentationSystem.PresentationDirty {
            let k = ObjectIdentifier(PresentationSystem.PresentationDirty.self)
            if dedup.contains(k) { return }
            dedup.insert(k)
        } else if e is InputSystem.InputDirty {
            let k = ObjectIdentifier(InputSystem.InputDirty.self)
            if dedup.contains(k) { return }
            dedup.insert(k)
        }
        queue.append(e)
    }

    func subscribe<E: Event>(_ type: E.Type, _ handler: @escaping (E)->Void) {
        handlers[ObjectIdentifier(type), default: []].append { evt in
            if let e = evt as? E { handler(e) }
        }
    }

    func drain() {
        guard !queue.isEmpty else { return }
        let pending = queue
        queue.removeAll(keepingCapacity: true)
        dedup.removeAll(keepingCapacity: true)

        for evt in pending {
            handlers[ObjectIdentifier(type(of: evt))]?.forEach { $0(evt) }
        }
    }
}

// ============================================================
// 1) PresentationSystem (FACTS SSOT) + Store + Events + Split Ports
// ============================================================

final class PresentationSystem {

    // ---------- Facts ----------
    enum Orientation2D: Equatable { case unknown, portrait, landscape }
    struct EdgeInsets2D: Equatable { var top: CGFloat=0, left: CGFloat=0, bottom: CGFloat=0, right: CGFloat=0 }

    struct DisplayState: Equatable {
        var windowLogicalSize: CGSize
        var scale: CGFloat
        var safeAreaInsets: EdgeInsets2D
        var orientation: Orientation2D
        var windowPixelSize: CGSize { .init(width: windowLogicalSize.width * scale,
                                            height: windowLogicalSize.height * scale) }
    }

    // ---------- Store ----------
    final class LatestDisplayStateStore {
        private var latest: DisplayState
        init(initial: DisplayState) { self.latest = initial }
        func write(_ s: DisplayState) { latest = s }
        func read() -> DisplayState { latest }
    }

    // ---------- Events ----------
    struct PresentationDirty: Event {} // unified name (instead of DisplayDirty)
    struct PresentationChanged: Event { let old: DisplayState; let new: DisplayState }

    // ============================================================
    // Split Ports (UNIFIED NAMING)
    // ============================================================

    // UPSTREAM: platform -> engine (facts)
    protocol PresentationFeedPort: AnyObject {
        func refreshSample()
        func unbind()
    }

    // DOWNSTREAM: engine -> platform (requests/effects)
    enum OrientationLock: Equatable { case unlock, portraitOnly, landscapeOnly }
    enum RequestResult: Equatable { case ok, unsupported, failed(String) }

    protocol PresentationControlPort: AnyObject {
        func requestOrientationLock(_ lock: OrientationLock) -> RequestResult
        func requestWindowLogicalSize(_ size: CGSize) -> RequestResult
    }

    // ---------- Control commands (queued to avoid re-entrancy) ----------
    enum ControlCommand: Equatable {
        case setOrientationLock(OrientationLock)
        case setWindowLogicalSize(CGSize)
    }

    // ---------- State + deps ----------
    private(set) var state: DisplayState
    private let store: LatestDisplayStateStore
    private let events: EventBus

    private weak var controlPort: PresentationControlPort?
    private var pendingCommands: [ControlCommand] = []
    private var lastEnqueued: ControlCommand? = nil

    init(initial: DisplayState, store: LatestDisplayStateStore, events: EventBus) {
        self.state = initial
        self.store = store
        self.events = events

        events.subscribe(PresentationDirty.self) { [weak self] _ in
            self?.applyLatestIfChanged()
        }
    }

    func bindControlPort(_ port: PresentationControlPort?) {
        self.controlPort = port
    }

    private func applyLatestIfChanged() {
        let candidate = store.read()
        guard candidate != state else { return }
        let old = state
        state = candidate
        events.publish(PresentationChanged(old: old, new: candidate))
    }

    func enqueueOrientationLock(_ lock: OrientationLock) { enqueue(.setOrientationLock(lock)) }
    func enqueueWindowLogicalSize(_ size: CGSize) { enqueue(.setWindowLogicalSize(size)) }

    private func enqueue(_ cmd: ControlCommand) {
        if lastEnqueued == cmd { return }
        lastEnqueued = cmd
        pendingCommands.append(cmd)
    }

    /// Safe boundary: call after events.drain()
    func flushControlCommands() {
        guard let controlPort else {
            pendingCommands.removeAll(keepingCapacity: true)
            lastEnqueued = nil
            return
        }
        guard !pendingCommands.isEmpty else { return }

        let cmds = pendingCommands
        pendingCommands.removeAll(keepingCapacity: true)
        lastEnqueued = nil

        for c in cmds {
            switch c {
            case .setOrientationLock(let lock):
                _ = controlPort.requestOrientationLock(lock)
            case .setWindowLogicalSize(let size):
                _ = controlPort.requestWindowLogicalSize(size)
            }
        }
    }
}

// ============================================================
// 2) ViewportSystem (DERIVED FACTS / POLICY) — pure logic
// ============================================================

final class ViewportSystem {

    struct ViewportId: Hashable { let raw: String }
    enum ContentMode { case fitNoCrop, fillCrop, stretch }

    enum ViewportPolicy: Equatable {
        case singleFullScreen(ContentMode)
        case splitVertical(leftRatio: CGFloat, leftMode: ContentMode, rightMode: ContentMode)
    }

    struct Viewport: Equatable {
        let id: ViewportId
        let rectPxTopLeft: CGRect
        let contentMode: ContentMode
    }

    struct ViewportLayout: Equatable {
        let windowPixelSize: CGSize
        let viewports: [Viewport]
    }

    struct ViewportLayoutChanged: Event { let layout: ViewportLayout }

    private(set) var policy: ViewportPolicy
    private(set) var layout: ViewportLayout
    private let events: EventBus

    init(initialDisplay: PresentationSystem.DisplayState, policy: ViewportPolicy, events: EventBus) {
        self.policy = policy
        self.events = events
        self.layout = Self.compute(display: initialDisplay, policy: policy)

        events.subscribe(PresentationSystem.PresentationChanged.self) { [weak self] e in
            guard let self else { return }
            let newLayout = Self.compute(display: e.new, policy: self.policy)
            if newLayout != self.layout {
                self.layout = newLayout
                self.events.publish(ViewportLayoutChanged(layout: newLayout))
            }
        }
    }

    private static func compute(display: PresentationSystem.DisplayState, policy: ViewportPolicy) -> ViewportLayout {
        let W = display.windowPixelSize.width
        let H = display.windowPixelSize.height
        switch policy {
        case .singleFullScreen(let mode):
            return .init(windowPixelSize: display.windowPixelSize,
                         viewports: [.init(id: .init(raw: "main"),
                                           rectPxTopLeft: .init(x: 0, y: 0, width: W, height: H),
                                           contentMode: mode)])
        case .splitVertical(let leftRatio, let leftMode, let rightMode):
            let leftW = max(0, min(W, W * leftRatio))
            let rightW = max(0, W - leftW)
            return .init(windowPixelSize: display.windowPixelSize, viewports: [
                .init(id: .init(raw: "left"),  rectPxTopLeft: .init(x: 0,     y: 0, width: leftW,  height: H), contentMode: leftMode),
                .init(id: .init(raw: "right"), rectPxTopLeft: .init(x: leftW, y: 0, width: rightW, height: H), contentMode: rightMode),
            ])
        }
    }
}

// ============================================================
// 3) InputSystem + InputIngress (unchanged conceptually)
// ============================================================

final class InputSystem {

    enum MouseButton: Hashable { case left, right, middle, other(Int) }
    typealias KeyCode = Int

    enum TouchPhase: Equatable { case began, moved, ended, cancelled }
    struct TouchPoint: Equatable { var id: Int; var positionPx: CGPoint; var phase: TouchPhase }

    struct InputSnapshot: Equatable {
        var pointerDeltaPx: CGPoint = .zero
        var scrollDelta: CGPoint = .zero
        var pressedMouseButtons: Set<MouseButton> = []
        var pressedKeys: Set<KeyCode> = []
        var touches: [TouchPoint] = []
    }

    final class InputAccumulatorStore {
        private let lock = NSLock()
        private var pointerDeltaPx: CGPoint = .zero
        private var scrollDelta: CGPoint = .zero
        private var pressedMouseButtons: Set<MouseButton> = []
        private var pressedKeys: Set<KeyCode> = []
        private var touches: [TouchPoint] = []

        func recordPointerDeltaPx(_ d: CGPoint) { lock.withLock { pointerDeltaPx.x += d.x; pointerDeltaPx.y += d.y } }
        func recordScrollDelta(_ d: CGPoint) { lock.withLock { scrollDelta.x += d.x; scrollDelta.y += d.y } }
        func setMouseButton(_ b: MouseButton, isDown: Bool) { lock.withLock { isDown ? pressedMouseButtons.insert(b) : pressedMouseButtons.remove(b) } }
        func setKey(_ k: KeyCode, isDown: Bool) { lock.withLock { isDown ? pressedKeys.insert(k) : pressedKeys.remove(k) } }
        func recordTouch(_ t: TouchPoint) { lock.withLock { touches.append(t) } }

        func drainSnapshot() -> InputSnapshot {
            lock.lock(); defer { lock.unlock() }
            let snap = InputSnapshot(pointerDeltaPx: pointerDeltaPx,
                                     scrollDelta: scrollDelta,
                                     pressedMouseButtons: pressedMouseButtons,
                                     pressedKeys: pressedKeys,
                                     touches: touches)
            pointerDeltaPx = .zero
            scrollDelta = .zero
            touches.removeAll(keepingCapacity: true)
            return snap
        }
    }

    struct InputDirty: Event {}

    private let store: InputAccumulatorStore
    private(set) var current: InputSnapshot = .init()

    init(store: InputAccumulatorStore, events: EventBus) {
        self.store = store
        events.subscribe(InputDirty.self) { [weak self] _ in
            guard let self else { return }
            self.current = self.store.drainSnapshot()
        }
    }
}

private extension NSLock { func withLock(_ f: ()->Void) { lock(); defer { unlock() }; f() } }

protocol InputIngressPort: AnyObject {
    func onPointerDeltaLogical(_ d: CGPoint)
    func onScrollLogical(_ d: CGPoint)
    func onMouseButton(_ b: InputSystem.MouseButton, isDown: Bool)
    func onKey(_ k: InputSystem.KeyCode, isDown: Bool)
    func onTouch(id: Int, locationLogical: CGPoint, phase: InputSystem.TouchPhase)
}

final class InputIngress: InputIngressPort {
    private let store: InputSystem.InputAccumulatorStore
    private let events: EventBus
    private let scaleProvider: () -> CGFloat

    init(store: InputSystem.InputAccumulatorStore, events: EventBus, scaleProvider: @escaping () -> CGFloat) {
        self.store = store
        self.events = events
        self.scaleProvider = scaleProvider
    }

    func onPointerDeltaLogical(_ d: CGPoint) {
        let s = scaleProvider()
        store.recordPointerDeltaPx(.init(x: d.x * s, y: d.y * s))
        events.publish(InputSystem.InputDirty())
    }
    func onScrollLogical(_ d: CGPoint) { store.recordScrollDelta(d); events.publish(InputSystem.InputDirty()) }
    func onMouseButton(_ b: InputSystem.MouseButton, isDown: Bool) { store.setMouseButton(b, isDown: isDown); events.publish(InputSystem.InputDirty()) }
    func onKey(_ k: InputSystem.KeyCode, isDown: Bool) { store.setKey(k, isDown: isDown); events.publish(InputSystem.InputDirty()) }
    func onTouch(id: Int, locationLogical: CGPoint, phase: InputSystem.TouchPhase) {
        let s = scaleProvider()
        store.recordTouch(.init(id: id, positionPx: .init(x: locationLogical.x * s, y: locationLogical.y * s), phase: phase))
        events.publish(InputSystem.InputDirty())
    }
}

// ============================================================
// 4) Rendering (RenderSurface + Renderer)
// ============================================================

final class RenderSurface {
    init(mtkView: MTKView, events: EventBus) {
        events.subscribe(PresentationSystem.PresentationChanged.self) { [weak mtkView] e in
            mtkView?.drawableSize = e.new.windowPixelSize
        }
    }
}

final class Renderer {
    private let queue: MTLCommandQueue
    private weak var view: MTKView?
    private let viewports: ViewportSystem

    init(mtkView: MTKView, viewports: ViewportSystem) {
        self.view = mtkView
        self.viewports = viewports
        self.queue = mtkView.device!.makeCommandQueue()!
    }

    func drawFrame() {
        guard let v = view,
              let drawable = v.currentDrawable,
              let rpd = v.currentRenderPassDescriptor,
              let cmd = queue.makeCommandBuffer(),
              let enc = cmd.makeRenderCommandEncoder(descriptor: rpd) else { return }

        let layout = viewports.layout
        let windowPxH = layout.windowPixelSize.height

        for vp in layout.viewports {
            let r = vp.rectPxTopLeft
            let metalY = Double(windowPxH - (r.origin.y + r.size.height))
            enc.setViewport(MTLViewport(originX: Double(r.origin.x),
                                        originY: metalY,
                                        width: Double(r.size.width),
                                        height: Double(r.size.height),
                                        znear: 0, zfar: 1))
            // draw content for vp.id ...
        }

        enc.endEncoding()
        cmd.present(drawable)
        cmd.commit()
    }
}

// ============================================================
// 5) EngineRuntime + EngineLoop (composition root + tick)
// ============================================================

final class EngineRuntime {

    typealias PresentationFeedFactory = (PresentationSystem.LatestDisplayStateStore, EventBus) -> PresentationSystem.PresentationFeedPort
    typealias PresentationControlFactory = (EventBus) -> PresentationSystem.PresentationControlPort?

    let events = EventBus()

    let displayStore: PresentationSystem.LatestDisplayStateStore
    let inputStore: InputSystem.InputAccumulatorStore

    let presentation: PresentationSystem
    let viewports: ViewportSystem
    let input: InputSystem

    let presentationFeed: PresentationSystem.PresentationFeedPort
    private let presentationControl: PresentationSystem.PresentationControlPort?

    let inputIngress: InputIngress

    let renderSurface: RenderSurface
    let renderer: Renderer

    init(mtkView: MTKView,
         viewportPolicy: ViewportSystem.ViewportPolicy,
         makePresentationFeed: PresentationFeedFactory,
         makePresentationControl: PresentationControlFactory)
    {
        let initial = PresentationSystem.DisplayState(windowLogicalSize: .zero, scale: 1, safeAreaInsets: .init(), orientation: .unknown)

        self.displayStore = PresentationSystem.LatestDisplayStateStore(initial: initial)
        self.inputStore = InputSystem.InputAccumulatorStore()

        self.presentation = PresentationSystem(initial: initial, store: displayStore, events: events)
        self.viewports = ViewportSystem(initialDisplay: initial, policy: viewportPolicy, events: events)
        self.input = InputSystem(store: inputStore, events: events)

        self.inputIngress = InputIngress(store: inputStore, events: events, scaleProvider: { [weak presentation] in
            presentation?.state.scale ?? 1
        })

        self.presentationFeed = makePresentationFeed(displayStore, events)
        self.presentationControl = makePresentationControl(events)
        self.presentation.bindControlPort(presentationControl)

        self.renderSurface = RenderSurface(mtkView: mtkView, events: events)
        self.renderer = Renderer(mtkView: mtkView, viewports: viewports)
    }

    func refreshPresentationSample() { presentationFeed.refreshSample() }

    func tickRenderFrame() {
        events.drain()
        presentation.flushControlCommands()
        renderer.drawFrame()
    }
}

final class EngineLoop: NSObject, MTKViewDelegate {
    private let runtime: EngineRuntime
    init(runtime: EngineRuntime) { self.runtime = runtime; super.init() }
    func draw(in view: MTKView) { runtime.tickRenderFrame() }
    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) { /* optional */ }
}

// ============================================================
// 6) Host/Shell + Platform Backends (iOS + macOS)
// ============================================================

#if os(iOS)
import UIKit

final class InputMTKView_iOS: MTKView {
    weak var ingress: InputIngressPort?
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) { forward(touches, phase: .began) }
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) { forward(touches, phase: .moved) }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) { forward(touches, phase: .ended) }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { forward(touches, phase: .cancelled) }

    private func forward(_ touches: Set<UITouch>, phase: InputSystem.TouchPhase) {
        guard let ingress else { return }
        for t in touches {
            let id = ObjectIdentifier(t).hashValue
            let p = t.location(in: self)
            ingress.onTouch(id: id, locationLogical: p, phase: phase)
        }
    }
}

final class IOSPresentationFeedBackend: PresentationSystem.PresentationFeedPort {
    private let store: PresentationSystem.LatestDisplayStateStore
    private let events: EventBus
    private weak var view: UIView?
    private weak var scene: UIWindowScene?

    init(store: PresentationSystem.LatestDisplayStateStore, events: EventBus) {
        self.store = store
        self.events = events
    }

    func bind(view: UIView, scene: UIWindowScene?) { self.view = view; self.scene = scene; refreshSample() }

    func refreshSample() {
        guard let view else { return }
        let logical = view.bounds.size
        let scale = view.window?.screen.scale ?? UIScreen.main.scale
        let safe = view.safeAreaInsets

        let orientation: PresentationSystem.Orientation2D = {
            let ws = view.window?.windowScene ?? scene
            switch ws?.interfaceOrientation {
            case .some(.portrait), .some(.portraitUpsideDown): return .portrait
            case .some(.landscapeLeft), .some(.landscapeRight): return .landscape
            default: return .unknown
            }
        }()

        store.write(.init(windowLogicalSize: logical,
                          scale: scale,
                          safeAreaInsets: .init(top: safe.top, left: safe.left, bottom: safe.bottom, right: safe.right),
                          orientation: orientation))
        events.publish(PresentationSystem.PresentationDirty())
    }

    func unbind() { view = nil; scene = nil }
}

final class IOSPresentationControlBackend: PresentationSystem.PresentationControlPort {
    private weak var scene: UIWindowScene?
    func bind(scene: UIWindowScene?) { self.scene = scene }

    func requestOrientationLock(_ lock: PresentationSystem.OrientationLock) -> PresentationSystem.RequestResult {
        guard scene != nil else { return .failed("No UIWindowScene bound") }
        return .ok // stub; real impl: requestGeometryUpdate
    }

    func requestWindowLogicalSize(_ size: CGSize) -> PresentationSystem.RequestResult {
        return .unsupported
    }
}

final class GameViewController_iOS: UIViewController {
    private let mtkView: InputMTKView_iOS = {
        let v = InputMTKView_iOS(frame: .zero, device: MTLCreateSystemDefaultDevice())
        v.isPaused = false
        v.enableSetNeedsDisplay = false
        return v
    }()

    private var runtime: EngineRuntime!
    private var loop: EngineLoop!

    private var feedBackend: IOSPresentationFeedBackend!
    private var controlBackend: IOSPresentationControlBackend!

    override func viewDidLoad() {
        super.viewDidLoad()

        view.addSubview(mtkView)
        mtkView.frame = view.bounds
        mtkView.autoresizingMask = [.flexibleWidth, .flexibleHeight]

        runtime = EngineRuntime(
            mtkView: mtkView,
            viewportPolicy: .singleFullScreen(.fitNoCrop),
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

        feedBackend.bind(view: view, scene: view.window?.windowScene)
        controlBackend.bind(scene: view.window?.windowScene)

        loop = EngineLoop(runtime: runtime)
        mtkView.delegate = loop
    }

    override func viewDidLayoutSubviews() { super.viewDidLayoutSubviews(); runtime.refreshPresentationSample() }
    override func viewSafeAreaInsetsDidChange() { super.viewSafeAreaInsetsDidChange(); runtime.refreshPresentationSample() }
    override func viewWillTransition(to size: CGSize, with coordinator: UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)
        coordinator.animate(alongsideTransition: nil) { [weak self] _ in self?.runtime.refreshPresentationSample() }
    }
}
#endif

#if os(macOS)
import AppKit

final class InputMTKView_macOS: MTKView {
    weak var ingress: InputIngressPort?
    private var trackingAreaRef: NSTrackingArea?
    override var acceptsFirstResponder: Bool { true }

    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); window?.makeFirstResponder(self); rebuildTrackingArea() }
    override func updateTrackingAreas() { super.updateTrackingAreas(); rebuildTrackingArea() }

    private func rebuildTrackingArea() {
        if let ta = trackingAreaRef { removeTrackingArea(ta) }
        let opts: NSTrackingArea.Options = [.activeInKeyWindow, .mouseMoved, .enabledDuringMouseDrag, .inVisibleRect]
        let ta = NSTrackingArea(rect: bounds, options: opts, owner: self, userInfo: nil)
        addTrackingArea(ta)
        trackingAreaRef = ta
    }

    override func mouseMoved(with event: NSEvent) { ingress?.onPointerDeltaLogical(.init(x: event.deltaX, y: event.deltaY)) }
    override func mouseDragged(with event: NSEvent) { ingress?.onPointerDeltaLogical(.init(x: event.deltaX, y: event.deltaY)) }
    override func scrollWheel(with event: NSEvent) { ingress?.onScrollLogical(.init(x: event.scrollingDeltaX, y: event.scrollingDeltaY)) }
    override func mouseDown(with event: NSEvent) { ingress?.onMouseButton(.left, isDown: true) }
    override func mouseUp(with event: NSEvent) { ingress?.onMouseButton(.left, isDown: false) }
    override func rightMouseDown(with event: NSEvent) { ingress?.onMouseButton(.right, isDown: true) }
    override func rightMouseUp(with event: NSEvent) { ingress?.onMouseButton(.right, isDown: false) }
    override func keyDown(with event: NSEvent) { ingress?.onKey(Int(event.keyCode), isDown: true) }
    override func keyUp(with event: NSEvent) { ingress?.onKey(Int(event.keyCode), isDown: false) }
}

final class MacPresentationFeedBackend: NSObject, PresentationSystem.PresentationFeedPort, NSWindowDelegate {
    private let store: PresentationSystem.LatestDisplayStateStore
    private let events: EventBus
    private weak var view: NSView?
    private weak var window: NSWindow?

    init(store: PresentationSystem.LatestDisplayStateStore, events: EventBus) {
        self.store = store
        self.events = events
        super.init()
    }

    func bind(view: NSView, window: NSWindow) {
        self.view = view
        self.window = window
        window.delegate = self
        refreshSample()
    }

    func refreshSample() {
        guard let view, let window else { return }
        let logical = view.bounds.size
        let scale = CGFloat(window.backingScaleFactor)
        let orientation: PresentationSystem.Orientation2D = (logical.width >= logical.height) ? .landscape : .portrait

        store.write(.init(windowLogicalSize: logical,
                          scale: scale,
                          safeAreaInsets: .init(),
                          orientation: orientation))
        events.publish(PresentationSystem.PresentationDirty())
    }

    func unbind() { window?.delegate = nil; view = nil; window = nil }
    func windowDidResize(_ notification: Notification) { refreshSample() }
}

final class MacPresentationControlBackend: PresentationSystem.PresentationControlPort {
    private weak var window: NSWindow?
    func bind(window: NSWindow?) { self.window = window }

    func requestOrientationLock(_ lock: PresentationSystem.OrientationLock) -> PresentationSystem.RequestResult {
        return .unsupported
    }

    func requestWindowLogicalSize(_ size: CGSize) -> PresentationSystem.RequestResult {
        guard let window else { return .failed("No NSWindow bound") }
        window.setContentSize(size)
        return .ok
    }
}

final class GameViewController_macOS: NSViewController {
    private let mtkView: InputMTKView_macOS = {
        let v = InputMTKView_macOS(frame: .zero, device: MTLCreateSystemDefaultDevice())
        v.isPaused = false
        v.enableSetNeedsDisplay = false
        return v
    }()

    private var runtime: EngineRuntime!
    private var loop: EngineLoop!

    private var feedBackend: MacPresentationFeedBackend!
    private var controlBackend: MacPresentationControlBackend!

    override func loadView() { self.view = NSView(frame: .init(x: 0, y: 0, width: 960, height: 540)) }

    override func viewDidLoad() {
        super.viewDidLoad()

        view.addSubview(mtkView)
        mtkView.frame = view.bounds
        mtkView.autoresizingMask = [.width, .height]

        runtime = EngineRuntime(
            mtkView: mtkView,
            viewportPolicy: .singleFullScreen(.fitNoCrop),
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

        loop = EngineLoop(runtime: runtime)
        mtkView.delegate = loop
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        if let window = view.window {
            feedBackend.bind(view: view, window: window)
            controlBackend.bind(window: window)
            runtime.refreshPresentationSample()
        }
    }

    override func viewDidLayout() { super.viewDidLayout(); runtime.refreshPresentationSample() }
}
#endif
