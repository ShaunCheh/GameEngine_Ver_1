import CoreGraphics
import Foundation
import simd

/// Tiny immediate-mode UI (ImGui-like) that outputs a `RenderUIDrawList`.
///
/// Scope (v1):
/// - One menu panel with basic widgets (button/checkbox).
/// - Pointer-based interaction (mouse / touch-as-mouse).
/// - Unicode text via `CoreTextFontAtlas`.
final class ImmediateUI {
    struct Style: Equatable {
        var panelBg = SIMD4<Float>(0.10, 0.11, 0.13, 0.92)
        var panelBorder = SIMD4<Float>(0.85, 0.87, 0.90, 0.25)
        var dimBg = SIMD4<Float>(0.02, 0.03, 0.05, 0.35)

        var text = SIMD4<Float>(0.92, 0.94, 0.97, 1.0)
        var textMuted = SIMD4<Float>(0.80, 0.82, 0.86, 0.85)

        var widgetBg = SIMD4<Float>(0.18, 0.20, 0.24, 0.92)
        var widgetBgHover = SIMD4<Float>(0.24, 0.27, 0.33, 0.92)
        var widgetBgActive = SIMD4<Float>(0.30, 0.34, 0.42, 0.92)
        var widgetBorder = SIMD4<Float>(0.90, 0.92, 0.95, 0.18)

        var padding: CGFloat = 14
        var itemSpacing: CGFloat = 10
        var cornerR: CGFloat = 0 // reserved (no rounded rects yet)

        var panelTitleHeight: CGFloat = 28
        var widgetHeight: CGFloat = 30
        var checkboxSize: CGFloat = 18
    }

    // MARK: - Frame state

    var style = Style()

    private(set) var windowSizePx: CGSize = .zero
    private(set) var pointerPosPx: CGPoint = .zero
    private(set) var hasPointerPos: Bool = false

    private var mouseDown: Bool = false
    private var mousePressedEdge: Bool = false
    private var mouseReleasedEdge: Bool = false
    private var prevMouseDown: Bool = false

    private var hotId: UInt64 = 0
    private var activeId: UInt64 = 0

    private var idStack: [UInt64] = [0xcbf29ce484222325] // FNV-1a offset basis

    private var fontAtlas: CoreTextFontAtlas?

    // Draw list build buffers
    private var vertices: [RenderUIVertex] = []
    private var indices: [UInt32] = []
    private var cmds: [RenderUIDrawCmd] = []

    // Simple panel layout cursor (pixel space, y down).
    private var panelRect: CGRect = .zero
    private var cursor: CGPoint = .zero
    private var contentMaxX: CGFloat = 0

    func beginFrame(
        windowSizePx: CGSize,
        input: InputSystem.InputSnapshot,
        fontAtlas: CoreTextFontAtlas
    ) {
        self.windowSizePx = windowSizePx
        self.fontAtlas = fontAtlas

        if input.hasPointerPositionPx {
            pointerPosPx = input.pointerPositionPx
            hasPointerPos = true
        } else {
            hasPointerPos = false
        }

        // Treat touch as mouse if available (iOS).
        var down = input.pressedMouseButtons.contains(.left)
        if !down, let firstTouch = input.touches.first {
            down = (firstTouch.phase == .began || firstTouch.phase == .moved)
            pointerPosPx = firstTouch.positionPx
            hasPointerPos = true
        }

        mouseDown = down
        mousePressedEdge = mouseDown && !prevMouseDown
        mouseReleasedEdge = !mouseDown && prevMouseDown
        prevMouseDown = mouseDown

        hotId = 0

        vertices.removeAll(keepingCapacity: true)
        indices.removeAll(keepingCapacity: true)
        cmds.removeAll(keepingCapacity: true)

        panelRect = .zero
        cursor = .zero
        contentMaxX = 0
    }

    func endFrame() -> RenderUIDrawList {
        // Clear active when mouse released anywhere.
        if mouseReleasedEdge {
            activeId = 0
        }

        if !indices.isEmpty {
            cmds.append(RenderUIDrawCmd(indexOffset: 0, indexCount: indices.count, scissorRectPxTopLeft: nil))
        }
        return RenderUIDrawList(vertices: vertices, indices: indices, cmds: cmds)
    }

