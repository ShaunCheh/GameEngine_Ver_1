import CoreGraphics
import simd

/// Engine-internal, self-drawn virtual controls (Metal UI overlay).
///
/// Design goals (Scheme A):
/// - Multi-touch hit-test + capture, ONLY within the virtual controls regions.
/// - Synthesize gameplay inputs (W/A/S/D + Space) + look delta (pointerDeltaPx) into the Scene's input.
/// - Produce a `RenderUIDrawList` so controls render in the same UI overlay pipeline.
final class VirtualControlsSystem {
    struct FrameOutput {
        var syntheticPressedKeys: Set<InputSystem.KeyCode> = []
        var syntheticPointerDeltaPx: CGPoint = .zero
        var consumedTouchIds: Set<Int> = []
        var drawList: RenderUIDrawList = RenderUIDrawList()
    }

    // MARK: - Config

    struct Config: Equatable {
        var marginPx: CGFloat = 18
        var dpadRadiusPx: CGFloat = 84
        var dpadThumbRadiusPx: CGFloat = 34
        var dpadDeadzoneRatio: CGFloat = 0.22

        var jumpRadiusPx: CGFloat = 58

        /// Look pad region start (x ratio in [0,1]). Default: right half.
        var lookRegionXMinRatio: CGFloat = 0.5

        /// Pointer delta multiplier for look.
        var lookSensitivity: CGFloat = 1.0
    }

    var config = Config()

    // MARK: - State (persistent across frames)

    private var dpadTouchId: Int? = nil
    private var dpadTouchPosPx: CGPoint = .zero

    private var jumpTouchId: Int? = nil
    private var jumpIsDown: Bool = false

    private var lookTouchId: Int? = nil
    private var lookLastPosPx: CGPoint = .zero

    func resetAll() {
        dpadTouchId = nil
        dpadTouchPosPx = .zero

        jumpTouchId = nil
        jumpIsDown = false

        lookTouchId = nil
        lookLastPosPx = .zero
    }

    // MARK: - Step

