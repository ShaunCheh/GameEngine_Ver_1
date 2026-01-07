import MetalKit
import os.lock

// ===== Input (Accumulator + Sampler) =====

enum InputClock { case render, sim }

enum InputDeviceId: Hashable { case keyboard, mouse, touch, gamepad(Int) }

enum RawInputEvent {
    case keyDown(keyCode: Int, device: InputDeviceId, timestamp: TimeInterval)
    case keyUp(keyCode: Int, device: InputDeviceId, timestamp: TimeInterval)
    case pointerDelta(dx: Double, dy: Double, device: InputDeviceId, timestamp: TimeInterval)
    case scrollDelta(dx: Double, dy: Double, device: InputDeviceId, timestamp: TimeInterval)
}

protocol InputEventSink: AnyObject {
    func ingest(event: RawInputEvent)
}

final class UnfairLock {
    private var lock = os_unfair_lock_s()
    @inline(__always) func withLock<T>(_ body: () -> T) -> T {
        os_unfair_lock_lock(&lock); defer { os_unfair_lock_unlock(&lock) }
        return body()
    }
}

struct InputSnapshot {
    let clock: InputClock
    let frameId: UInt64
    let timestamp: TimeInterval

    // Window (drain on commit)
    let pointerDx: Double
    let pointerDy: Double
    let wheelDx: Double
    let wheelDy: Double
    let pressedKeys: Set<Int>
    let releasedKeys: Set<Int>

    // Level (persistent)
    let keysDown: Set<Int>
}

final class InputAccumulator {
    struct Window {
        var pointerDx: Double = 0
        var pointerDy: Double = 0
        var wheelDx: Double = 0
        var wheelDy: Double = 0
        var pressedKeys: Set<Int> = []
        var releasedKeys: Set<Int> = []
        mutating func clear() {
            pointerDx = 0; pointerDy = 0; wheelDx = 0; wheelDy = 0
            pressedKeys.removeAll(keepingCapacity: true)
            releasedKeys.removeAll(keepingCapacity: true)
        }
    }

    private let lock = UnfairLock()
    private var keysDown: Set<Int> = []
    private var renderWindow = Window()
    private var simWindow = Window()

    // Ingest (called by platform backend or responder)
    func ingest(_ e: RawInputEvent) {
        lock.withLock {
            switch e {
            case .keyDown(let key, _, _):
                keysDown.insert(key)
                simWindow.pressedKeys.insert(key)
            case .keyUp(let key, _, _):
                keysDown.remove(key)
                simWindow.releasedKeys.insert(key)
            case .pointerDelta(let dx, let dy, _, _):
                renderWindow.pointerDx += dx; renderWindow.pointerDy += dy
                simWindow.pointerDx += dx;   simWindow.pointerDy += dy
            case .scrollDelta(let dx, let dy, _, _):
                renderWindow.wheelDx += dx; renderWindow.wheelDy += dy
                simWindow.wheelDx += dx;   simWindow.wheelDy += dy
            }
        }
    }

    // Commit drain (called by engine loop)
    func drainSnapshot(clock: InputClock, frameId: UInt64, timestamp: TimeInterval) -> InputSnapshot {
        lock.withLock {
            var w: Window
            switch clock {
            case .render:
                w = renderWindow
                renderWindow.clear()
            case .sim:
                w = simWindow
                simWindow.clear()
            }
            return InputSnapshot(
                clock: clock,
                frameId: frameId,
                timestamp: timestamp,
                pointerDx: w.pointerDx,
                pointerDy: w.pointerDy,
                wheelDx: w.wheelDx,
                wheelDy: w.wheelDy,
                pressedKeys: w.pressedKeys,
                releasedKeys: w.releasedKeys,
                keysDown: keysDown
            )
        }
    }

    func resetAll() {
        lock.withLock {
            keysDown.removeAll()
            renderWindow.clear()
            simWindow.clear()
        }
    }
}

final class InputFrameSampler: InputEventSink {
    private let accumulator = InputAccumulator()

    // platform backend / responder calls this
    func ingest(event: RawInputEvent) {
        accumulator.ingest(event)
    }

    // engine calls these on boundaries
    func commit(clock: InputClock, frameId: UInt64, timestamp: TimeInterval) -> InputSnapshot {
        accumulator.drainSnapshot(clock: clock, frameId: frameId, timestamp: timestamp)
    }

    func resetAll() { accumulator.resetAll() }
}

// ===== Engine (MTKView-driven Render tick + Fixed Sim) =====

final class Engine {
    private let input: InputFrameSampler

    private var lastTime: TimeInterval = CACurrentMediaTime()
    private var accumulator: Double = 0

    private let fixedDt: Double = 1.0 / 100.0
    private let maxRealDtClamp: Double = 0.1
    private let maxSimStepsPerRender: Int = 8

    private var renderFrameId: UInt64 = 0
    private var simTickId: UInt64 = 0

    init(input: InputFrameSampler) { self.input = input }