    // MARK: - Public widgets

    private func splitLabel(_ label: String) -> (display: String, idSeed: String) {
        guard let r = label.range(of: "##") else {
            return (label, label)
        }
        let display = String(label[..<r.lowerBound])
        let idPart = String(label[r.upperBound...])
        let idSeed = idPart.isEmpty ? display : idPart
        return (display, idSeed)
    }

    func dimBackground() {
        guard windowSizePx.width > 1, windowSizePx.height > 1 else { return }
        fillRect(CGRect(x: 0, y: 0, width: windowSizePx.width, height: windowSizePx.height), style.dimBg)
    }

    func beginMenuPanel(title: String, rectPx: CGRect) {
        let (titleDisplay, titleIdSeed) = splitLabel(title)
        panelRect = rectPx

        // Panel background + border.
        fillRect(rectPx, style.panelBg)
        strokeRect(rectPx, style.panelBorder, thickness: 1)

        // Title
        let titleX = rectPx.minX + style.padding
        let titleY = rectPx.minY + (style.padding * 0.5)
        drawText(titleDisplay, topLeftPx: CGPoint(x: titleX, y: titleY), color: style.text)

        // Layout cursor starts below title.
        cursor = CGPoint(x: rectPx.minX + style.padding,
                         y: rectPx.minY + style.panelTitleHeight + style.padding)
        contentMaxX = rectPx.maxX - style.padding

        pushId(titleIdSeed)
    }

    func endPanel() {
        popId()
        panelRect = .zero
    }

    @discardableResult
    func button(_ label: String, widthPx: CGFloat? = nil) -> Bool {
        let (display, idSeed) = splitLabel(label)
        let id = makeId(idSeed)
        let h = style.widgetHeight
        let w: CGFloat = widthPx ?? max(120, min(contentMaxX - cursor.x, 360))
        let r = CGRect(x: cursor.x, y: cursor.y, width: w, height: h)
        cursor.y += h + style.itemSpacing

        let hovered = hasPointerPos && r.contains(pointerPosPx)
        if hovered { hotId = id }

        if hovered && mousePressedEdge {
            activeId = id
        }

        var clicked = false
        if activeId == id && mouseReleasedEdge {
            clicked = hovered
            activeId = 0
        }

        let bg: SIMD4<Float> = {
            if activeId == id { return style.widgetBgActive }
            if hovered { return style.widgetBgHover }
            return style.widgetBg
        }()
        fillRect(r, bg)
        strokeRect(r, style.widgetBorder, thickness: 1)
        drawText(display,
                 topLeftPx: CGPoint(x: r.minX + 10, y: r.minY + (h - fontLineHeightPx()) * 0.5),
                 color: style.text)
        return clicked
    }

    /// Absolute-position button (does NOT affect layout cursor).
    ///
    /// Use this for HUD-style fixed controls (e.g. top-left menu button).
    @discardableResult
    func buttonAt(_ label: String, rectPx r: CGRect) -> Bool {
        let (display, idSeed) = splitLabel(label)
        let id = makeId(idSeed)
        let h = r.height

        let hovered = hasPointerPos && r.contains(pointerPosPx)
        if hovered { hotId = id }

        if hovered && mousePressedEdge {
            activeId = id
        }

        var clicked = false
        if activeId == id && mouseReleasedEdge {
            clicked = hovered
            activeId = 0
        }

        let bg: SIMD4<Float> = {
            if activeId == id { return style.widgetBgActive }
            if hovered { return style.widgetBgHover }
            return style.widgetBg
        }()
        fillRect(r, bg)
        strokeRect(r, style.widgetBorder, thickness: 1)
        drawText(display,
                 topLeftPx: CGPoint(x: r.minX + 10, y: r.minY + (h - fontLineHeightPx()) * 0.5),
                 color: style.text)
        return clicked
    }

