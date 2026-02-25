import CoreGraphics
import Foundation

/// Per-scene stacking policy for SceneStack (Scheme B).
///
/// These flags control whether lower scenes are allowed to run and/or show through.
struct SceneStackPolicy: Equatable {
    /// If true, scenes below this one are allowed to update (simulation/animation/etc).
    var allowsUpdateBelow: Bool
    /// If true, scenes below this one are allowed to render (as background).
    var allowsRenderBelow: Bool
    /// If true, input is allowed to pass through to scenes below.
    var allowsInputBelow: Bool

    static func overlayMenuDefault() -> SceneStackPolicy {
        SceneStackPolicy(allowsUpdateBelow: true, allowsRenderBelow: true, allowsInputBelow: false)
    }

    static func fullScreenViewerDefault() -> SceneStackPolicy {
        SceneStackPolicy(allowsUpdateBelow: false, allowsRenderBelow: false, allowsInputBelow: false)
    }

    static func transparentOverlayDefault() -> SceneStackPolicy {
        SceneStackPolicy(allowsUpdateBelow: true, allowsRenderBelow: true, allowsInputBelow: false)
    }
}

/// Renderer-facing output for a scene in one frame.
///
/// SceneStack will pick one scene as the "base" for the main 3D pass, then append `extraPasses` from
/// higher scenes that are allowed to render.
struct SceneRenderOutput {
    var mainCamera: RenderCamera
    var mainLighting: RenderLightingRig
    var mainItems: [RenderItem]
    var mainDebugLineBatches: [RenderLineBatch]
    var extraPasses: [RenderPass]

    init(
        mainCamera: RenderCamera,
        mainLighting: RenderLightingRig,
        mainItems: [RenderItem],
        mainDebugLineBatches: [RenderLineBatch] = [],
        extraPasses: [RenderPass] = []
    ) {
        self.mainCamera = mainCamera
        self.mainLighting = mainLighting
        self.mainItems = mainItems
        self.mainDebugLineBatches = mainDebugLineBatches
        self.extraPasses = extraPasses
    }
}

/// Game scene abstraction (runtime-owned).
///
/// NOTE:
/// - We intentionally keep the interface close to existing `Nier2BScene` / `CubeDemoScene` shape.
/// - Scenes can still manage their own World, systems, and camera state internally.
protocol GameScene: AnyObject, DebugMenuSectionProviding {
    var sceneId: String { get }
    var sceneTitle: String { get }

    /// Stack policy for layering behavior. This is intended to be configurable per-scene.
    var policy: SceneStackPolicy { get set }

    /// Whether this scene wants FPS-style pointer capture (lock cursor to center).
    var wantsPointerLockedToCenter: Bool { get }

    /// Whether this scene wants the on-screen virtual controls overlay (iOS).
    ///
    /// This is intentionally scene-driven so gameplay can decide when to show/hide (e.g. only in third-person).
    var wantsVirtualController: Bool { get }

    /// Update scene state for one input snapshot.
    func update(input: InputSystem.InputSnapshot, viewportRectPxTopLeft: CGRect)

    /// Build renderer-facing output for this frame.
    func renderOutput(display: PresentationSystem.DisplayState, viewportLayout: ViewportSystem.ViewportLayout) -> SceneRenderOutput

    /// Hook: called when a MenuScene is pushed/popped above this scene.
    /// Default is no-op; scenes may use this to sync edge-triggered input history.
    func onMenuVisibilityChanged(isVisible: Bool, rawPressedKeys: Set<InputSystem.KeyCode>)
}

extension GameScene {
    func onMenuVisibilityChanged(isVisible: Bool, rawPressedKeys: Set<InputSystem.KeyCode>) {
        _ = isVisible
        _ = rawPressedKeys
    }

    var wantsVirtualController: Bool { false }
}

