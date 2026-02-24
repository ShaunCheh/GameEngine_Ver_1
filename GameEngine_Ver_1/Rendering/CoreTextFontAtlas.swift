import CoreGraphics
import CoreText
import Foundation
import Metal
import simd

/// Dynamic glyph atlas backed by CoreText (Unicode).
///
/// Intent:
/// - Provide a simple way to draw Unicode text in a Metal UI overlay without shipping a prebuilt font texture.
/// - Use CoreText shaping per draw call (CTLine/CTRun), and lazily rasterize missing glyphs into an `r8Unorm` atlas.
final class CoreTextFontAtlas {
    struct GlyphEntry: Equatable {
        /// Normalized UV range in atlas texture (origin: top-left).
        var uvMin: SIMD2<Float>
        var uvMax: SIMD2<Float>
        /// Glyph bounding box in font space (pixels), relative to baseline, y-up (CoreText convention).
        var bounds: CGRect
    }

    private struct GlyphKey: Hashable {
        var fontPostScriptName: String
        var fontSizePxRounded: Int
        var glyph: UInt16
    }

    private let device: MTLDevice
    private let atlasWidthPx: Int
    private let atlasHeightPx: Int
    private let paddingPx: Int

    private var fontSizePx: CGFloat
    private var baseFont: CTFont

    private var texture_: MTLTexture
    private var bytes: [UInt8]
    private var ctx: CGContext

    private var penX: Int = 0
    private var penY: Int = 0
    private var rowH: Int = 0

    private var cache: [GlyphKey: GlyphEntry] = [:]
    private var negativeCache: Set<GlyphKey> = []

    /// UV for a 1x1 solid white texel in the atlas (used for filled rects).
    private(set) var solidUV: SIMD2<Float>

    init(
        device: MTLDevice,
        atlasWidthPx: Int = 2048,
        atlasHeightPx: Int = 2048,
        paddingPx: Int = 1,
        fontSizePx: CGFloat = 28
    ) {
        self.device = device
        self.atlasWidthPx = max(64, atlasWidthPx)
        self.atlasHeightPx = max(64, atlasHeightPx)
        self.paddingPx = max(1, paddingPx)
        self.fontSizePx = max(4, fontSizePx)

        self.baseFont = CoreTextFontAtlas.makeSystemFont(sizePx: self.fontSizePx)

        self.bytes = Array(repeating: 0, count: self.atlasWidthPx * self.atlasHeightPx)
        self.ctx = CoreTextFontAtlas.makeAtlasContext(bytes: &bytes, width: self.atlasWidthPx, height: self.atlasHeightPx)
        self.texture_ = CoreTextFontAtlas.makeAtlasTexture(device: device, width: self.atlasWidthPx, height: self.atlasHeightPx)

        // Reserve a 1x1 solid texel at (0,0).
        // Use its center for stable sampling (all 4 verts use the same UV so interpolation is constant).
        bytes[0] = 255
        let tex = texture_
        let bytesPerRow = self.atlasWidthPx
        bytes.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            tex.replace(
                region: MTLRegionMake2D(0, 0, 1, 1),
                mipmapLevel: 0,
                withBytes: base,
                bytesPerRow: bytesPerRow
            )
        }
        self.solidUV = SIMD2<Float>(Float(0.5 / Double(self.atlasWidthPx)), Float(0.5 / Double(self.atlasHeightPx)))

