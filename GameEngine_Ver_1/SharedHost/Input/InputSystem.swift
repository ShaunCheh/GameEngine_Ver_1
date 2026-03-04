import Foundation
import CoreGraphics

final class InputSystem {

    enum MouseButton: Hashable { case left, right, middle, other(Int) }
    typealias KeyCode = Int

    enum InputSamplingMode: Equatable {
        /// Current behavior: commit a new snapshot when an input event arrives (InputDirty).
        case eventDriven
        /// Commit exactly once per render frame via `commitFrame()`.
        /// Input events are accumulated in the store until the next frame commit.
        case frameSampled
    }

    enum TouchPhase: Equatable { case began, moved, ended, cancelled }
    struct TouchPoint: Equatable { var id: Int; var positionPx: CGPoint; var phase: TouchPhase }

    struct InputSnapshot: Equatable {
        /// Monotonic serial that changes whenever a new snapshot is drained.
        /// Use this to consume pointer/touch deltas exactly once.
        var serial: UInt64 = 0
        var pointerDeltaPx: CGPoint = .zero
        /// Latest pointer position in pixels (top-left origin, y down).
        /// This is state (not a delta) and is preserved across drains.
        var pointerPositionPx: CGPoint = .zero
        var hasPointerPositionPx: Bool = false
        var scrollDelta: CGPoint = .zero
        /// Pinch / magnify gesture delta (dimensionless), accumulated since last snapshot drain.
        /// Convention: positive means "zoom in" (content larger, camera closer).
        var magnificationDelta: Double = 0
        /// Rotation gesture delta (radians), accumulated since last snapshot drain.
        var rotationDeltaRad: Double = 0
        var pressedMouseButtons: Set<MouseButton> = []
        var pressedKeys: Set<KeyCode> = []
        var touches: [TouchPoint] = []
    }

    final class InputAccumulatorStore {
        private let lock = NSLock()
        private var pointerDeltaPx: CGPoint = .zero
        private var pointerPositionPx: CGPoint = .zero
        private var hasPointerPositionPx: Bool = false
        private var scrollDelta: CGPoint = .zero
        private var magnificationDelta: Double = 0
        private var rotationDeltaRad: Double = 0
        private var pressedMouseButtons: Set<MouseButton> = []
        private var pressedKeys: Set<KeyCode> = []
        private var touches: [TouchPoint] = []

        func recordPointerDeltaPx(_ d: CGPoint) {
            lock.lock(); defer { lock.unlock() }
            pointerDeltaPx.x += d.x
            pointerDeltaPx.y += d.y
        }

        func setPointerPositionPx(_ p: CGPoint) {
            lock.lock(); defer { lock.unlock() }
            pointerPositionPx = p
            hasPointerPositionPx = true
        }

        func recordScrollDelta(_ d: CGPoint) {
            lock.lock(); defer { lock.unlock() }
            scrollDelta.x += d.x
            scrollDelta.y += d.y
        }

        func recordMagnificationDelta(_ d: Double) {
            lock.lock(); defer { lock.unlock() }
            magnificationDelta += d
        }

        func recordRotationDeltaRad(_ d: Double) {
            lock.lock(); defer { lock.unlock() }
            rotationDeltaRad += d
        }

        func setMouseButton(_ b: MouseButton, isDown: Bool) {
            lock.lock(); defer { lock.unlock() }
            if isDown { pressedMouseButtons.insert(b) } else { pressedMouseButtons.remove(b) }
        }

        func setKey(_ k: KeyCode, isDown: Bool) {
            lock.lock(); defer { lock.unlock() }
            if isDown { pressedKeys.insert(k) } else { pressedKeys.remove(k) }
        }

        func recordTouch(_ t: TouchPoint) {
            lock.lock(); defer { lock.unlock() }
            touches.append(t)
        }

        func drainSnapshot() -> InputSnapshot {
            lock.lock(); defer { lock.unlock() }
            let snap = InputSnapshot(
                pointerDeltaPx: pointerDeltaPx,
                pointerPositionPx: pointerPositionPx,
                hasPointerPositionPx: hasPointerPositionPx,
                scrollDelta: scrollDelta,
                magnificationDelta: magnificationDelta,
                rotationDeltaRad: rotationDeltaRad,
                pressedMouseButtons: pressedMouseButtons,
                pressedKeys: pressedKeys,
                touches: touches
            )
            pointerDeltaPx = .zero
            scrollDelta = .zero
            magnificationDelta = 0
            rotationDeltaRad = 0
            touches.removeAll(keepingCapacity: true)
            return snap
        }

        func resetAll() {
            lock.lock(); defer { lock.unlock() }
            pointerDeltaPx = .zero
            pointerPositionPx = .zero
            hasPointerPositionPx = false
            scrollDelta = .zero
            magnificationDelta = 0
            rotationDeltaRad = 0
            pressedMouseButtons.removeAll(keepingCapacity: false)
            pressedKeys.removeAll(keepingCapacity: false)
            touches.removeAll(keepingCapacity: false)
        }
    }

    struct InputDirty: DeduplicatedEvent {}

    private let store: InputAccumulatorStore
    private(set) var current: InputSnapshot = .init()
    private var serialCounter: UInt64 = 0
    private var samplingMode: InputSamplingMode

    init(store: InputAccumulatorStore, events: EventBus, samplingMode: InputSamplingMode = .frameSampled) {
        self.store = store
        self.samplingMode = samplingMode
        events.subscribe(InputDirty.self) { [weak self] _ in
            guard let self else { return }
            guard self.samplingMode == .eventDriven else { return }
            self.commitSnapshot()
        }
    }