    func step(
        input: InputSystem.InputSnapshot,
        display: PresentationSystem.DisplayState,
        windowSizePx: CGSize,
        fontAtlas: CoreTextFontAtlas
    ) -> FrameOutput {
        var out = FrameOutput()

        guard windowSizePx.width > 1, windowSizePx.height > 1 else { return out }

        // Edge-like signals within this snapshot drain (frame-sampled input can contain began+ended in one frame).
        var jumpPressedThisFrame = false

        // Layout in pixel space (top-left origin, y down).
        let s = max(1, display.scale)

        let layout: VirtualControlsLayout = {
#if os(iOS)
            return IOSVirtualControlsLayoutPolicy.layout
#else
            return VirtualControlsLayout.default(
                marginPts: Double(config.marginPx),
                dpadRadiusPts: Double(config.dpadRadiusPx),
                buttonARadiusPts: Double(config.jumpRadiusPx)
            )
#endif
        }()

        let dpadGeom = VirtualControlsLayoutMath.geometry(layout: layout.dpad, display: display, windowSizePx: windowSizePx)
        let jumpGeom = VirtualControlsLayoutMath.geometry(layout: layout.buttonA, display: display, windowSizePx: windowSizePx)

        let dpadCenter = dpadGeom.centerPx
        let dpadRadiusPx = dpadGeom.radiusPx
        let jumpCenter = jumpGeom.centerPx
        let jumpRadiusPx = jumpGeom.radiusPx

        let dpadThumbRadiusPx: CGFloat = {
            let ratio = config.dpadThumbRadiusPx / max(1.0, config.dpadRadiusPx)
            let r = dpadRadiusPx * ratio
            return max(10 * s, min(dpadRadiusPx * 0.6, r))
        }()

        let lookRegion = CGRect(
            x: windowSizePx.width * config.lookRegionXMinRatio,
            y: 0,
            width: windowSizePx.width * (1 - config.lookRegionXMinRatio),
            height: windowSizePx.height
        )

        // Helpers
        func dist2(_ a: CGPoint, _ b: CGPoint) -> CGFloat {
            let dx = a.x - b.x
            let dy = a.y - b.y
            return dx * dx + dy * dy
        }
        func insideCircle(_ p: CGPoint, _ c: CGPoint, r: CGFloat) -> Bool {
            dist2(p, c) <= r * r
        }
        func clampVector(_ v: CGPoint, maxLen: CGFloat) -> CGPoint {
            let len2 = v.x * v.x + v.y * v.y
            if len2 <= maxLen * maxLen { return v }
            let len = sqrt(max(1e-6, len2))
            let k = maxLen / len
            return CGPoint(x: v.x * k, y: v.y * k)
        }

        // 1) Process touches (events since last drain).
        for t in input.touches {
            let p = t.positionPx
            switch t.phase {
            case .began:
                // Capture priority: DPad -> Jump -> Look
                if dpadTouchId == nil, insideCircle(p, dpadCenter, r: dpadRadiusPx * 1.15) {
                    dpadTouchId = t.id
                    dpadTouchPosPx = p
                    out.consumedTouchIds.insert(t.id)
                } else if jumpTouchId == nil, insideCircle(p, jumpCenter, r: jumpRadiusPx * 1.15) {
                    jumpTouchId = t.id
                    jumpIsDown = true
                    jumpPressedThisFrame = true
                    out.consumedTouchIds.insert(t.id)
                } else if lookTouchId == nil, lookRegion.contains(p),
                          !insideCircle(p, jumpCenter, r: jumpRadiusPx * 1.25),
                          !insideCircle(p, dpadCenter, r: dpadRadiusPx * 1.25) {
                    lookTouchId = t.id
                    lookLastPosPx = p
                    out.consumedTouchIds.insert(t.id)
                }

            case .moved:
                if t.id == dpadTouchId {
                    dpadTouchPosPx = p
                    out.consumedTouchIds.insert(t.id)
                } else if t.id == jumpTouchId {
                    // Keep jump pressed while finger is down (even if it drifts).
                    jumpIsDown = true
                    out.consumedTouchIds.insert(t.id)
                } else if t.id == lookTouchId {
                    let dx = (p.x - lookLastPosPx.x) * config.lookSensitivity
                    // Touch UX: invert vertical look so "finger up/down" matches expected camera up/down on iOS.
                    let dy = (lookLastPosPx.y - p.y) * config.lookSensitivity
                    out.syntheticPointerDeltaPx.x += dx
                    out.syntheticPointerDeltaPx.y += dy
                    lookLastPosPx = p
                    out.consumedTouchIds.insert(t.id)
                }

            case .ended, .cancelled:
                if t.id == dpadTouchId {
                    dpadTouchId = nil
                    dpadTouchPosPx = .zero
                    out.consumedTouchIds.insert(t.id)
                }
                if t.id == jumpTouchId {
                    jumpTouchId = nil
                    jumpIsDown = false
                    out.consumedTouchIds.insert(t.id)
                }
                if t.id == lookTouchId {
                    lookTouchId = nil
                    lookLastPosPx = .zero
                    out.consumedTouchIds.insert(t.id)
                }
            }
        }

        // 2) Synthesize keys from current virtual control states.
        let kA = 0, kS = 1, kD = 2, kW = 13
        let kSpace = 49

        if let _ = dpadTouchId {
            let vRaw = CGPoint(x: dpadTouchPosPx.x - dpadCenter.x, y: dpadTouchPosPx.y - dpadCenter.y)
            let v = clampVector(vRaw, maxLen: dpadRadiusPx)
            let dead = dpadRadiusPx * max(0, min(0.9, config.dpadDeadzoneRatio))

            if v.x > dead { out.syntheticPressedKeys.insert(kD) }
            if v.x < -dead { out.syntheticPressedKeys.insert(kA) }
            // y down: negative y means "up" -> W
            if v.y < -dead { out.syntheticPressedKeys.insert(kW) }
            if v.y > dead { out.syntheticPressedKeys.insert(kS) }
        }

        if jumpIsDown || jumpPressedThisFrame {
            out.syntheticPressedKeys.insert(kSpace)
        }

        // 3) Build UI draw list (DPad + A button).
        var b = RenderUIBuilder(fontAtlas: fontAtlas)

        // DPad background + thumb.
        do {
            let strokeWidthPx: CGFloat = max(1, s)
            let bg = SIMD4<Float>(0.0, 0.0, 0.0, 0.22)
            let stroke = SIMD4<Float>(1.0, 1.0, 1.0, 0.22)
            let thumb = SIMD4<Float>(1.0, 1.0, 1.0, 0.18)
            // Ring-ish outline: draw an outer circle, then the inner fill on top.
            b.addFilledCircle(centerPx: dpadCenter, radiusPx: dpadRadiusPx + strokeWidthPx, color: stroke, segments: 40)
            b.addFilledCircle(centerPx: dpadCenter, radiusPx: dpadRadiusPx, color: bg, segments: 40)

            let vRaw = CGPoint(x: dpadTouchPosPx.x - dpadCenter.x, y: dpadTouchPosPx.y - dpadCenter.y)
            let v = (dpadTouchId != nil) ? clampVector(vRaw, maxLen: dpadRadiusPx - dpadThumbRadiusPx) : .zero
            let thumbCenter = CGPoint(x: dpadCenter.x + v.x, y: dpadCenter.y + v.y)
            b.addFilledCircle(centerPx: thumbCenter, radiusPx: dpadThumbRadiusPx, color: thumb)
        }

        // Jump button.
        do {
            let strokeWidthPx: CGFloat = max(1, s)
            let base = SIMD4<Float>(0.15, 0.55, 1.0, jumpIsDown ? 0.42 : 0.26)
            let stroke = SIMD4<Float>(1.0, 1.0, 1.0, 0.20)
            b.addFilledCircle(centerPx: jumpCenter, radiusPx: jumpRadiusPx + strokeWidthPx, color: stroke, segments: 40)
            b.addFilledCircle(centerPx: jumpCenter, radiusPx: jumpRadiusPx, color: base, segments: 40)
            b.addCenteredText("A", centerPx: jumpCenter, color: SIMD4<Float>(1, 1, 1, 0.85))
        }

        out.drawList = b.finishDrawList()
        return out
    }
}

