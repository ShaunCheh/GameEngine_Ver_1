/// Renderer-facing frame data.
///
/// Stage A:
/// - Introduce a single struct that can later carry camera/light/items/debug-draw in one value.
/// - Keep `Renderer` API unchanged for now; scenes can optionally build this and still pass
///   `.camera/.lighting/.items` into `Renderer.drawFrame(...)`.
struct RenderFrame {
    var camera: RenderCamera
    var lighting: RenderLightingRig
    var items: [RenderItem]
    /// Optional debug-draw line batches (WORLD space).
    var debugLineBatches: [RenderLineBatch]
    /// Optional UI overlay (window pixel space).
    var ui: RenderUIFrame?

    init(
        camera: RenderCamera,
        lighting: RenderLightingRig,
        items: [RenderItem],
        debugLineBatches: [RenderLineBatch] = [],
        ui: RenderUIFrame? = nil
    ) {
        self.camera = camera
        self.lighting = lighting
        self.items = items
        self.debugLineBatches = debugLineBatches
        self.ui = ui
    }
}

