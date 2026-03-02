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

        var scrollbarTrackBg = SIMD4<Float>(0.12, 0.13, 0.16, 0.70)
        var scrollbarThumbBg = SIMD4<Float>(0.32, 0.36, 0.44, 0.85)
        var scrollbarThumbHover = SIMD4<Float>(0.40, 0.45, 0.56, 0.90)
        var scrollbarThumbActive = SIMD4<Float>(0.46, 0.52, 0.66, 0.92)
        var scrollbarBorder = SIMD4<Float>(0.90, 0.92, 0.95, 0.18)
        var scrollbarWidth: CGFloat = 12
        var scrollbarPadding: CGFloat = 2
        var scrollbarMinThumbHeight: CGFloat = 24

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

    private var scrollDeltaPx: CGPoint = .zero

    private var mouseDown: Bool = false
    private var mousePressedEdge: Bool = false
    private var mouseReleasedEdge: Bool = false
    private var prevMouseDown: Bool = false

    // Touch-as-mouse latch (iOS): keep "down" true across frames even if no move events arrive.
    private var touchMouseDownLatched: Bool = false
    private var touchMousePosPx: CGPoint = .zero
    private var touchMouseHasPos: Bool = false

    private var hotId: UInt64 = 0
    private var activeId: UInt64 = 0

    private var idStack: [UInt64] = [0xcbf29ce484222325] // FNV-1a offset basis

    private var fontAtlas: CoreTextFontAtlas?

    // Draw list build buffers
    private var vertices: [RenderUIVertex] = []
    private var indices: [UInt32] = []
    private var cmds: [RenderUIDrawCmd] = []
    private var cmdStartIndex: Int = 0
    private var clipStack: [CGRect] = []
    private var currentScissorRect: CGRect? = nil

    // Simple panel layout cursor (pixel space, y down).
    private var panelRect: CGRect = .zero
    private var cursor: CGPoint = .zero
    private var contentMaxX: CGFloat = 0

    struct ScrollAxis: OptionSet, Hashable {
        let rawValue: Int
        static let x = ScrollAxis(rawValue: 1 << 0)
        static let y = ScrollAxis(rawValue: 1 << 1)
        static let both: ScrollAxis = [.x, .y]
    }

    private struct ScrollState {
        var offsetPx: CGPoint = .zero
        var contentHeightPx: CGFloat = 0
        var contentWidthPx: CGFloat = 0
    }
    private var scrollStates: [UInt64: ScrollState] = [:]

    private struct ScrollRegionCtx {
        var enabled: Bool
        var stateId: UInt64
        var idSeed: String
        var axis: ScrollAxis
        var viewportPx: CGRect
        var viewportContentPx: CGRect
        var prevCursor: CGPoint
        var prevContentMaxX: CGFloat
        var contentStartPx: CGPoint
        var offsetUsedPx: CGPoint
        var thumbIdY: UInt64
    }
    private var scrollRegionStack: [ScrollRegionCtx] = []
    private var activeScrollbarThumbGrabOffsetYPx: CGFloat = 0
    private var activeScrollbarThumbId: UInt64 = 0

    // Touch-drag scrolling (iOS): persistent capture state across frames.
    private var activeScrollDragStateId: UInt64 = 0
    private var scrollDragLastPointerPosPx: CGPoint = .zero
    private var scrollDragAccumAbsPx: CGFloat = 0
    private var scrollDragActivated: Bool = false

#if DEBUG
    private var debugScrollLogRemaining: Int = 0
