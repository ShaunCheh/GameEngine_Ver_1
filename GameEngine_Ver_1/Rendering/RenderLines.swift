import simd

/// Depth behavior for debug line rendering.
enum RenderLineDepthMode: Equatable {
    /// Normal depth testing (occluded by meshes), no depth writes.
    case depthTest
    /// Overlay/debug mode: always draw on top, no depth writes.
    case overlay
}

/// A single debug line vertex in WORLD space.
struct RenderLineVertex: Equatable {
    var positionWorld: SIMD3<Float>
    var color: SIMD3<Float>

    init(positionWorld: SIMD3<Float>, color: SIMD3<Float>) {
        self.positionWorld = positionWorld
        self.color = color
    }
}

/// A batch of line vertices for rendering.
///
/// Convention:
/// - `vertices` is a flat list of vertices for `.line` primitives.
/// - The renderer will interpret each pair as one segment: (0,1), (2,3), ...
struct RenderLineBatch: Equatable {
    var vertices: [RenderLineVertex]
    var depthMode: RenderLineDepthMode

    init(vertices: [RenderLineVertex] = [], depthMode: RenderLineDepthMode = .depthTest) {
        self.vertices = vertices
        self.depthMode = depthMode
    }
}