    func tickRenderFrame(now: TimeInterval) {
        var realDt = now - lastTime
        lastTime = now
        if realDt < 0 { realDt = 0 }
        if realDt > maxRealDtClamp { realDt = maxRealDtClamp }

        // 1) Render-input commit (for low-latency camera look)
        renderFrameId &+= 1
        let renderSnap = input.commit(clock: .render, frameId: renderFrameId, timestamp: now)
        // Example consumption point:
        // cameraYaw += renderSnap.pointerDx * sens
        // cameraPitch += -renderSnap.pointerDy * sens

        // 2) Fixed-step simulation loop with its own input commits
        accumulator += realDt
        var steps = 0
        while accumulator >= fixedDt && steps < maxSimStepsPerRender {
            steps += 1
            simTickId &+= 1
            let simSnap = input.commit(clock: .sim, frameId: simTickId, timestamp: now)

            // Example consumption point:
            // controller.buildCommands(simSnap); world.simulate(fixedDt)

            accumulator -= fixedDt
        }

        // 3) Render using current state (optional alpha for interpolation)
        // let alpha = min(max(accumulator / fixedDt, 0), 1)
    }

    func onFocusLost() { input.resetAll() }
}

final class EngineLoop: NSObject, MTKViewDelegate {
    private let engine: Engine
    init(engine: Engine) { self.engine = engine; super.init() }

    func draw(in view: MTKView) {
        engine.tickRenderFrame(now: CACurrentMediaTime())
    }
    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}
}

// ===== Minimal iOS/macOS hookup (MTKView + forwarding input to InputFrameSampler) =====

#if os(iOS)
import UIKit

final class GameViewController: UIViewController {
    private let input = InputFrameSampler()
    private lazy var engine = Engine(input: input)
    private var loop: EngineLoop!

    override func viewDidLoad() {
        super.viewDidLoad()

        let mtkView = MTKView(frame: view.bounds, device: MTLCreateSystemDefaultDevice())
        mtkView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(mtkView)

        loop = EngineLoop(engine: engine)
        mtkView.delegate = loop
        mtkView.isPaused = false
        mtkView.enableSetNeedsDisplay = false

        // Forward touch events into the input system (minimal example)
        let touchView = TouchForwardingView(frame: mtkView.bounds, sink: input)
        touchView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        touchView.backgroundColor = .clear
        touchView.isUserInteractionEnabled = true
        mtkView.addSubview(touchView)
    }
}

final class TouchForwardingView: UIView {
    private weak var sink: InputEventSink?

    init(frame: CGRect, sink: InputEventSink) {
        self.sink = sink
        super.init(frame: frame)
        isMultipleTouchEnabled = true
    }
    required init?(coder: NSCoder) { fatalError() }

    private var lastPos: [Int: CGPoint] = [:]

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        for t in touches { lastPos[t.hash] = t.location(in: self) }
    }
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        for t in touches {
            let id = t.hash
            let samples = (event?.coalescedTouches(for: t)) ?? [t]
            for s in samples {
                let p = s.location(in: self)
                let prev = lastPos[id] ?? p
                let dx = Double(p.x - prev.x)
                let dy = Double(p.y - prev.y)
                lastPos[id] = p
                sink?.ingest(event: .pointerDelta(dx: dx, dy: dy, device: .touch, timestamp: s.timestamp))
            }
        }
    }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        for t in touches { lastPos.removeValue(forKey: t.hash) }
    }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        touchesEnded(touches, with: event)
    }
}
#elseif os(macOS)
import AppKit

final class GameViewController: NSViewController {
    private let input = InputFrameSampler()
    private lazy var engine = Engine(input: input)
    private var loop: EngineLoop!

    override func loadView() {
        let v = MTKView(frame: .zero, device: MTLCreateSystemDefaultDevice())
        v.enableSetNeedsDisplay = false
        v.isPaused = false
        self.view = v
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        guard let mtkView = view as? MTKView else { return }

        loop = EngineLoop(engine: engine)
        mtkView.delegate = loop

        // Forward mouse/key events into input system (minimal example)
        let forwardingView = EventForwardingView(frame: mtkView.bounds, sink: input)
        forwardingView.autoresizingMask = [.width, .height]
        forwardingView.wantsLayer = true
        mtkView.addSubview(forwardingView)
        view.window?.makeFirstResponder(forwardingView)
    }
}

final class EventForwardingView: NSView {
    private weak var sink: InputEventSink?

    init(frame: CGRect, sink: InputEventSink) {
        self.sink = sink
        super.init(frame: frame)
    }
    required init?(coder: NSCoder) { fatalError() }

    override var acceptsFirstResponder: Bool { true }

    override func keyDown(with event: NSEvent) {
        sink?.ingest(event: .keyDown(keyCode: Int(event.keyCode), device: .keyboard, timestamp: event.timestamp))
    }
    override func keyUp(with event: NSEvent) {
        sink?.ingest(event: .keyUp(keyCode: Int(event.keyCode), device: .keyboard, timestamp: event.timestamp))
    }

    override func mouseMoved(with event: NSEvent) {
        sink?.ingest(event: .pointerDelta(dx: Double(event.deltaX), dy: Double(event.deltaY), device: .mouse, timestamp: event.timestamp))
    }
    override func mouseDragged(with event: NSEvent) {
        mouseMoved(with: event)
    }
    override func rightMouseDragged(with event: NSEvent) {
        mouseMoved(with: event)
    }

    override func scrollWheel(with event: NSEvent) {
        sink?.ingest(event: .scrollDelta(dx: Double(event.scrollingDeltaX), dy: Double(event.scrollingDeltaY), device: .mouse, timestamp: event.timestamp))
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        window?.acceptsMouseMovedEvents = true
        window?.makeFirstResponder(self)
    }
}
#endif