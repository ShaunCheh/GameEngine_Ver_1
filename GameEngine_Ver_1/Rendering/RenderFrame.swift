/// Renderer-facing frame data.
///
/// Stage A:
/// - Introduce a single struct that can later carry camera/light/items/debug-draw in one value.
/// - Keep `Renderer` API unchanged for now; scenes can optionally build this and still pass
///   `.camera/.lighting/.items` into `Renderer.drawFrame(...)`.
struct RenderFrame: Equatable {
    var camera: RenderCamera
    var lighting: RenderLightingRig
    var items: [RenderItem]
    /// Optional debug-draw line batches (WORLD space).
    var debugLineBatches: [RenderLineBatch]

    init(
        camera: RenderCamera,
        lighting: RenderLightingRig,
        items: [RenderItem],
        debugLineBatches: [RenderLineBatch] = []
    ) {
        self.camera = camera
        self.lighting = lighting
        self.items = items
        self.debugLineBatches = debugLineBatches
    }
}

