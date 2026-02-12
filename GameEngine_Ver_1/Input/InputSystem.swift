import Foundation
import CoreGraphics

final class InputSystem {

    enum MouseButton: Hashable { case left, right, middle, other(Int) }
    typealias KeyCode = Int

    enum TouchPhase: Equatable { case began, moved, ended, cancelled }
    struct TouchPoint: Equatable { var id: Int; var positionPx: CGPoint; var phase: TouchPhase }

    struct InputSnapshot: Equatable {
        var pointerDeltaPx: CGPoint = .zero
        var scrollDelta: CGPoint = .zero
        /// Positive means "zoom in" (pinch out / magnify).
        /// Semantics are platform-dependent but intended to be dimensionless (e.g. magnification delta).
        var zoomDelta: CGFloat = 0
        var pressedMouseButtons: Set<MouseButton> = []
        var pressedKeys: Set<KeyCode> = []
        var touches: [TouchPoint] = []
    }

    final class InputAccumulatorStore {
        private let lock = NSLock()
        private var pointerDeltaPx: CGPoint = .zero
        private var scrollDelta: CGPoint = .zero
        private var zoomDelta: CGFloat = 0
        private var pressedMouseButtons: Set<MouseButton> = []
        private var pressedKeys: Set<KeyCode> = []
        private var touches: [TouchPoint] = []

        func recordPointerDeltaPx(_ d: CGPoint) {
            lock.lock(); defer { lock.unlock() }
            pointerDeltaPx.x += d.x
            pointerDeltaPx.y += d.y
        }

        func recordScrollDelta(_ d: CGPoint) {
            lock.lock(); defer { lock.unlock() }
            scrollDelta.x += d.x
            scrollDelta.y += d.y
        }

        func recordZoomDelta(_ d: CGFloat) {
            lock.lock(); defer { lock.unlock() }
            zoomDelta += d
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
                scrollDelta: scrollDelta,
                zoomDelta: zoomDelta,
                pressedMouseButtons: pressedMouseButtons,
                pressedKeys: pressedKeys,
                touches: touches
            )
            pointerDeltaPx = .zero
            scrollDelta = .zero
            zoomDelta = 0
            touches.removeAll(keepingCapacity: true)
            return snap
        }

        func resetAll() {
            lock.lock(); defer { lock.unlock() }
            pointerDeltaPx = .zero
            scrollDelta = .zero
            zoomDelta = 0
            pressedMouseButtons.removeAll(keepingCapacity: false)
            pressedKeys.removeAll(keepingCapacity: false)
            touches.removeAll(keepingCapacity: false)
        }
    }

    struct InputDirty: DeduplicatedEvent {}

    private let store: InputAccumulatorStore
    private(set) var current: InputSnapshot = .init()

    init(store: InputAccumulatorStore, events: EventBus) {
        self.store = store
        events.subscribe(InputDirty.self) { [weak self] _ in
            guard let self else { return }
            self.current = self.store.drainSnapshot()
        }
    }

    func resetAll() {
        store.resetAll()
        current = .init()
    }
}

protocol InputIngressPort: AnyObject {
    func onPointerDeltaLogical(_ d: CGPoint)
    func onScrollLogical(_ d: CGPoint)
    func onZoomDelta(_ d: CGFloat)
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

    func onScrollLogical(_ d: CGPoint) {
        store.recordScrollDelta(d)
        events.publish(InputSystem.InputDirty())
    }

    func onZoomDelta(_ d: CGFloat) {
        store.recordZoomDelta(d)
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
            print("[InputIngress] touch phase=\(phase) id=\(id) logical=\(locationLogical) scale=\(s) px=\(px)")
        }
#endif

        store.recordTouch(.init(id: id, positionPx: px, phase: phase))
        events.publish(InputSystem.InputDirty())
    }
}
