import CoreGraphics
import Foundation

/// Simple placeholder scenes for demonstrating SceneStack switching.
///
/// For now these reuse `CubeDemoScene` to ensure something visibly changes when switching.
final class PlaceholderViewerScene: GameScene {
    let sceneId: String
    let sceneTitle: String

    var policy: SceneStackPolicy

    private let inner = CubeDemoScene()

    init(id: String, title: String, policy: SceneStackPolicy = .fullScreenViewerDefault()) {
        self.sceneId = id
        self.sceneTitle = title
        self.policy = policy
    }

    var wantsPointerLockedToCenter: Bool { inner.wantsPointerLockedToCenter }

    func update(input: InputSystem.InputSnapshot, viewportRectPxTopLeft: CGRect, assets: AssetManager) {
        inner.update(input: input, viewportRectPxTopLeft: viewportRectPxTopLeft, assets: assets)
    }

    func renderOutput(display: PresentationSystem.DisplayState, viewportLayout: ViewportSystem.ViewportLayout) -> SceneRenderOutput {
        _ = display
        _ = viewportLayout
        return SceneRenderOutput(
            mainCamera: inner.renderCamera,
            mainLighting: inner.renderLighting,
            mainItems: inner.renderItems,
            mainDebugLineBatches: inner.renderDebugLineBatches,
            extraPasses: []
        )
    }

    func debugMenuSections() -> [DebugMenuSection] {
        [
            DebugMenuSection(
                id: "\(sceneId).policy",
                title: "策略 / Policy",
                order: 10,
                nodes: { [weak self] in
                    guard let self else { return [] }
                    return [
                        .toggleBool(
                            id: "\(self.sceneId).policy.updateBelow",
                            title: "下层更新 / Update Below",
                            get: { self.policy.allowsUpdateBelow },
                            set: { self.policy.allowsUpdateBelow = $0 }
                        ),
                        .toggleBool(
                            id: "\(self.sceneId).policy.renderBelow",
                            title: "下层渲染 / Render Below",
                            get: { self.policy.allowsRenderBelow },
                            set: { self.policy.allowsRenderBelow = $0 }
                        ),
                        .toggleBool(
                            id: "\(self.sceneId).policy.inputBelow",
                            title: "下层输入 / Input Below",
                            get: { self.policy.allowsInputBelow },
                            set: { self.policy.allowsInputBelow = $0 }
                        ),
                    ]
                }
            )
        ]
    }
}