        // Start packing after the reserved texel.
        penX = 2
        penY = 0
        rowH = 2
    }

    var texture: MTLTexture { texture_ }

    /// If the desired font size changes (e.g. backing scale factor changes), reset atlas and cache.
    func setFontSizePxIfNeeded(_ newSizePx: CGFloat) {
        let s = max(4, newSizePx)
        if abs(s - fontSizePx) < 0.5 { return }
        fontSizePx = s
        baseFont = Self.makeSystemFont(sizePx: s)
        resetAtlas()
    }

    func lineHeightPx() -> CGFloat {
        let ascent = CTFontGetAscent(baseFont)
        let descent = CTFontGetDescent(baseFont)
        let leading = CTFontGetLeading(baseFont)
        return ascent + descent + leading
    }

    func measure(text: String) -> CGSize {
        let attr = [kCTFontAttributeName as NSAttributedString.Key: baseFont]
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attr))
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        var leading: CGFloat = 0
        let width = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, &leading))
        return CGSize(width: width, height: ascent + descent)
    }

    /// Append triangles for a single-line text run.
    ///
    /// - Parameters:
    ///   - topLeftPx: target box top-left in window pixel space (y down).
    func appendText(
        _ text: String,
        topLeftPx: CGPoint,
        color: SIMD4<Float>,
        vertices: inout [RenderUIVertex],
        indices: inout [UInt32]
    ) {
        guard !text.isEmpty else { return }

        // Shape via CoreText (handles Unicode + fallback fonts).
        let attr = [kCTFontAttributeName as NSAttributedString.Key: baseFont]
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attr))

        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        var leading: CGFloat = 0
        _ = CTLineGetTypographicBounds(line, &ascent, &descent, &leading)

        // Baseline in y-down UI coordinates.
        let baselineX = topLeftPx.x
        let baselineY = topLeftPx.y + ascent

        let runs = CTLineGetGlyphRuns(line) as NSArray
        for r in runs {
            let run = r as! CTRun
            let attrs = CTRunGetAttributes(run) as NSDictionary
            // Note: For CoreFoundation types like `CTFont`, `as? CTFont` triggers a Swift warning:
            // "Conditional downcast to CoreFoundation type 'CTFont' will always succeed".
            // Use a nil-check + forced cast instead, and keep a safe fallback.
            let runFont: CTFont = {
                guard let v = attrs[kCTFontAttributeName] else { return baseFont }
                return v as! CTFont
            }()

            let count = CTRunGetGlyphCount(run)
            if count <= 0 { continue }

            var glyphs = Array(repeating: CGGlyph(0), count: count)
            var positions = Array(repeating: CGPoint.zero, count: count)
            CTRunGetGlyphs(run, CFRange(location: 0, length: 0), &glyphs)
            CTRunGetPositions(run, CFRange(location: 0, length: 0), &positions)

            for i in 0..<count {
                let g = glyphs[i]
                if g == 0 { continue }

                guard let entry = ensureGlyph(runFont, g) else { continue }

                let pos = positions[i] // y-up relative to baseline
                let b = entry.bounds   // y-up relative to glyph origin

                // Convert bounds to y-down quad in window pixel space.
                let x0 = baselineX + pos.x + b.origin.x
                let y0 = baselineY - (pos.y + b.origin.y + b.size.height) // top
                let x1 = x0 + b.size.width
                let y1 = y0 + b.size.height

                // Skip empty quads (e.g. spaces).
                if (x1 - x0) <= 0.01 || (y1 - y0) <= 0.01 { continue }

                let base = UInt32(vertices.count)
                vertices.append(RenderUIVertex(posPx: SIMD2<Float>(Float(x0), Float(y0)),
                                               uv: entry.uvMin,
                                               color: color))
                vertices.append(RenderUIVertex(posPx: SIMD2<Float>(Float(x1), Float(y0)),
                                               uv: SIMD2<Float>(entry.uvMax.x, entry.uvMin.y),
                                               color: color))
                vertices.append(RenderUIVertex(posPx: SIMD2<Float>(Float(x1), Float(y1)),
                                               uv: entry.uvMax,
                                               color: color))
                vertices.append(RenderUIVertex(posPx: SIMD2<Float>(Float(x0), Float(y1)),
                                               uv: SIMD2<Float>(entry.uvMin.x, entry.uvMax.y),
                                               color: color))

                indices.append(contentsOf: [base, base + 1, base + 2, base, base + 2, base + 3])
            }
        }
    }

    // MARK: - Glyph rasterization + packing

    private func ensureGlyph(_ font: CTFont, _ glyph: CGGlyph) -> GlyphEntry? {
        let name = (CTFontCopyPostScriptName(font) as String?) ?? "UnknownFont"
        let sizeRounded = Int((CTFontGetSize(font)).rounded())
        let key = GlyphKey(fontPostScriptName: name, fontSizePxRounded: sizeRounded, glyph: UInt16(glyph))
        if negativeCache.contains(key) { return nil }
        if let cached = cache[key] { return cached }

        var g = glyph
        let bounds = CTFontGetBoundingRectsForGlyphs(font, .default, &g, nil, 1)
        if bounds.isEmpty || bounds.size.width <= 0 || bounds.size.height <= 0 {
            // Cache negative result so we don't repeat work for whitespace/control glyphs.
            negativeCache.insert(key)
            return nil
        }

        guard let path = CTFontCreatePathForGlyph(font, glyph, nil) else {
            negativeCache.insert(key)
            return nil
        }

        let bw = Int(ceil(bounds.size.width))
        let bh = Int(ceil(bounds.size.height))
        let allocW = max(1, bw) + paddingPx * 2
        let allocH = max(1, bh) + paddingPx * 2
        if allocW > atlasWidthPx || allocH > atlasHeightPx {
            negativeCache.insert(key)
            return nil
        }

        // Next row if needed.
        if penX + allocW > atlasWidthPx {
            penX = 0
            penY += rowH
            rowH = 0
        }

        // Out of space: reset and retry once (menu UI is small, so this is acceptable for v1).
        if penY + allocH > atlasHeightPx {
#if DEBUG
            print("[CoreTextFontAtlas] atlas full; resetting (cache cleared).")
#endif
            resetAtlas()
            return ensureGlyph(font, glyph)
        }

        let x = penX
        let y = penY
        penX += allocW
        rowH = max(rowH, allocH)

        // Clear allocated region to 0 (black).
        ctx.saveGState()
        ctx.setFillColor(gray: 0, alpha: 1)
        ctx.fill(CGRect(x: x, y: y, width: allocW, height: allocH))

        // Rasterize glyph path into atlas (white on black).
        ctx.setFillColor(gray: 1, alpha: 1)
        ctx.setShouldAntialias(true)
        ctx.setAllowsAntialiasing(true)

        var t = CGAffineTransform(
            a: 1, b: 0,
            c: 0, d: -1,
            tx: CGFloat(x + paddingPx) - bounds.origin.x,
            ty: CGFloat(y + paddingPx) + bounds.origin.y + bounds.size.height
        )
        if let tpath = path.copy(using: &t) {
            ctx.addPath(tpath)
            ctx.fillPath()
        }
        ctx.restoreGState()

        // Upload changed region to GPU texture.
        bytes.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            let start = base.advanced(by: y * atlasWidthPx + x)
            texture_.replace(
                region: MTLRegionMake2D(x, y, allocW, allocH),
                mipmapLevel: 0,
                withBytes: start,
                bytesPerRow: atlasWidthPx
            )
        }

        let uvMin = SIMD2<Float>(Float(x + paddingPx) / Float(atlasWidthPx),
                                 Float(y + paddingPx) / Float(atlasHeightPx))
        let uvMaxX = (Float(x + paddingPx) + Float(bounds.size.width)) / Float(atlasWidthPx)
        let uvMaxY = (Float(y + paddingPx) + Float(bounds.size.height)) / Float(atlasHeightPx)

        let entry = GlyphEntry(
            uvMin: uvMin,
            uvMax: SIMD2<Float>(uvMaxX, uvMaxY),
            bounds: bounds
        )
        cache[key] = entry
        return entry
    }

    private func resetAtlas() {
        cache.removeAll(keepingCapacity: false)
        negativeCache.removeAll(keepingCapacity: false)
        for i in bytes.indices { bytes[i] = 0 }

        // Keep the solid texel.
        bytes[0] = 255
        bytes.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            texture_.replace(
                region: MTLRegionMake2D(0, 0, atlasWidthPx, atlasHeightPx),
                mipmapLevel: 0,
                withBytes: base,
                bytesPerRow: atlasWidthPx
            )
        }

        penX = 2
        penY = 0
        rowH = 2
    }

    // MARK: - Helpers

    private static func makeSystemFont(sizePx: CGFloat) -> CTFont {
        // CoreText will handle fallback fonts per glyph run (important for Unicode).
        if let f = CTFontCreateUIFontForLanguage(.system, sizePx, nil) {
            return f
        }
        return CTFontCreateWithName("Helvetica" as CFString, sizePx, nil)
    }

    private static func makeAtlasTexture(device: MTLDevice, width: Int, height: Int) -> MTLTexture {
        let desc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .r8Unorm,
            width: width,
            height: height,
            mipmapped: false
        )
        desc.storageMode = .shared
        desc.usage = [.shaderRead]
        guard let tex = device.makeTexture(descriptor: desc) else {
            fatalError("Failed to create font atlas texture")
        }
        tex.label = "UI.FontAtlas.r8Unorm"
        return tex
    }

    private static func makeAtlasContext(bytes: inout [UInt8], width: Int, height: Int) -> CGContext {
        let cs = CGColorSpaceCreateDeviceGray()
        let bitmapInfo = CGImageAlphaInfo.none.rawValue
        let bytesPerRow = width

        let ctx: CGContext = bytes.withUnsafeMutableBytes { raw in
            guard let base = raw.baseAddress else {
                fatalError("Font atlas CPU buffer missing base address")
            }
            guard let c = CGContext(
                data: base,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: bytesPerRow,
                space: cs,
                bitmapInfo: bitmapInfo
            ) else {
                fatalError("Failed to create font atlas CGContext")
            }
            return c
        }

        // Make user space match Metal/UI coordinates: origin top-left, y down.
        ctx.translateBy(x: 0, y: CGFloat(height))
        ctx.scaleBy(x: 1, y: -1)

        ctx.setShouldAntialias(true)
        ctx.setAllowsAntialiasing(true)
        ctx.interpolationQuality = .high
        return ctx
    }
}

