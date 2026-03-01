import Foundation

/// Minimal Editor stub runtime content.
///
/// Purpose:
/// - Provide a distinct `GameInstance` for the Editor slot so mode switching can be validated
///   (separate EngineRuntime instances, separate Presentation/Input/Renderer state).
/// - This is NOT the real editor architecture; it is a temporary stand-in for stage 2/3.
final class EditorStubGameInstance: GameInstance {
    private let impl: SceneStackGameInstance

    init() {
        let root = Nier2BSkeletonViewerScene()
        let entries: [SceneSwitchEntry] = [
            SceneSwitchEntry(
                sceneId: "scene.viewer.nier2b.skeleton",
                title: "Editor Stub: Character Skeleton",
                makeScene: { Nier2BSkeletonViewerScene() }
            ),
        ]
        self.impl = SceneStackGameInstance(rootScene: root, sceneEntries: entries)
    }

    func tickFrame(ctx: GameHostFrameContext) -> RenderFrame {
        impl.tickFrame(ctx: ctx)
    }

    func onFocusLost() {
        impl.onFocusLost()
    }
}

