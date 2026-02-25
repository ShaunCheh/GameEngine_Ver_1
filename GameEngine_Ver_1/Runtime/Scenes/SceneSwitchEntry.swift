import Foundation

/// A menu entry for switching/pushing scenes from `MenuScene`.
struct SceneSwitchEntry {
    /// Target scene id (must match the created scene's `sceneId`).
    let sceneId: String
    let title: String
    let makeScene: () -> GameScene
}

