import CoreGraphics
import Foundation
import simd

/// A three-view (front/side/top) orthographic scene for Nier2B world content.
///
/// This scene is designed to be pushed on top of the main world via SceneStack.
final class Nier2BThreeViewScene: GameScene {
    let sceneId: String = "scene.nier2b.threeView"
    let sceneTitle: String = "三视图 / 3-View"

    var policy: SceneStackPolicy

    private weak var mainWorld: Nier2BScene?

    // Tunables
    var halfHeightWorld: Float = 1.25
    var nearZ: Float = 0.01
    var farZ: Float = 200.0
    var viewDistance: Float = 6.0

    init(mainWorld: Nier2BScene, policy: SceneStackPolicy = SceneStackPolicy(allowsUpdateBelow: true, allowsRenderBelow: false, allowsInputBelow: false)) {
        self.mainWorld = mainWorld
        self.policy = policy
    }

    var wantsPointerLockedToCenter: Bool { false }

    func update(input: InputSystem.InputSnapshot, viewportRectPxTopLeft: CGRect, assets: AssetManager) {
        _ = input
        _ = viewportRectPxTopLeft
        _ = assets
    }

    func renderOutput(display: PresentationSystem.DisplayState, viewportLayout: ViewportSystem.ViewportLayout) -> SceneRenderOutput {
        let windowPx = viewportLayout.windowPixelSize
        let safe = display.safeAreaInsets
        let s = max(1.0, display.scale)

        // Compute a usable full-screen rect in pixels.
        let safeLeftPx = safe.left * s
        let safeRightPx = safe.right * s
        let safeTopPx = safe.top * s
        let safeBottomPx = safe.bottom * s

        let marginPx: CGFloat = 16 * s
        let gapPx: CGFloat = 10 * s

        let usableX = safeLeftPx + marginPx
        let usableY = safeTopPx + marginPx
        let usableW = max(1, windowPx.width - usableX - safeRightPx - marginPx)
        let usableH = max(1, windowPx.height - usableY - safeBottomPx - marginPx)

        let colW = max(1, (usableW - gapPx * 2) / 3)
        let rectFront = CGRect(x: usableX, y: usableY, width: colW, height: usableH)
        let rectSide = CGRect(x: usableX + colW + gapPx, y: usableY, width: colW, height: usableH)
        let rectTop = CGRect(x: usableX + (colW + gapPx) * 2, y: usableY, width: colW, height: usableH)

        let focus = mainWorld?.menuPreviewFocusWorld ?? SIMD3<Float>(0, 0, 0)
        let items = mainWorld?.renderItems ?? []
        let lighting = mainWorld?.renderLighting ?? .headlightPoint()

        let lens = OrthographicLens(halfHeightWorld: halfHeightWorld, nearZ: nearZ, farZ: farZ)

        let camFront = RenderCamera(
            viewMatrix: simd_float4x4.lookAtRH(eye: focus + SIMD3<Float>(0, viewDistance, 0), center: focus, up: SIMD3<Float>(0, 0, 1)),
            lens: .orthographic(lens)
        )
        let camSide = RenderCamera(
            viewMatrix: simd_float4x4.lookAtRH(eye: focus + SIMD3<Float>(viewDistance, 0, 0), center: focus, up: SIMD3<Float>(0, 0, 1)),
            lens: .orthographic(lens)
        )
        let camTop = RenderCamera(
            viewMatrix: simd_float4x4.lookAtRH(eye: focus + SIMD3<Float>(0, 0, viewDistance), center: focus, up: SIMD3<Float>(0, 1, 0)),
            lens: .orthographic(lens)
        )

        let extra: [RenderPass] = [
            RenderPass(rectPxTopLeft: rectFront, camera: camFront, lighting: lighting, items: items, debugLineBatches: []),
            RenderPass(rectPxTopLeft: rectSide, camera: camSide, lighting: lighting, items: items, debugLineBatches: []),
            RenderPass(rectPxTopLeft: rectTop, camera: camTop, lighting: lighting, items: items, debugLineBatches: []),
        ]

        // Base pass intentionally left empty; rendering is driven by extra passes.
        let dummyCam = RenderCamera(viewMatrix: matrix_identity_float4x4, lens: PerspectiveLens())
        return SceneRenderOutput(
            mainCamera: dummyCam,
            mainLighting: lighting,
            mainItems: [],
            mainDebugLineBatches: [],
            extraPasses: extra
        )
    }

    func debugMenuSections() -> [DebugMenuSection] {
        [
            DebugMenuSection(
                id: "threeview.info",
                title: "三视图 / 3-View",
                order: 10,
                nodes: { [weak self] in
                    guard let self else { return [] }
                    return [
                        .toggleBool(
                            id: "threeview.policy.updateBelow",
                            title: "下层更新 / Update Below",
                            get: { self.policy.allowsUpdateBelow },
                            set: { self.policy.allowsUpdateBelow = $0 }
                        ),
                        .toggleBool(
                            id: "threeview.policy.renderBelow",
                            title: "下层渲染 / Render Below",
                            get: { self.policy.allowsRenderBelow },
                            set: { self.policy.allowsRenderBelow = $0 }
                        ),
                    ]
                }
            )
        ]
    }
}

