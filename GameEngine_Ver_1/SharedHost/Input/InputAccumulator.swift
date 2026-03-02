import Foundation
final class InputAccumulator {
    struct Window {
        var pointerDx: Double = 0
        var pointerDy: Double = 0
        var wheelDx: Double = 0
        var wheelDy: Double = 0
        var pressedKeys: Set<Int> = []
        var releasedKeys: Set<Int> = []
        var touchesBegan: [InputTouchEvent] = []
        var touchesMoved: [InputTouchEvent] = []
        var touchesEnded: [InputTouchEvent] = []

        mutating func clear(keepingCapacity: Bool = true) {
            pointerDx = 0
            pointerDy = 0
            wheelDx = 0
            wheelDy = 0
            pressedKeys.removeAll(keepingCapacity: keepingCapacity)
            releasedKeys.removeAll(keepingCapacity: keepingCapacity)
            touchesBegan.removeAll(keepingCapacity: keepingCapacity)
            touchesMoved.removeAll(keepingCapacity: keepingCapacity)
            touchesEnded.removeAll(keepingCapacity: keepingCapacity)
        }
    }

    private let lock = UnfairLock()

    // persistent
    private var keysDown: Set<Int> = []
    private var pointerPositions: [EInputDeviceId: InputPointerPosition] = [:]
    private var touchesDown: [Int: InputTouchState] = [:]

    // window (drain on commit)
    private var renderWindow = Window()
    private var simWindow = Window()

    // Ingest (called by platform backend / responder)
    func ingest(_ e: ERawInputEvent) {
        lock.withLock {
            switch e {
            case .keyDown(let key, _, _):
                keysDown.insert(key)
                simWindow.pressedKeys.insert(key)

            case .keyUp(let key, _, _):
                keysDown.remove(key)
                simWindow.releasedKeys.insert(key)

            case .pointerDelta(let dx, let dy, _, _):
                renderWindow.pointerDx += dx
                renderWindow.pointerDy += dy
                simWindow.pointerDx += dx
                simWindow.pointerDy += dy

            case .pointerPosition(let x, let y, let device, let ts):
                pointerPositions[device] = InputPointerPosition(x: x, y: y, timestamp: ts)

            case .scrollDelta(let dx, let dy, _, _):
                renderWindow.wheelDx += dx
                renderWindow.wheelDy += dy
                simWindow.wheelDx += dx
                simWindow.wheelDy += dy

            case .touchBegan(let id, let x, let y, let ts):
                touchesDown[id] = InputTouchState(x: x, y: y, timestamp: ts)
                let ev = InputTouchEvent(id: id, x: x, y: y, timestamp: ts)
                renderWindow.touchesBegan.append(ev)
                simWindow.touchesBegan.append(ev)

            case .touchMoved(let id, let x, let y, let ts):
                touchesDown[id] = InputTouchState(x: x, y: y, timestamp: ts)
                let ev = InputTouchEvent(id: id, x: x, y: y, timestamp: ts)
                renderWindow.touchesMoved.append(ev)
                simWindow.touchesMoved.append(ev)

            case .touchEnded(let id, let x, let y, let ts):
                touchesDown[id] = nil
                let ev = InputTouchEvent(id: id, x: x, y: y, timestamp: ts)
                renderWindow.touchesEnded.append(ev)
                simWindow.touchesEnded.append(ev)
            }
        }
    }

    // Commit drain (called by engine loop)
    func drainSnapshot(clock: EInputClock, frameId: UInt64, timestamp: TimeInterval) -> InputSnapshot {
        lock.withLock {
            let w: Window
            switch clock {
            case .render:
                w = renderWindow
                renderWindow.clear()
            case .sim:
                w = simWindow
                simWindow.clear()
            }

            print("     InputAccumulator----> clock=\(clock) frameId=\(frameId) ts=\(timestamp)")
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
                touchesBegan: w.touchesBegan,
                touchesMoved: w.touchesMoved,
                touchesEnded: w.touchesEnded,
                keysDown: keysDown,
                pointerPositions: pointerPositions,
                touchesDown: touchesDown
            )
        }
    }

    func resetAll() {
        lock.withLock {
            keysDown.removeAll()
            pointerPositions.removeAll()
            touchesDown.removeAll()
            renderWindow.clear(keepingCapacity: false)
            simWindow.clear(keepingCapacity: false)
        }
    }
}
