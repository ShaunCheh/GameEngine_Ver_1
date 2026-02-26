import Foundation

struct DebugMenuSection {
    /// Stable unique identifier (used by navigation path).
    let id: String
    /// Display title (may be localized). Use `ImmediateUI` "##" suffix for stable widget IDs when rendering.
    let title: String
    /// Sort key (ascending).
    let order: Int
    /// Lazily build nodes each frame (closures capture live state).
    let nodes: () -> [DebugMenuNode]
}

struct DebugMenuOption {
    /// Stable unique identifier (stored as the enum value).
    let id: String
    /// Display title (may be localized).
    let title: String
}

enum DebugMenuNode {
    case page(id: String, title: String, children: [DebugMenuNode])
    case action(id: String, title: String, run: () -> Void)
    case toggleBool(id: String, title: String, get: () -> Bool, set: (Bool) -> Void)
    /// Single-select enum (radio-style): navigate into options, choose one.
    case selectOne(id: String, title: String, options: [DebugMenuOption], get: () -> String, set: (String) -> Void)
}

struct DebugMenuState {
    var isVisible: Bool = false
    /// Navigation path. Empty = root. First element is a section id, followed by page ids.
    var path: [String] = []

    var canGoBack: Bool { !path.isEmpty }

    mutating func resetNavigation() {
        path.removeAll(keepingCapacity: true)
    }

    mutating func push(_ id: String) {
        path.append(id)
    }

    mutating func pop() {
        if !path.isEmpty {
            path.removeLast()
        }
    }
}