    @discardableResult
    func checkbox(_ label: String, value: inout Bool) -> Bool {
        let (display, idSeed) = splitLabel(label)
        let id = makeId(idSeed)
        let h = max(style.widgetHeight, style.checkboxSize + 6)
        let w = max(220, min(contentMaxX - cursor.x, 420))
        let r = CGRect(x: cursor.x, y: cursor.y, width: w, height: h)
        cursor.y += h + style.itemSpacing

        let hovered = hasPointerPos && r.contains(pointerPosPx)
        if hovered { hotId = id }

        if hovered && mousePressedEdge {
            activeId = id
        }

        var changed = false
        if activeId == id && mouseReleasedEdge {
            if hovered {
                value.toggle()
                changed = true
            }
            activeId = 0
        }

        // Background row (subtle)
        fillRect(r, SIMD4<Float>(style.widgetBg.x, style.widgetBg.y, style.widgetBg.z, 0.55))

        // Box
        let box = CGRect(
            x: r.minX + 8,
            y: r.minY + (h - style.checkboxSize) * 0.5,
            width: style.checkboxSize,
            height: style.checkboxSize
        )
        let boxBg: SIMD4<Float> = value ? SIMD4<Float>(0.20, 0.68, 0.36, 0.90) : SIMD4<Float>(0.13, 0.14, 0.17, 0.90)
        fillRect(box, boxBg)
        strokeRect(box, style.widgetBorder, thickness: 1)

        // Label
        drawText(display,
                 topLeftPx: CGPoint(x: box.maxX + 10, y: r.minY + (h - fontLineHeightPx()) * 0.5),
                 color: style.text)

        return changed
    }

    // MARK: - Text / layout helpers

    private func fontLineHeightPx() -> CGFloat {
        fontAtlas?.lineHeightPx() ?? 16
    }

    private func drawText(_ text: String, topLeftPx: CGPoint, color: SIMD4<Float>) {
        guard let fa = fontAtlas else { return }
        fa.appendText(text, topLeftPx: topLeftPx, color: color, vertices: &vertices, indices: &indices)
    }

    // MARK: - Drawing primitives (triangles)

    private func fillRect(_ rect: CGRect, _ color: SIMD4<Float>) {
        guard rect.size.width > 0, rect.size.height > 0 else { return }
        let uv = fontAtlas?.solidUV ?? SIMD2<Float>(0, 0)

        let x0 = Float(rect.minX), y0 = Float(rect.minY)
        let x1 = Float(rect.maxX), y1 = Float(rect.maxY)
        let base = UInt32(vertices.count)

        vertices.append(RenderUIVertex(posPx: SIMD2<Float>(x0, y0), uv: uv, color: color))
        vertices.append(RenderUIVertex(posPx: SIMD2<Float>(x1, y0), uv: uv, color: color))
        vertices.append(RenderUIVertex(posPx: SIMD2<Float>(x1, y1), uv: uv, color: color))
        vertices.append(RenderUIVertex(posPx: SIMD2<Float>(x0, y1), uv: uv, color: color))
        indices.append(contentsOf: [base, base + 1, base + 2, base, base + 2, base + 3])
    }

    private func strokeRect(_ rect: CGRect, _ color: SIMD4<Float>, thickness: CGFloat) {
        let t = max(1, thickness)
        // Top
        fillRect(CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: t), color)
        // Bottom
        fillRect(CGRect(x: rect.minX, y: rect.maxY - t, width: rect.width, height: t), color)
        // Left
        fillRect(CGRect(x: rect.minX, y: rect.minY, width: t, height: rect.height), color)
        // Right
        fillRect(CGRect(x: rect.maxX - t, y: rect.minY, width: t, height: rect.height), color)
    }

    // MARK: - ID stack

    private func pushId(_ s: String) {
        let parent = idStack.last ?? 0xcbf29ce484222325
        idStack.append(Self.fnv1a(parent, s))
    }

    private func popId() {
        if idStack.count > 1 {
            idStack.removeLast()
        }
    }

    private func makeId(_ s: String) -> UInt64 {
        let parent = idStack.last ?? 0xcbf29ce484222325
        return Self.fnv1a(parent, s)
    }

    private static func fnv1a(_ seed: UInt64, _ s: String) -> UInt64 {
        var h = seed
        let prime: UInt64 = 1099511628211
        for b in s.utf8 {
            h ^= UInt64(b)
            h &*= prime
        }
        return h
    }
}

