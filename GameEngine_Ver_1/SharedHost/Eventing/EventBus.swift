import Foundation

protocol Event {}

/// Marker protocol for events that should be deduplicated within a single `drain()` window.
/// If multiple events of the same concrete type are published before draining, only the first is queued.
protocol DeduplicatedEvent: Event {}

final class EventBus {
    private var queue: [Event] = []
    private var handlers: [ObjectIdentifier: [(Event) -> Void]] = [:]
    private var dedup: Set<ObjectIdentifier> = []

    func publish(_ e: Event) {
        if e is DeduplicatedEvent {
            let k = ObjectIdentifier(type(of: e))
            if dedup.contains(k) { return }
            dedup.insert(k)
        }
        queue.append(e)
    }

    func subscribe<E: Event>(_ type: E.Type, _ handler: @escaping (E) -> Void) {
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
