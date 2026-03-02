import Foundation

/// Deferred stack mutation requests from scenes / runtime.
enum SceneStackAction {
    case push(GameScene)
    case pop
    case popToRoot
    case removeAll(where: (GameScene) -> Bool)
}

/// A stack of scenes (Scheme B).
///
/// - Root scene is always kept (cannot be popped).
/// - Mutations are deferred (applied after the current frame) to avoid mid-frame iteration hazards.
final class SceneStack {
    private(set) var scenes: [GameScene]
    private var pending: [SceneStackAction] = []

    init(root: GameScene) {
        self.scenes = [root]
    }

    var top: GameScene { scenes.last! }

    /// Topmost scene that is NOT a MenuScene (used as "current gameplay scene").
    var topNonMenu: GameScene {
        for s in scenes.reversed() {
            if s.sceneId != MenuScene.sceneIdStatic { return s }
        }
        return scenes.first!
    }

    func contains(sceneId: String) -> Bool {
        scenes.contains(where: { $0.sceneId == sceneId })
    }

    func enqueue(_ action: SceneStackAction) {
        pending.append(action)
    }

    func applyPendingActions() {
        guard !pending.isEmpty else { return }
        let actions = pending
        pending.removeAll(keepingCapacity: true)

        for a in actions {
            switch a {
            case .push(let s):
                scenes.append(s)

            case .pop:
                if scenes.count > 1 {
                    scenes.removeLast()
                }

            case .popToRoot:
                if scenes.count > 1 {
                    scenes.removeSubrange(1..<scenes.count)
                }

            case .removeAll(let pred):
                if scenes.count > 1 {
                    let root = scenes[0]
                    scenes = [root] + scenes.dropFirst().filter { !pred($0) }
                }
            }
        }
    }

    // MARK: - Per-frame scene sets

    /// Scenes that should update this frame, in bottom-to-top order.
    func updateScenes() -> [GameScene] {
        var out: [GameScene] = []
        out.reserveCapacity(scenes.count)

        for s in scenes.reversed() {
            out.append(s)
            if !s.policy.allowsUpdateBelow {
                break
            }
        }
        return out.reversed()
    }

    /// Scenes that should render this frame, in bottom-to-top order.
    func renderScenes() -> [GameScene] {
        var out: [GameScene] = []
        out.reserveCapacity(scenes.count)

        for s in scenes.reversed() {
            out.append(s)
            if !s.policy.allowsRenderBelow {
                break
            }
        }
        return out.reversed()
    }

    /// Returns whether scenes below `index` should receive input.
    func isInputBlockedBelow(index: Int) -> Bool {
        guard index >= 0, index < scenes.count else { return true }
        if index == scenes.count - 1 { return false }
        for j in (index + 1)..<scenes.count {
            if !scenes[j].policy.allowsInputBelow {
                return true
            }
        }
        return false
    }
}

