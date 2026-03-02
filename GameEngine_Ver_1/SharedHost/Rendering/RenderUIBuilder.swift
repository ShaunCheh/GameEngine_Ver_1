import CoreGraphics
import simd

/// Lightweight UI draw-list builder (triangles) for Metal overlay.
///
/// Purpose:
/// - Build `RenderUIDrawList` without going through `ImmediateUI` (so we can implement multi-touch virtual controls).
/// - Reuse `CoreTextFontAtlas.solidUV` for filled shapes and `CoreTextFontAtlas.appendText` for labels.
struct RenderUIBuilder {
    private let solidUV: SIMD2<Float>
    private let fontAtlas: CoreTextFontAtlas?

    private(set) var vertices: [RenderUIVertex] = []
    private(set) var indices: [UInt32] = []

    init(fontAtlas: CoreTextFontAtlas?) {
        self.fontAtlas = fontAtlas
        self.solidUV = fontAtlas?.solidUV ?? SIMD2<Float>(0, 0)
    }

    var isEmpty: Bool { vertices.isEmpty || indices.isEmpty }

    mutating func addFilledRect(_ rect: CGRect, color: SIMD4<Float>) {
        guard rect.width > 0, rect.height > 0 else { return }

        let x0 = Float(rect.minX), y0 = Float(rect.minY)
        let x1 = Float(rect.maxX), y1 = Float(rect.maxY)
        let base = UInt32(vertices.count)

        vertices.append(RenderUIVertex(posPx: SIMD2<Float>(x0, y0), uv: solidUV, color: color))
        vertices.append(RenderUIVertex(posPx: SIMD2<Float>(x1, y0), uv: solidUV, color: color))
        vertices.append(RenderUIVertex(posPx: SIMD2<Float>(x1, y1), uv: solidUV, color: color))
        vertices.append(RenderUIVertex(posPx: SIMD2<Float>(x0, y1), uv: solidUV, color: color))
        indices.append(contentsOf: [base, base + 1, base + 2, base, base + 2, base + 3])
    }

    mutating func addStrokeRect(_ rect: CGRect, color: SIMD4<Float>, thickness: CGFloat) {
        let t = max(1, thickness)
        // Top
        addFilledRect(CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: t), color: color)
        // Bottom
        addFilledRect(CGRect(x: rect.minX, y: rect.maxY - t, width: rect.width, height: t), color: color)
        // Left
        addFilledRect(CGRect(x: rect.minX, y: rect.minY, width: t, height: rect.height), color: color)
        // Right
        addFilledRect(CGRect(x: rect.maxX - t, y: rect.minY, width: t, height: rect.height), color: color)
    }

    /// Draw a 2D line segment as a thin quad (screen-space).
    mutating func addLineSegment(from a: CGPoint, to b: CGPoint, thickness: CGFloat, color: SIMD4<Float>) {
        let t = max(1, thickness)
        let dx = b.x - a.x
        let dy = b.y - a.y
        let len2 = dx * dx + dy * dy
        if len2 < 0.25 { return }
        let len = sqrt(len2)
        let nx = -dy / len
        let ny = dx / len
        let hx = nx * (t * 0.5)
        let hy = ny * (t * 0.5)

        let p0 = CGPoint(x: a.x - hx, y: a.y - hy)
        let p1 = CGPoint(x: a.x + hx, y: a.y + hy)
        let p2 = CGPoint(x: b.x + hx, y: b.y + hy)
        let p3 = CGPoint(x: b.x - hx, y: b.y - hy)

        let base = UInt32(vertices.count)
        vertices.append(RenderUIVertex(posPx: SIMD2<Float>(Float(p0.x), Float(p0.y)), uv: solidUV, color: color))
        vertices.append(RenderUIVertex(posPx: SIMD2<Float>(Float(p1.x), Float(p1.y)), uv: solidUV, color: color))
        vertices.append(RenderUIVertex(posPx: SIMD2<Float>(Float(p2.x), Float(p2.y)), uv: solidUV, color: color))
        vertices.append(RenderUIVertex(posPx: SIMD2<Float>(Float(p3.x), Float(p3.y)), uv: solidUV, color: color))
        indices.append(contentsOf: [base, base + 1, base + 2, base, base + 2, base + 3])
    }

    mutating func addFilledCircle(centerPx c: CGPoint, radiusPx r: CGFloat, color: SIMD4<Float>, segments: Int = 28) {
        let seg = max(8, segments)
        let rr = max(0.5, r)

        let base = UInt32(vertices.count)
        vertices.append(RenderUIVertex(
            posPx: SIMD2<Float>(Float(c.x), Float(c.y)),
            uv: solidUV,
            color: color
        ))

        // Ring vertices (seg+1 to close).
        for i in 0...seg {
            let t = Double(i) / Double(seg) * (Double.pi * 2.0)
            let x = c.x + CGFloat(cos(t)) * rr
            let y = c.y + CGFloat(sin(t)) * rr
            vertices.append(RenderUIVertex(
                posPx: SIMD2<Float>(Float(x), Float(y)),
                uv: solidUV,
                color: color
            ))
        }

        // Triangle fan: (center, i, i+1)
        for i in 0..<seg {
            let i0 = base
            let i1 = base + 1 + UInt32(i)
            let i2 = base + 2 + UInt32(i)
            indices.append(contentsOf: [i0, i1, i2])
        }
    }

    mutating func addText(_ text: String, topLeftPx: CGPoint, color: SIMD4<Float>) {
        guard let fontAtlas else { return }
        fontAtlas.appendText(text, topLeftPx: topLeftPx, color: color, vertices: &vertices, indices: &indices)
    }

    mutating func addCenteredText(_ text: String, centerPx: CGPoint, color: SIMD4<Float>) {
        guard let fontAtlas else { return }
        let size = fontAtlas.measure(text: text)
        let topLeft = CGPoint(x: centerPx.x - size.width * 0.5,
                              y: centerPx.y - size.height * 0.5)
        addText(text, topLeftPx: topLeft, color: color)
    }

    func finishDrawList() -> RenderUIDrawList {
        guard !vertices.isEmpty, !indices.isEmpty else { return RenderUIDrawList() }
        return RenderUIDrawList(
            vertices: vertices,
            indices: indices,
            cmds: [RenderUIDrawCmd(indexOffset: 0, indexCount: indices.count, scissorRectPxTopLeft: nil)]
        )
    }
}

