import Foundation

protocol DebugMenuSectionProviding: AnyObject {
    func debugMenuSections() -> [DebugMenuSection]
}

final class DebugMenuRegistry {
    private var providers: [ObjectIdentifier: DebugMenuSectionProviding] = [:]

    func register(provider: DebugMenuSectionProviding) {
        providers[ObjectIdentifier(provider)] = provider
    }

    func unregister(provider: DebugMenuSectionProviding) {
        providers.removeValue(forKey: ObjectIdentifier(provider))
    }

    func sections() -> [DebugMenuSection] {
        let all = providers.values.flatMap { $0.debugMenuSections() }
        return all.sorted {
            if $0.order != $1.order { return $0.order < $1.order }
            if $0.title != $1.title { return $0.title < $1.title }
            return $0.id < $1.id
        }
    }
}

