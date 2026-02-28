import CoreGraphics
import Foundation
import simd

/// Menu scene (push/pop) that renders an immediate-mode UI overlay.
///
/// Design:
/// - This scene is intended to sit on top of gameplay scenes.
/// - It blocks input to scenes below by default, but allows update+render below (configurable via `policy`).
final class MenuScene: GameScene {
    static let sceneIdStatic = "scene.menu"

    let sceneId: String = MenuScene.sceneIdStatic
    let sceneTitle: String = "菜单 / Menu"

    var policy: SceneStackPolicy = .overlayMenuDefault()

    /// Internal navigation state for the debug menu renderer.
    var debugMenuState = DebugMenuState(isVisible: true, path: [])

    /// Whether this menu wants to show the dim background overlay.
    var wantsDimBackground: Bool = true

    // MARK: - GameScene

    var wantsPointerLockedToCenter: Bool { false }

    func buildOverlayUI(ctx: SceneOverlayUIContext) -> RenderUIDrawList? {
        buildUI(ui: ctx.ui, ctx: BuildContext(
            display: ctx.display,
            windowSizePx: ctx.windowSizePx,
            rawPressedKeys: ctx.rawInput.pressedKeys,
            assets: ctx.assets,
            currentScene: ctx.currentScene,
            sceneStackDepth: ctx.sceneStackDepth,
            entries: ctx.sceneEntries,
            enqueue: ctx.enqueue,
            requestOrientationLock: ctx.requestOrientationLock
        ))
        return nil
    }

    func update(input: InputSystem.InputSnapshot, viewportRectPxTopLeft: CGRect, assets: AssetManager) {
        _ = input
        _ = viewportRectPxTopLeft
        _ = assets
        // Menu interaction is handled during UI build (ImmediateUI), not here.
    }

    func renderOutput(display: PresentationSystem.DisplayState, viewportLayout: ViewportSystem.ViewportLayout) -> SceneRenderOutput {
        // Menu scene itself does not render 3D; it relies on UI overlay.
        _ = display
        let dummyCam = RenderCamera(viewMatrix: matrix_identity_float4x4, lens: PerspectiveLens())
        return SceneRenderOutput(
            mainCamera: dummyCam,
            mainLighting: .headlightPoint(),
            mainItems: [],
            mainDebugLineBatches: [],
            extraPasses: []
        )
    }

    func debugMenuSections() -> [DebugMenuSection] { [] }

    // MARK: - UI build

    struct BuildContext {
        let display: PresentationSystem.DisplayState
        let windowSizePx: CGSize
        let rawPressedKeys: Set<InputSystem.KeyCode>

        /// Centralized asset system (Scheme C).
        let assets: AssetManager

        let currentScene: GameScene
        let sceneStackDepth: Int
        let entries: [SceneSwitchEntry]

        /// Stack mutations (deferred).
        let enqueue: (SceneStackAction) -> Void

        /// Platform request: orientation lock (immediate effect).
        let requestOrientationLock: (PresentationSystem.OrientationLock) -> Void
    }

    func buildUI(ui: ImmediateUI, ctx: BuildContext) {
        let s = max(1.0, ctx.display.scale)

        if wantsDimBackground {
            ui.dimBackground()
        }

        // Centered panel for now.
        let panelW = min(ctx.windowSizePx.width - (40 * s), 520 * s)
        let panelH = min(ctx.windowSizePx.height - (40 * s), 360 * s)
        let panelX = max(20 * s, (ctx.windowSizePx.width - panelW) * 0.5)
        let panelY = max(20 * s, (ctx.windowSizePx.height - panelH) * 0.5)
        let panel = CGRect(x: panelX, y: panelY, width: panelW, height: panelH)

        // Sections:
        // - Scene switching (global)
        // - Current scene debug sections
        var sections: [DebugMenuSection] = []
        sections.reserveCapacity(1 + ctx.currentScene.debugMenuSections().count)

        sections.append(DebugMenuSection(
            id: "menu.scenes",
            title: "场景 / Scenes",
            order: 0,
            nodes: { [entries = ctx.entries, enqueue = ctx.enqueue] in
                var nodes: [DebugMenuNode] = []
                nodes.reserveCapacity(entries.count + 3)

                nodes.append(.action(
                    id: "menu.action.popToRoot",
                    title: "回到主世界 / Back to Main",
                    run: {
                        enqueue(.pop)       // close menu
                        enqueue(.popToRoot) // pop gameplay scenes
                    }
                ))

                nodes.append(.action(
                    id: "menu.action.popScene",
                    title: "返回上一个Scene / Pop Scene",
                    run: {
                        enqueue(.pop) // close menu
                        enqueue(.pop) // pop the current top scene (root is protected)
                    }
                ))

                for e in entries {
                    nodes.append(.action(
                        id: "menu.scene.\(e.sceneId)",
                        title: e.title,
                        run: {
                            enqueue(.pop) // close menu first
                            enqueue(.removeAll(where: { $0.sceneId == e.sceneId }))
                            enqueue(.push(e.makeScene()))
                        }
                    ))
                }

                return nodes
            }
        ))

#if os(iOS)
        sections.append(DebugMenuSection(
            id: "platform.ios",
            title: "平台 / Platform",
            order: 10,
            nodes: { [requestOrientationLock = ctx.requestOrientationLock, enqueue = ctx.enqueue] in
                [
                    .toggleBool(
                        id: "platform.ios.forceLandscapeOnLaunch",
                        title: "启动强制横屏 / Force Landscape on Launch",
                        get: { IOSOrientationPolicy.forceLandscapeOnLaunch },
                        set: { newValue in
                            IOSOrientationPolicy.forceLandscapeOnLaunch = newValue
                            requestOrientationLock(newValue ? .landscapeOnly : .unlock)
                        }
                    ),
                    .action(
                        id: "platform.ios.virtualControlsLayoutEditor",
                        title: "虚拟按键布局编辑器 / Virtual Controls Layout",
                        run: {
                            enqueue(.pop) // close menu
                            enqueue(.push(VirtualControlsLayoutEditorScene()))
                        }
                    ),
                ]
            }
        ))
#endif

        sections.append(contentsOf: ctx.currentScene.debugMenuSections())
        sections.sort {
            if $0.order != $1.order { return $0.order < $1.order }
            if $0.title != $1.title { return $0.title < $1.title }
            return $0.id < $1.id
        }

        let title = DebugMenuRenderer.currentTitle(sections: sections, state: &debugMenuState)
        ui.beginMenuPanel(title: "\(title)##menu.panel", rectPx: panel)

        // Close menu (pop self).
        if ui.button("关闭 / Close##menu.action.close") {
            ctx.enqueue(.pop)
            // Keep existing behavior: scene sync happens in EngineRuntime after actions are applied.
        }

        // Simple status line.
        _ = ui.button("当前Scene: \(ctx.currentScene.sceneTitle)##menu.info.currentScene", widthPx: panelW - ui.style.padding * 2)
        _ = ui.button("StackDepth: \(ctx.sceneStackDepth)##menu.info.stackDepth", widthPx: panelW - ui.style.padding * 2)

        ui.beginScrollRegionToPanelBottom("菜单内容滚动##menu.scroll.body", axis: [.y])
        DebugMenuRenderer.renderContents(ui: ui, sections: sections, state: &debugMenuState)
        ui.endScrollRegion()
        ui.endPanel()
    }
}

