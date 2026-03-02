import CoreGraphics
import Metal
import simd

/// Renderer-facing UI primitives (ImGui-like immediate UI).
///
/// Coordinate conventions:
/// - `posPx`: window pixel space, origin at top-left, y down-positive.
/// - `uv`: normalized atlas coordinates in [0,1], origin at top-left (Metal convention).
/// - Colors are linear floats in [0,1].
struct RenderUIVertex: Equatable {
    var posPx: SIMD2<Float>
    var uv: SIMD2<Float>
    var color: SIMD4<Float>

    init(posPx: SIMD2<Float>, uv: SIMD2<Float>, color: SIMD4<Float>) {
        self.posPx = posPx
        self.uv = uv
        self.color = color
    }
}

/// A draw command into a `RenderUIDrawList`.
///
/// Indices are interpreted as triangles.
struct RenderUIDrawCmd: Equatable {
    var indexOffset: Int
    var indexCount: Int
    /// Optional clipping rect in window pixel space (top-left origin, y down).
    var scissorRectPxTopLeft: CGRect?

    init(indexOffset: Int, indexCount: Int, scissorRectPxTopLeft: CGRect? = nil) {
        self.indexOffset = indexOffset
        self.indexCount = indexCount
        self.scissorRectPxTopLeft = scissorRectPxTopLeft
    }
}

/// A single UI draw list for one frame.
struct RenderUIDrawList: Equatable {
    var vertices: [RenderUIVertex]
    var indices: [UInt32]
    var cmds: [RenderUIDrawCmd]

    init(vertices: [RenderUIVertex] = [], indices: [UInt32] = [], cmds: [RenderUIDrawCmd] = []) {
        self.vertices = vertices
        self.indices = indices
        self.cmds = cmds
    }

    var isEmpty: Bool { vertices.isEmpty || indices.isEmpty || cmds.isEmpty }
}

/// Optional UI overlay payload for a single `RenderFrame`.
struct RenderUIFrame {
    var drawList: RenderUIDrawList
    var atlasTexture: MTLTexture

    init(drawList: RenderUIDrawList, atlasTexture: MTLTexture) {
        self.drawList = drawList
        self.atlasTexture = atlasTexture
    }
}

extension RenderUIDrawList {
    /// Append another UI draw list (rebase vertices/indices/cmd offsets).
    ///
    /// - Important: This preserves the other list's draw order by appending its cmds after the current cmds.
    mutating func append(_ other: RenderUIDrawList) {
        guard !other.vertices.isEmpty, !other.indices.isEmpty, !other.cmds.isEmpty else { return }

        let vertexBase = UInt32(vertices.count)
        let indexBase = indices.count

        vertices.append(contentsOf: other.vertices)
        indices.append(contentsOf: other.indices.map { $0 &+ vertexBase })

        for c in other.cmds {
            cmds.append(RenderUIDrawCmd(
                indexOffset: indexBase + c.indexOffset,
                indexCount: c.indexCount,
                scissorRectPxTopLeft: c.scissorRectPxTopLeft
            ))
        }
    }

    static func merged(_ a: RenderUIDrawList, _ b: RenderUIDrawList) -> RenderUIDrawList {
        var out = a
        out.append(b)
        return out
    }
}

