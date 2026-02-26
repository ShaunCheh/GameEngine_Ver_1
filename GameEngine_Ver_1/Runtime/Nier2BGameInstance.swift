import Foundation

/// Concrete game instance for the current app (Nier2B main world + viewer scenes).
final class Nier2BGameInstance: GameInstance {
    private let impl: SceneStackGameInstance

    init() {
        let mainWorldScene = Nier2BScene()

        let entries: [SceneSwitchEntry] = [
            SceneSwitchEntry(
                sceneId: "scene.nier2b.threeView",
                title: "三视图 / 3-View",
                makeScene: { [mainWorldScene] in
                    Nier2BThreeViewScene(mainWorld: mainWorldScene)
                }
            ),
            SceneSwitchEntry(
                sceneId: "scene.viewer.nier2b.skeleton",
                title: "角色骨架 / Character Skeleton",
                makeScene: {
                    Nier2BSkeletonViewerScene()
                }
            ),
            SceneSwitchEntry(
                sceneId: "scene.viewer.weapon",
                title: "武器展示 / Weapon Viewer (占位)",
                makeScene: {
                    PlaceholderViewerScene(id: "scene.viewer.weapon", title: "武器展示 / Weapon Viewer")
                }
            ),
            SceneSwitchEntry(
                sceneId: "scene.viewer.map",
                title: "地图展示 / Map Viewer (占位)",
                makeScene: {
                    PlaceholderViewerScene(id: "scene.viewer.map", title: "地图展示 / Map Viewer")
                }
            ),
        ]

        self.impl = SceneStackGameInstance(rootScene: mainWorldScene, sceneEntries: entries)
    }

    func tickFrame(ctx: GameHostFrameContext) -> RenderFrame {
        impl.tickFrame(ctx: ctx)
    }

    func onFocusLost() {
        impl.onFocusLost()
    }
}

