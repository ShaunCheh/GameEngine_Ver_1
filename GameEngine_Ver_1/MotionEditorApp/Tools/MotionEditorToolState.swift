import Foundation

final class MotionEditorToolState {
    private let lock = NSLock()
    private var queue: [MotionEditorToolEvent] = []
    private var selectedJointIndex: Int? = nil

    /// Optional observer hook for UI widgets.
    /// Keep this lightweight; it is invoked on the calling thread.
    var onSelectedJointChanged: ((Int?) -> Void)?

    func enqueue(_ e: MotionEditorToolEvent) {
        lock.lock(); defer { lock.unlock() }
        queue.append(e)
    }

    func drainEvents() -> [MotionEditorToolEvent] {
        lock.lock(); defer { lock.unlock() }
        if queue.isEmpty { return [] }
        let out = queue
        queue.removeAll(keepingCapacity: true)
        return out
    }

    func getSelectedJointIndex() -> Int? {
        lock.lock(); defer { lock.unlock() }
        return selectedJointIndex
    }

    func setSelectedJointIndex(_ idx: Int?) {
        let changed: Bool = {
            lock.lock(); defer { lock.unlock() }
            if selectedJointIndex == idx { return false }
            selectedJointIndex = idx
            return true
        }()
        if changed { onSelectedJointChanged?(idx) }
    }
}

