/// Renderer-facing frame data.
///
/// Stage A:
/// - Introduce a single struct that can later carry camera/light/items/debug-draw in one value.
/// - Keep `Renderer` API unchanged for now; scenes can optionally build this and still pass
///   `.camera/.lighting/.items` into `Renderer.drawFrame(...)`.
import CoreGraphics
import simd

/// A 3D render pass into a sub-rect of the window (pixel space, top-left origin).
///
/// Used for multi-camera previews (e.g. menu model 3-view) without changing the UI overlay pipeline.
struct RenderPass {
    /// Pixel rect in a top-left origin coordinate (y down), matching UI and `ViewportSystem`.
    var rectPxTopLeft: CGRect
    var camera: RenderCamera
    var lighting: RenderLightingRig
    var items: [RenderItem]
    /// Optional debug-draw line batches (WORLD space) for this pass.
    var debugLineBatches: [RenderLineBatch]

    init(
        rectPxTopLeft: CGRect,
        camera: RenderCamera,
        lighting: RenderLightingRig,
        items: [RenderItem],
        debugLineBatches: [RenderLineBatch] = []
    ) {
        self.rectPxTopLeft = rectPxTopLeft
        self.camera = camera
        self.lighting = lighting
        self.items = items
        self.debugLineBatches = debugLineBatches
    }
}

struct RenderFrame {
    var camera: RenderCamera
    var lighting: RenderLightingRig
    var items: [RenderItem]
    /// Optional screen-space outline overlay request (drawn after 3D items, before UI).
    var outline: RenderOutlineRequest?
    /// Optional debug-draw line batches (WORLD space).
    var debugLineBatches: [RenderLineBatch]
    /// Optional extra 3D passes (sub-rects with their own cameras), drawn after the main viewports.
    var extraPasses: [RenderPass]
    /// Optional UI overlay (window pixel space).
    var ui: RenderUIFrame?

    init(
        camera: RenderCamera,
        lighting: RenderLightingRig,
        items: [RenderItem],
        outline: RenderOutlineRequest? = nil,
        debugLineBatches: [RenderLineBatch] = [],
        extraPasses: [RenderPass] = [],
        ui: RenderUIFrame? = nil
    ) {
        self.camera = camera
        self.lighting = lighting
        self.items = items
        self.outline = outline
        self.debugLineBatches = debugLineBatches
        self.extraPasses = extraPasses
        self.ui = ui
    }
}

/// A request to draw a screen-space outline around a single mesh.
///
/// Notes:
/// - The outline is an overlay effect (not geometric wireframe).
/// - Thickness is specified in SCREEN pixels.
struct RenderOutlineRequest: Equatable {
    var mesh: RenderMeshResource
    var modelMatrix: simd_float4x4
    var color: SIMD3<Float>
    var thicknessPx: Int
}

