import simd

/// Grid debug draw component (currently only world XY plane).
struct GridComponent: Equatable {
    var enabled: Bool

    /// Half-extent in world units (grid spans [-halfExtent, +halfExtent]).
    var halfExtent: Float
    /// Minor line spacing in world units.
    var spacing: Float
    /// Every Nth line is "major". Use 0 or less to disable major lines.
    var majorEvery: Int

    /// Unlit vertex colors.
    var minorColor: SIMD3<Float>
    var majorColor: SIMD3<Float>

    /// Depth behavior when rendering the grid lines.
    var depthMode: RenderLineDepthMode

    /// Small offset along +Z to reduce z-fighting with geometry on z=0.
    var zOffset: Float

    init(
        enabled: Bool = true,
        halfExtent: Float = 10,
        spacing: Float = 1,
        majorEvery: Int = 5,
        minorColor: SIMD3<Float> = SIMD3<Float>(0, 0, 0),
        majorColor: SIMD3<Float> = SIMD3<Float>(0, 0, 0),
        depthMode: RenderLineDepthMode = .depthTest,
        zOffset: Float = 0
    ) {
        self.enabled = enabled
        self.halfExtent = halfExtent
        self.spacing = spacing
        self.majorEvery = majorEvery
        self.minorColor = minorColor
        self.majorColor = majorColor
        self.depthMode = depthMode
        self.zOffset = zOffset
    }
}

/// Debug draw component storage + system output for renderer.
struct DebugDrawStore {
    /// Grid components (0..N).
    var grids: [EntityId: GridComponent] = [:]

    /// System output (per frame): line batches in WORLD space.
    var lineBatches: [RenderLineBatch] = []
}