#endif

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

        scrollDeltaPx = input.scrollDelta

        // Treat touch as mouse if available (iOS).
        //
        // Important:
        // - Touch events may be sparse (only on movement/phase changes). If the finger is held still,
        //   `input.touches` can be empty for many frames even though the finger is still down.
        //   We latch a "touch mouse down" state so sliders/scrolling remain stable (no press/release jitter).
        // - Even when a touch phase is `.ended`, we still want a valid pointer position in this frame
        //   so widgets can correctly detect "release inside" behavior.
        var down = input.pressedMouseButtons.contains(.left)
        if !down {
            if !input.touches.isEmpty {
                for t in input.touches {
                    touchMousePosPx = t.positionPx
                    touchMouseHasPos = true
                    switch t.phase {
                    case .began, .moved:
                        touchMouseDownLatched = true
                    case .ended, .cancelled:
                        touchMouseDownLatched = false
                    }
                }
            }

            down = touchMouseDownLatched
            if touchMouseHasPos {
                pointerPosPx = touchMousePosPx
                hasPointerPos = true
            }
        }

        mouseDown = down
        mousePressedEdge = mouseDown && !prevMouseDown
        mouseReleasedEdge = !mouseDown && prevMouseDown
        prevMouseDown = mouseDown

        hotId = 0

        vertices.removeAll(keepingCapacity: true)
        indices.removeAll(keepingCapacity: true)
        cmds.removeAll(keepingCapacity: true)
        cmdStartIndex = 0
        clipStack.removeAll(keepingCapacity: true)
        currentScissorRect = nil

        panelRect = .zero
        cursor = .zero
        contentMaxX = 0
    }

    func endFrame() -> RenderUIDrawList {
        // Clear active when mouse released anywhere.
        if mouseReleasedEdge {
            activeId = 0
            activeScrollbarThumbId = 0
            activeScrollDragStateId = 0
            scrollDragActivated = false
            scrollDragAccumAbsPx = 0
        }

        flushDrawCmdIfNeeded()
        return RenderUIDrawList(vertices: vertices, indices: indices, cmds: cmds)
    }

    // MARK: - Public widgets

    struct SliderResult: Equatable {
        var changed: Bool
        var started: Bool
        var ended: Bool
        var active: Bool
        var hovered: Bool
    }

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
        let titleMaxW = max(0, rectPx.maxX - style.padding - titleX)
        drawText(ellipsizeIfNeeded(titleDisplay, maxWidthPx: titleMaxW),
                 topLeftPx: CGPoint(x: titleX, y: titleY),
                 color: style.text)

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
        let availableW = max(0, contentMaxX - cursor.x)
        let w: CGFloat = {
            if let widthPx {
                return min(widthPx, availableW)
            }
            let base = min(availableW, 360)
            return (availableW >= 120) ? max(120, base) : availableW
        }()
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
        let textX = r.minX + 10
        let textMaxW = max(0, r.maxX - 10 - textX)
        drawText(ellipsizeIfNeeded(display, maxWidthPx: textMaxW),
                 topLeftPx: CGPoint(x: textX, y: r.minY + (h - fontLineHeightPx()) * 0.5),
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
        let textX = r.minX + 10
        let textMaxW = max(0, r.maxX - 10 - textX)
        drawText(ellipsizeIfNeeded(display, maxWidthPx: textMaxW),
                 topLeftPx: CGPoint(x: textX, y: r.minY + (h - fontLineHeightPx()) * 0.5),
                 color: style.text)
        return clicked
    }

    @discardableResult
    func checkbox(_ label: String, value: inout Bool) -> Bool {
        let (display, idSeed) = splitLabel(label)
        let id = makeId(idSeed)
        let h = max(style.widgetHeight, style.checkboxSize + 6)
        let availableW = max(0, contentMaxX - cursor.x)
        let base = min(availableW, 420)
        let w: CGFloat = (availableW >= 220) ? max(220, base) : availableW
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
        let labelX = box.maxX + 10
        let labelMaxW = max(0, r.maxX - 10 - labelX)
        drawText(ellipsizeIfNeeded(display, maxWidthPx: labelMaxW),
                 topLeftPx: CGPoint(x: labelX, y: r.minY + (h - fontLineHeightPx()) * 0.5),
                 color: style.text)

        return changed
    }

    /// Horizontal float slider.
    ///
    /// - Returns `SliderResult` to let the caller build higher-level behaviors (e.g. lock drag state on start).
    /// - Value updates while active (mouse/touch held down).
    @discardableResult
    func sliderFloat(
        _ label: String,
        value: inout Float,
        min minValue: Float,
        max maxValue: Float,
        step: Float? = nil,
        widthPx: CGFloat? = nil,
        labelColor: SIMD4<Float>? = nil
    ) -> SliderResult {
        let (display, idSeed) = splitLabel(label)
        let id = makeId(idSeed)

        var lo = minValue
        var hi = maxValue
        if lo > hi { swap(&lo, &hi) }
        let range = max(1e-12, hi - lo)

        let h = style.widgetHeight
        let availableW = max(0, contentMaxX - cursor.x)
        let w: CGFloat = {
            if let widthPx {
                return min(widthPx, availableW)
            }
            let base = min(availableW, 520)
            return (availableW >= 220) ? max(220, base) : availableW
        }()
        let r = CGRect(x: cursor.x, y: cursor.y, width: w, height: h)
        cursor.y += h + style.itemSpacing

        let hovered = hasPointerPos && r.contains(pointerPosPx)
        if hovered { hotId = id }

        var started = false
        if hovered && mousePressedEdge {
            activeId = id
            started = true
        }

        var ended = false
        if activeId == id && mouseReleasedEdge {
            activeId = 0
            ended = true
        }

        let isActive = (activeId == id)

        let bg: SIMD4<Float> = {
            if isActive { return style.widgetBgActive }
            if hovered { return style.widgetBgHover }
            return style.widgetBg
        }()
        fillRect(r, bg)
        strokeRect(r, style.widgetBorder, thickness: 1)

        // Text layout (label left, value right).
        let padX: CGFloat = 10
        let textY = r.minY + (h - fontLineHeightPx()) * 0.5
        let valueText = String(format: "%.2f", value)
        let valueW = fontAtlas?.measure(text: valueText).width ?? 0

        // Reserve a stable value area width so the slider track does not "breathe" as text width changes,
        // which can otherwise cause visible jitter (value and bone toggling around boundaries).
        let valueWMin = fontAtlas?.measure(text: String(format: "%.2f", lo)).width ?? 0
        let valueWMax = fontAtlas?.measure(text: String(format: "%.2f", hi)).width ?? 0
        let reservedValueW = max(valueWMin, valueWMax)

        let valueAreaMinX = max(r.minX + padX, r.maxX - padX - reservedValueW)
        let labelMaxW = max(0, valueAreaMinX - (r.minX + padX) - 10)
        let labelText = ellipsizeIfNeeded(display, maxWidthPx: labelMaxW)
        let labelWUsed = fontAtlas?.measure(text: labelText).width ?? 0
        drawText(labelText,
                 topLeftPx: CGPoint(x: r.minX + padX, y: textY),
                 color: labelColor ?? style.text)
        drawText(valueText,
                 topLeftPx: CGPoint(x: max(valueAreaMinX, r.maxX - padX - valueW), y: textY),
                 color: style.textMuted)

        // Slider track between label and value.
        let trackMinX = r.minX + padX + labelWUsed + 10
        let trackMaxX = valueAreaMinX - 10
        let trackW = max(0, trackMaxX - trackMinX)
        let trackH: CGFloat = max(4, h * 0.20)
        let trackY = r.midY - trackH * 0.5
        let track = CGRect(x: trackMinX, y: trackY, width: trackW, height: trackH)
        if trackW > 1 {
            // Track
            fillRect(track, SIMD4<Float>(0.08, 0.09, 0.11, 0.85))
            strokeRect(track, style.widgetBorder, thickness: 1)

            // Thumb
            let t = CGFloat(min(max((value - lo) / range, 0), 1))
            let thumbW: CGFloat = max(10, trackH * 1.6)
            let thumbX = track.minX + (track.width - thumbW) * t
            let thumb = CGRect(x: thumbX, y: track.minY - 2, width: thumbW, height: track.height + 4)
            let thumbCol: SIMD4<Float> = isActive ? SIMD4<Float>(0.20, 0.68, 0.36, 0.92) : SIMD4<Float>(0.55, 0.60, 0.70, 0.70)
            fillRect(thumb, thumbCol)
            strokeRect(thumb, style.widgetBorder, thickness: 1)
        }

        // Interaction: while active, map pointer X to value.
        var changed = false
        if isActive, hasPointerPos, trackW > 1 {
            let x = min(max(pointerPosPx.x, track.minX), track.maxX)
            let t = Float((x - track.minX) / track.width)
            var next = lo + (hi - lo) * min(max(t, 0), 1)
            if let step, step > 0 {
                next = round(next / step) * step
            }
            if next.isFinite {
                next = min(hi, max(lo, next))
                if next != value {
                    value = next
                    changed = true
                }
            }
        }

        return SliderResult(changed: changed, started: started, ended: ended, active: isActive, hovered: hovered)
    }

    // MARK: - Scroll region (overflow: scroll)

    func beginScrollRegion(_ label: String, viewportPx: CGRect, axis: ScrollAxis = [.y], wheelCaptureRectPx: CGRect? = nil) {
        let (_, idSeed) = splitLabel(label)
        let stateId = makeId(idSeed)
        pushId(idSeed)

        var vp = viewportPx
        if !vp.origin.x.isFinite || !vp.origin.y.isFinite || !vp.size.width.isFinite || !vp.size.height.isFinite {
            vp = .zero
        }
        if vp.size.width < 0 { vp.size.width = 0 }
        if vp.size.height < 0 { vp.size.height = 0 }

        let enabled = (vp.size.width > 1 && vp.size.height > 1)

        let wheelRect: CGRect = {
            guard var r = wheelCaptureRectPx else { return vp }
            if !r.origin.x.isFinite || !r.origin.y.isFinite || !r.size.width.isFinite || !r.size.height.isFinite {
                return vp
            }
            if r.size.width < 0 { r.size.width = 0 }
            if r.size.height < 0 { r.size.height = 0 }
            return r
        }()

        let sbW = axis.contains(.y) ? max(0, style.scrollbarWidth) : 0
        let viewportContent = CGRect(x: vp.minX, y: vp.minY, width: max(0, vp.width - sbW), height: vp.height)

        var st = scrollStates[stateId] ?? ScrollState()

#if DEBUG
        // Arm scroll debug logging when interacting inside the scroll region.
        if enabled, hasPointerPos, mousePressedEdge, vp.contains(pointerPosPx) {
            debugScrollLogRemaining = max(debugScrollLogRemaining, 24)
            print("[UI.Scroll] press label=\(idSeed) stateId=\(stateId) ptr=\(pointerPosPx) vp=\(vp)")
        }
#endif

        if enabled, hasPointerPos, wheelRect.contains(pointerPosPx) {
            if axis.contains(.x) { st.offsetPx.x += scrollDeltaPx.x }
            if axis.contains(.y) { st.offsetPx.y += scrollDeltaPx.y }
        }

        // Apply scrollbar thumb dragging using last frame's content height for responsiveness.
        let contentHPrev = max(0, st.contentHeightPx)
        let maxScrollPrev = max(0, contentHPrev - vp.height)

        if !axis.contains(.x) {
            st.offsetPx.x = 0
        }

        // Clamp wheel-updated offset using last-known max scroll.
        if axis.contains(.y) {
            st.offsetPx.y = min(max(st.offsetPx.y, 0), maxScrollPrev)
        } else {
            st.offsetPx.y = 0
        }

        let thumbIdY = makeId("scrollbar.y.thumb")
        if enabled, axis.contains(.y), sbW > 0 {
            let track = scrollbarTrackRect(viewportPx: vp)
            let thumb = scrollbarThumbRectY(trackPx: track, contentHeightPx: contentHPrev, scrollYPx: st.offsetPx.y)
            let hoveredThumb = hasPointerPos && thumb.contains(pointerPosPx)
            let hoveredTrack = hasPointerPos && track.contains(pointerPosPx)
            if hoveredThumb { hotId = thumbIdY }

            // Touch-friendly behavior:
            // - Allow grabbing the thumb by pressing anywhere on the scrollbar track.
            // - If pressed outside the thumb, we center-grab so the thumb jumps naturally.
            if (hoveredThumb || hoveredTrack) && mousePressedEdge {
                activeId = thumbIdY
                activeScrollbarThumbId = thumbIdY
                if hoveredThumb {
                    activeScrollbarThumbGrabOffsetYPx = pointerPosPx.y - thumb.minY
                } else {
                    activeScrollbarThumbGrabOffsetYPx = thumb.height * 0.5
                }

#if DEBUG
                debugScrollLogRemaining = max(debugScrollLogRemaining, 24)
                print("[UI.Scroll] thumbGrab label=\(idSeed) ptr=\(pointerPosPx) hoveredThumb=\(hoveredThumb) thumb=\(thumb) track=\(track) contentHPrev=\(contentHPrev) vpH=\(vp.height) maxScrollPrev=\(maxScrollPrev)")
#endif
            }

            if activeId == thumbIdY && mouseDown && hasPointerPos && maxScrollPrev > 0 {
                let thumbH = thumb.height
                let travel = max(1e-3, track.height - thumbH)
                let desiredThumbMinY = pointerPosPx.y - activeScrollbarThumbGrabOffsetYPx
                let t = min(max((desiredThumbMinY - track.minY) / travel, 0), 1)
                st.offsetPx.y = t * maxScrollPrev

#if DEBUG
                if debugScrollLogRemaining > 0 {
                    debugScrollLogRemaining -= 1
                    print("[UI.Scroll] thumbDrag label=\(idSeed) ptrY=\(pointerPosPx.y) t=\(t) offsetY=\(st.offsetPx.y)/\(maxScrollPrev) mouseDown=\(mouseDown) pressed=\(mousePressedEdge) released=\(mouseReleasedEdge)")
                }
#endif
            }
        }

#if os(iOS) || os(visionOS)
        // Single-finger drag scrolling (content panning).
        //
        // Goal: Make menu scrolling work naturally on touch devices:
        // - Tap (no significant movement) still clicks buttons/toggles.
        // - Drag past a small threshold scrolls content and cancels pending clicks.
        //
        // Note: We only enable this on iOS/visionOS builds to avoid changing macOS mouse behavior.
        if enabled, maxScrollPrev > 0, axis.contains(.y), activeScrollbarThumbId == 0 {
            let dragCaptureRect = viewportContent
            let dragThresholdPx = max(6.0, style.widgetHeight * 0.2)

            // Start capture on press inside content viewport (not the whole panel).
            if activeScrollDragStateId == 0,
               mousePressedEdge,
               hasPointerPos,
               dragCaptureRect.contains(pointerPosPx),
               activeId != thumbIdY
            {
                activeScrollDragStateId = stateId
                scrollDragLastPointerPosPx = pointerPosPx
                scrollDragAccumAbsPx = 0
                scrollDragActivated = false

#if DEBUG
                debugScrollLogRemaining = max(debugScrollLogRemaining, 24)
                print("[UI.Scroll] dragCaptureStart label=\(idSeed) ptr=\(pointerPosPx) vpContent=\(dragCaptureRect) maxScrollPrev=\(maxScrollPrev)")
#endif
            }

            // Update while held down.
            if activeScrollDragStateId == stateId,
               mouseDown,
               hasPointerPos,
               activeId != thumbIdY
            {
                let dy = pointerPosPx.y - scrollDragLastPointerPosPx.y
                scrollDragLastPointerPosPx = pointerPosPx

                if !scrollDragActivated {
                    scrollDragAccumAbsPx += abs(dy)
                    if scrollDragAccumAbsPx >= dragThresholdPx {
                        scrollDragActivated = true
                        // Cancel any widget press so release won't click.
                        activeId = 0

#if DEBUG
                        print("[UI.Scroll] dragActivated label=\(idSeed) accum=\(scrollDragAccumAbsPx) threshold=\(dragThresholdPx)")
#endif
                    }
                }

                if scrollDragActivated, dy != 0 {
                    // Finger up (dy<0) => scroll down (offset increases).
                    st.offsetPx.y -= dy

#if DEBUG
                    if debugScrollLogRemaining > 0 {
                        debugScrollLogRemaining -= 1
                        print("[UI.Scroll] dragStep label=\(idSeed) dy=\(dy) offsetY=\(st.offsetPx.y)/\(maxScrollPrev) ptrY=\(pointerPosPx.y) mouseDown=\(mouseDown)")
                    }
#endif
                }
            }

            // End capture on release edge (also cleared in endFrame as a safety net).
            if activeScrollDragStateId == stateId, mouseReleasedEdge {
                activeScrollDragStateId = 0
                scrollDragActivated = false
                scrollDragAccumAbsPx = 0

#if DEBUG
                print("[UI.Scroll] dragEnd label=\(idSeed) released ptr=\(pointerPosPx)")
#endif
            }
        }
#endif

        // Clamp offset again after thumb/drag updates using last-known max scroll.
        if axis.contains(.y) {
            st.offsetPx.y = min(max(st.offsetPx.y, 0), maxScrollPrev)
        } else {
            st.offsetPx.y = 0
        }

        scrollStates[stateId] = st

        let prevCur = cursor
        let prevMaxX = contentMaxX
        let offsetUsed = st.offsetPx

        if enabled {
            pushClipRect(vp)
            cursor = CGPoint(x: viewportContent.minX - offsetUsed.x, y: viewportContent.minY - offsetUsed.y)
            contentMaxX = viewportContent.maxX - offsetUsed.x
        }

        let contentStart = CGPoint(x: viewportContent.minX - offsetUsed.x, y: viewportContent.minY - offsetUsed.y)
        scrollRegionStack.append(ScrollRegionCtx(
            enabled: enabled,
            stateId: stateId,
            idSeed: idSeed,
            axis: axis,
            viewportPx: vp,
            viewportContentPx: viewportContent,
            prevCursor: prevCur,
            prevContentMaxX: prevMaxX,
            contentStartPx: contentStart,
            offsetUsedPx: offsetUsed,
            thumbIdY: thumbIdY
        ))
    }

    func beginScrollRegionToPanelBottom(_ label: String, axis: ScrollAxis = [.y]) {
        let contentBottom = panelRect.maxY - style.padding
        let w = max(0, contentMaxX - cursor.x)
        let h = max(0, contentBottom - cursor.y)
        let vp = CGRect(x: cursor.x, y: cursor.y, width: w, height: h)
        let capture = (panelRect.width > 1 && panelRect.height > 1) ? panelRect : nil
        beginScrollRegion(label, viewportPx: vp, axis: axis, wheelCaptureRectPx: capture)
    }

    func endScrollRegion() {
        guard let ctx = scrollRegionStack.popLast() else { return }

        defer { popId() }

        guard ctx.enabled else {
            cursor = ctx.prevCursor
            contentMaxX = ctx.prevContentMaxX
            return
        }

        // Compute content height from cursor advancement in this region.
        let contentH = max(0, cursor.y - ctx.contentStartPx.y)

        var st = scrollStates[ctx.stateId] ?? ScrollState()
        st.contentHeightPx = contentH
        st.contentWidthPx = max(0, ctx.viewportContentPx.width)

        if !ctx.axis.contains(.x) {
            st.offsetPx.x = 0
        }

        let maxScrollY = max(0, st.contentHeightPx - ctx.viewportPx.height)
        if ctx.axis.contains(.y) {
            st.offsetPx.y = min(max(st.offsetPx.y, 0), maxScrollY)
        } else {
            st.offsetPx.y = 0
        }

        scrollStates[ctx.stateId] = st

#if DEBUG
        if debugScrollLogRemaining > 0 {
            debugScrollLogRemaining -= 1
            print("[UI.Scroll] end label=\(ctx.idSeed) contentH=\(st.contentHeightPx) vpH=\(ctx.viewportPx.height) maxScrollY=\(maxScrollY) offsetY=\(st.offsetPx.y)")
        }
#endif

        // Draw scrollbar (Y) within the clipped viewport.
        if ctx.axis.contains(.y), style.scrollbarWidth > 0 {
            drawScrollbarY(viewportPx: ctx.viewportPx, contentHeightPx: st.contentHeightPx, scrollYPx: st.offsetPx.y, thumbIdY: ctx.thumbIdY)
        }

        popClipRect()

        // Restore outer layout; treat scroll region as a fixed-height block.
        cursor = ctx.prevCursor
        cursor.y = ctx.viewportPx.maxY + style.itemSpacing
        contentMaxX = ctx.prevContentMaxX
    }

    // MARK: - Text / layout helpers

    private func fontLineHeightPx() -> CGFloat {
        fontAtlas?.lineHeightPx() ?? 16
    }

    private func ellipsizeIfNeeded(_ text: String, maxWidthPx: CGFloat) -> String {
        guard let fa = fontAtlas else { return text }
        if maxWidthPx <= 0 { return "" }
        if fa.measure(text: text).width <= maxWidthPx { return text }

        let ellipsis = "…"
        let ellipsisW = fa.measure(text: ellipsis).width
        if ellipsisW > maxWidthPx { return "" }

        let chars = Array(text)
        if chars.isEmpty { return "" }

        var lo = 0
        var hi = chars.count
        while lo < hi {
            let mid = (lo + hi + 1) / 2
            let candidate = String(chars.prefix(mid)) + ellipsis
            if fa.measure(text: candidate).width <= maxWidthPx {
                lo = mid
            } else {
                hi = mid - 1
            }
        }
        if lo <= 0 { return ellipsis }
        return String(chars.prefix(lo)) + ellipsis
    }

    private func drawText(_ text: String, topLeftPx: CGPoint, color: SIMD4<Float>) {
        guard let fa = fontAtlas else { return }
        fa.appendText(text, topLeftPx: topLeftPx, color: color, vertices: &vertices, indices: &indices)
    }

    // MARK: - Clip / draw command splitting

    private func flushDrawCmdIfNeeded() {
        let count = indices.count - cmdStartIndex
        guard count > 0 else { return }
        cmds.append(RenderUIDrawCmd(indexOffset: cmdStartIndex, indexCount: count, scissorRectPxTopLeft: currentScissorRect))
        cmdStartIndex = indices.count
    }

    private func sanitizeClipRect(_ r: CGRect) -> CGRect {
        if r.isNull || r.isInfinite { return CGRect(x: 0, y: 0, width: 0, height: 0) }
        if !r.origin.x.isFinite || !r.origin.y.isFinite || !r.size.width.isFinite || !r.size.height.isFinite {
            return CGRect(x: 0, y: 0, width: 0, height: 0)
        }
        if r.size.width <= 0 || r.size.height <= 0 { return CGRect(x: 0, y: 0, width: 0, height: 0) }
        return r
    }

    private func setScissorRectPxTopLeft(_ r: CGRect?) {
        let next = r.map(sanitizeClipRect)
        if currentScissorRect == next { return }
        flushDrawCmdIfNeeded()
        currentScissorRect = next
    }

    private func pushClipRect(_ r: CGRect) {
        let next: CGRect = {
            if let prev = clipStack.last {
                return sanitizeClipRect(prev.intersection(r))
            }
            return sanitizeClipRect(r)
        }()
        clipStack.append(next)
        setScissorRectPxTopLeft(next)
    }

    private func popClipRect() {
        guard !clipStack.isEmpty else { return }
        clipStack.removeLast()
        if let prev = clipStack.last {
            setScissorRectPxTopLeft(prev)
        } else {
            setScissorRectPxTopLeft(nil)
        }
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

    // MARK: - Scrollbar helpers

    private func scrollbarTrackRect(viewportPx: CGRect) -> CGRect {
        let w = max(0, style.scrollbarWidth)
        if w <= 0 { return CGRect(x: viewportPx.maxX, y: viewportPx.minY, width: 0, height: viewportPx.height) }
        return CGRect(x: viewportPx.maxX - w, y: viewportPx.minY, width: w, height: viewportPx.height)
    }

    private func scrollbarThumbRectY(trackPx: CGRect, contentHeightPx: CGFloat, scrollYPx: CGFloat) -> CGRect {
        let pad = max(0, style.scrollbarPadding)
        let inner = trackPx.insetBy(dx: pad, dy: pad)
        if inner.width <= 0 || inner.height <= 0 {
            return CGRect(x: trackPx.minX, y: trackPx.minY, width: 0, height: 0)
        }

        let vpH = inner.height
        let cH = max(0.0, contentHeightPx)
        let maxScroll = max(0.0, cH - vpH)
        let thumbH: CGFloat = {
            if cH <= 1e-3 { return vpH }
            let raw = (vpH * vpH) / cH
            return min(vpH, max(style.scrollbarMinThumbHeight, raw))
        }()
        let travel = max(1e-3, vpH - thumbH)
        let t = (maxScroll > 1e-3) ? min(max(scrollYPx / maxScroll, 0), 1) : 0
        let y = inner.minY + travel * t
        return CGRect(x: inner.minX, y: y, width: inner.width, height: thumbH)
    }

    private func drawScrollbarY(viewportPx: CGRect, contentHeightPx: CGFloat, scrollYPx: CGFloat, thumbIdY: UInt64) {
        let track = scrollbarTrackRect(viewportPx: viewportPx)
        guard track.width > 0, track.height > 0 else { return }

        fillRect(track, style.scrollbarTrackBg)
        strokeRect(track, style.scrollbarBorder, thickness: 1)

        let thumb = scrollbarThumbRectY(trackPx: track, contentHeightPx: contentHeightPx, scrollYPx: scrollYPx)
        guard thumb.width > 0, thumb.height > 0 else { return }

        let hovered = hasPointerPos && thumb.contains(pointerPosPx)
        let bg: SIMD4<Float> = {
            if activeId == thumbIdY { return style.scrollbarThumbActive }
            if hovered { return style.scrollbarThumbHover }
            return style.scrollbarThumbBg
        }()
        fillRect(thumb, bg)
        strokeRect(thumb, style.scrollbarBorder, thickness: 1)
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

