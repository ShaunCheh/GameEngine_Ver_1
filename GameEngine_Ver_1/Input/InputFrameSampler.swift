import Foundation
public final class InputFrameSampler: PInputEventSink {
    private let accumulator = InputAccumulator()

    public init() {
        print("InputFrameSampler init")
    }

    // platform backend / responder calls this
    public func ingest(event: ERawInputEvent) {
        print("InputFrameSampler ingest event: \(event)")
        accumulator.ingest(event)
    }

    // engine calls this on boundaries
    public func commit(clock: EInputClock, frameId: UInt64, timestamp: TimeInterval) -> InputSnapshot {
        accumulator.drainSnapshot(clock: clock, frameId: frameId, timestamp: timestamp)
    }

    public func resetAll() {
        accumulator.resetAll()
    }
}
