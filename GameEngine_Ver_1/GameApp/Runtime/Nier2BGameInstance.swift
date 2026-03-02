import Foundation

/// Concrete game instance for the current app (Nier2B main world + viewer scenes).
final class Nier2BGameInstance: GameInstance {
    private let impl: SceneStackGameInstance
    #if DEBUG
    private var debugTickCounter: UInt64 = 0
    #endif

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
        #if DEBUG
        debugTickCounter &+= 1
        // Purpose: lightweight heartbeat to confirm Game tick is advancing.
        // Note: throttle logs to avoid spamming the console.
        if (debugTickCounter % 60) == 0 {
            print("[GameTick] Nier2BGameInstance tick=\(debugTickCounter) inputSerial=\(ctx.rawInput.serial)")
        }
        #endif
        return impl.tickFrame(ctx: ctx)
    }

    func onFocusLost() {
        impl.onFocusLost()
    }
}