    func setSamplingMode(_ mode: InputSamplingMode) {
        samplingMode = mode
    }

    func commitFrame() {
        guard samplingMode == .frameSampled else { return }
        commitSnapshot()
    }

    private func commitSnapshot() {
        var snap = store.drainSnapshot()
        serialCounter &+= 1
        snap.serial = serialCounter
        current = snap
    }

    func resetAll() {
        store.resetAll()
        current = .init()
    }
}

protocol InputIngressPort: AnyObject {
    func onPointerDeltaLogical(_ d: CGPoint)
    func onPointerPositionLogical(_ p: CGPoint)
    func onScrollLogical(_ d: CGPoint)
    func onMagnifyDeltaLogical(_ delta: CGFloat)
    func onRotateDeltaRadiansLogical(_ deltaRadians: CGFloat)
    func onMouseButton(_ b: InputSystem.MouseButton, isDown: Bool)
    func onKey(_ k: InputSystem.KeyCode, isDown: Bool)
    func onTouch(id: Int, locationLogical: CGPoint, phase: InputSystem.TouchPhase)
}

final class InputIngress: InputIngressPort {
    private let store: InputSystem.InputAccumulatorStore
    private let events: EventBus
    private let scaleProvider: () -> CGFloat
    private var activeTouchIds: Set<Int> = []
    private var primaryTouchId: Int? = nil
    private var touchToMouseSuppressed: Bool = false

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

    func onPointerPositionLogical(_ p: CGPoint) {
        let s = scaleProvider()
        store.setPointerPositionPx(.init(x: p.x * s, y: p.y * s))
        events.publish(InputSystem.InputDirty())
    }

    func onScrollLogical(_ d: CGPoint) {
        // Convert logical scroll delta to pixels (y is down-positive, matching pointerDeltaPx convention).
        //
        // Note:
        // - Platform backends are responsible for providing deltas in the engine's logical coordinate system.
        // - For macOS, we tune `scrollWheel(with:)` signs at the platform entry for desired UX.
        let s = scaleProvider()
        store.recordScrollDelta(.init(x: d.x * s, y: d.y * s))
        events.publish(InputSystem.InputDirty())
    }

    func onMagnifyDeltaLogical(_ delta: CGFloat) {
        store.recordMagnificationDelta(Double(delta))
        events.publish(InputSystem.InputDirty())
    }

    func onRotateDeltaRadiansLogical(_ deltaRadians: CGFloat) {
        store.recordRotationDeltaRad(Double(deltaRadians))
        events.publish(InputSystem.InputDirty())
    }

    func onMouseButton(_ b: InputSystem.MouseButton, isDown: Bool) {
        store.setMouseButton(b, isDown: isDown)
        events.publish(InputSystem.InputDirty())
    }

    func onKey(_ k: InputSystem.KeyCode, isDown: Bool) {
        store.setKey(k, isDown: isDown)
        events.publish(InputSystem.InputDirty())
    }

    func onTouch(id: Int, locationLogical: CGPoint, phase: InputSystem.TouchPhase) {
        let s = scaleProvider()
        let px = CGPoint(x: locationLogical.x * s, y: locationLogical.y * s)

#if DEBUG
        // Purpose: 触摸日志（用于验证触摸事件已进入引擎输入系统，并且缩放逻辑正确）
        if phase != .moved {
            print("[InputIngress] touch phase=\(phase) id=\(id) logical=\(locationLogical) scale=\(s) px=\(px) activeTouches=\(activeTouchIds.count) primary=\(primaryTouchId.map(String.init) ?? "nil") suppressed=\(touchToMouseSuppressed)")
        }
#endif

        store.recordTouch(.init(id: id, positionPx: px, phase: phase))

        // iOS touch events are delivered as discrete callbacks, and you may get no `.moved` events while
        // a finger is held still. ImmediateUI click detection relies on stable "mouse down" state across
        // frames, so we map SINGLE-FINGER touch to:
        // - pointerPositionPx (state)
        // - pressedMouseButtons(.left) (state)
        //
        // Multi-touch (2+ fingers) suppresses the mapping to avoid accidental clicks during gestures.
        switch phase {
        case .began:
            activeTouchIds.insert(id)
            if activeTouchIds.count == 1 {
                // Start a new primary touch click sequence.
                primaryTouchId = id
                touchToMouseSuppressed = false
                store.setPointerPositionPx(px)
                store.setMouseButton(.left, isDown: true)
            } else {
                // Entering multi-touch: cancel any ongoing "click" without triggering a release-click.
                touchToMouseSuppressed = true
                primaryTouchId = nil
                store.setMouseButton(.left, isDown: false)
                store.setPointerPositionPx(CGPoint(x: -1, y: -1))
            }

        case .moved:
            if !touchToMouseSuppressed, primaryTouchId == id, activeTouchIds.count == 1 {
                store.setPointerPositionPx(px)
            }

        case .ended, .cancelled:
            activeTouchIds.remove(id)
            let wasPrimary = (primaryTouchId == id)
            if wasPrimary {
                primaryTouchId = nil
            }

            if !touchToMouseSuppressed, wasPrimary {
                store.setPointerPositionPx(px)
                store.setMouseButton(.left, isDown: false)
            }

            if activeTouchIds.isEmpty {
                // Reset suppression after all touches are lifted.
                touchToMouseSuppressed = false
                primaryTouchId = nil
                store.setMouseButton(.left, isDown: false)
            }
        }
        events.publish(InputSystem.InputDirty())
    }
}
