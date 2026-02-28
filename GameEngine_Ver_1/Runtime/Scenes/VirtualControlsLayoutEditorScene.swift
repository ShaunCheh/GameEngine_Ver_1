#if os(iOS)
import CoreGraphics
import Foundation
import simd

/// Full-screen editor for on-screen virtual controls layout (iOS).
final class VirtualControlsLayoutEditorScene: GameScene {
    let sceneId: String = "scene.ios.virtualControls.layoutEditor"
    let sceneTitle: String = "虚拟按键布局编辑器 / Virtual Controls Layout"

    // Freeze gameplay update, but keep rendering as background for easier placement.
    var policy: SceneStackPolicy = SceneStackPolicy(allowsUpdateBelow: false, allowsRenderBelow: true, allowsInputBelow: false)

    var wantsPointerLockedToCenter: Bool { false }
    var wantsVirtualController: Bool { false }
    var wantsHudOpenMenuButton: Bool { false }

    func debugMenuSections() -> [DebugMenuSection] { [] }

    func update(input: InputSystem.InputSnapshot, viewportRectPxTopLeft: CGRect, assets: AssetManager) {
        _ = input
        _ = viewportRectPxTopLeft
        _ = assets
        // Editor interaction is handled during overlay build for immediate visual feedback.
    }

    func renderOutput(display: PresentationSystem.DisplayState, viewportLayout: ViewportSystem.ViewportLayout) -> SceneRenderOutput {
        _ = display
        _ = viewportLayout
        let dummyCam = RenderCamera(viewMatrix: matrix_identity_float4x4, lens: PerspectiveLens())
        return SceneRenderOutput(
            mainCamera: dummyCam,
            mainLighting: .headlightPoint(),
            mainItems: [],
            mainDebugLineBatches: [],
            extraPasses: []
        )
    }

    // MARK: - State

    private var draftLayout: VirtualControlsLayout
    private var selected: VirtualControlsElementId? = nil

    private var dragTouchId: Int? = nil
    private var dragStartTouchPosPx: CGPoint = .zero
    private var dragStartCenterPx: CGPoint = .zero

    private var sliderTouchId: Int? = nil

    private var saveTouchId: Int? = nil
    private var saveTouchStartPosPx: CGPoint = .zero
    private var saveTouchCancelled: Bool = false

    init() {
        self.draftLayout = IOSVirtualControlsLayoutPolicy.layout
    }

    func buildOverlayUI(ctx: SceneOverlayUIContext) -> RenderUIDrawList? {
        let display = ctx.display
        let windowSizePx = ctx.windowSizePx
        guard windowSizePx.width > 1, windowSizePx.height > 1 else { return nil }

        let s = max(1.0, display.scale)
        let safe = display.safeAreaInsets
        let safeLeftPx = safe.left * s
        let safeRightPx = safe.right * s
        let safeTopPx = safe.top * s

        let marginPx: CGFloat = 12 * s

        func dist2(_ a: CGPoint, _ b: CGPoint) -> CGFloat {
            let dx = a.x - b.x
            let dy = a.y - b.y
            return dx * dx + dy * dy
        }
        func insideCircle(_ p: CGPoint, _ c: CGPoint, r: CGFloat) -> Bool {
            dist2(p, c) <= r * r
        }

        func radiusRangePts(for id: VirtualControlsElementId) -> (min: Double, max: Double) {
            switch id {
            case .dpad:
                return (min: 48, max: 180)
            case .buttonA:
                return (min: 36, max: 160)
            }
        }

        func getLayout(_ id: VirtualControlsElementId) -> VirtualControlsElementLayout {
            switch id {
            case .dpad:
                return draftLayout.dpad
            case .buttonA:
                return draftLayout.buttonA
            }
        }
        func setLayout(_ id: VirtualControlsElementId, _ newValue: VirtualControlsElementLayout) {
            switch id {
            case .dpad:
                draftLayout.dpad = newValue
            case .buttonA:
                draftLayout.buttonA = newValue
            }
        }
        func geometry(_ id: VirtualControlsElementId) -> VirtualControlsElementGeometry {
            VirtualControlsLayoutMath.geometry(layout: getLayout(id), display: display, windowSizePx: windowSizePx)
        }

        // Top panel (slider) + save button.
        let saveW: CGFloat = 104 * s
        let saveH: CGFloat = 36 * s
        let saveRect = CGRect(
            x: (windowSizePx.width - safeRightPx) - marginPx - saveW,
            y: safeTopPx + marginPx,
            width: saveW,
            height: saveH
        )

        let panelH: CGFloat = 74 * s
        let panelW: CGFloat = min(max(240 * s, windowSizePx.width * 0.55), 520 * s)
        let panelRect = CGRect(
            x: max(safeLeftPx + marginPx, (windowSizePx.width - panelW) * 0.5),
            y: safeTopPx + marginPx,
            width: panelW,
            height: panelH
        )

        let panelPaddingX: CGFloat = 16 * s
        let trackH: CGFloat = 10 * s
        let trackRect = CGRect(
            x: panelRect.minX + panelPaddingX,
            y: panelRect.maxY - (26 * s),
            width: panelRect.width - panelPaddingX * 2,
            height: trackH
        )
        let trackHitRect = trackRect.insetBy(dx: 0, dy: -12 * s)

        // MARK: - Input (touches)
        for t in ctx.rawInput.touches {
            let p = t.positionPx
            switch t.phase {
            case .began:
                if saveTouchId == nil, saveRect.contains(p) {
                    saveTouchId = t.id
                    saveTouchStartPosPx = p
                    saveTouchCancelled = false
                    continue
                }

                if sliderTouchId == nil, let sel = selected, trackHitRect.contains(p) {
                    sliderTouchId = t.id
                    let rr = radiusRangePts(for: sel)
                    let frac = min(1.0, max(0.0, (p.x - trackRect.minX) / max(1.0, trackRect.width)))
                    var l = getLayout(sel)
                    l.radiusPts = rr.min + Double(frac) * (rr.max - rr.min)
                    // Keep center, but clamp inside safe area for the new radius.
                    let g = VirtualControlsLayoutMath.geometry(layout: l, display: display, windowSizePx: windowSizePx)
                    let clamped = VirtualControlsLayoutMath.clampCenterPx(
                        centerPx: g.centerPx,
                        radiusPx: g.radiusPx,
                        display: display,
                        windowSizePx: windowSizePx
                    )
                    VirtualControlsLayoutMath.setCenterPx(clamped, layout: &l, display: display, windowSizePx: windowSizePx)
                    setLayout(sel, l)
                    continue
                }

                if dragTouchId == nil {
                    let dpadG = geometry(.dpad)
                    let aG = geometry(.buttonA)
                    if insideCircle(p, dpadG.centerPx, r: dpadG.radiusPx * 1.15) {
                        selected = .dpad
                        dragTouchId = t.id
                        dragStartTouchPosPx = p
                        dragStartCenterPx = dpadG.centerPx
                        continue
                    }
                    if insideCircle(p, aG.centerPx, r: aG.radiusPx * 1.15) {
                        selected = .buttonA
                        dragTouchId = t.id
                        dragStartTouchPosPx = p
                        dragStartCenterPx = aG.centerPx
                        continue
                    }
                }

            case .moved:
                if t.id == saveTouchId, !saveTouchCancelled {
                    let moved2 = dist2(p, saveTouchStartPosPx)
                    let thresh = 14 * s
                    if moved2 > thresh * thresh {
                        saveTouchCancelled = true
                    }
                }

                if t.id == sliderTouchId, let sel = selected {
                    let rr = radiusRangePts(for: sel)
                    let frac = min(1.0, max(0.0, (p.x - trackRect.minX) / max(1.0, trackRect.width)))
                    var l = getLayout(sel)
                    l.radiusPts = rr.min + Double(frac) * (rr.max - rr.min)
                    let g = VirtualControlsLayoutMath.geometry(layout: l, display: display, windowSizePx: windowSizePx)
                    let clamped = VirtualControlsLayoutMath.clampCenterPx(
                        centerPx: g.centerPx,
                        radiusPx: g.radiusPx,
                        display: display,
                        windowSizePx: windowSizePx
                    )
                    VirtualControlsLayoutMath.setCenterPx(clamped, layout: &l, display: display, windowSizePx: windowSizePx)
                    setLayout(sel, l)
                } else if t.id == dragTouchId, let sel = selected {
                    let delta = CGPoint(x: p.x - dragStartTouchPosPx.x, y: p.y - dragStartTouchPosPx.y)
                    let newCenter = CGPoint(x: dragStartCenterPx.x + delta.x, y: dragStartCenterPx.y + delta.y)
                    let g = geometry(sel)
                    let clamped = VirtualControlsLayoutMath.clampCenterPx(
                        centerPx: newCenter,
                        radiusPx: g.radiusPx,
                        display: display,
                        windowSizePx: windowSizePx
                    )
                    var l = getLayout(sel)
                    VirtualControlsLayoutMath.setCenterPx(clamped, layout: &l, display: display, windowSizePx: windowSizePx)
                    setLayout(sel, l)
                }

            case .ended, .cancelled:
                if t.id == sliderTouchId {
                    sliderTouchId = nil
                }
                if t.id == dragTouchId {
                    dragTouchId = nil
                }
                if t.id == saveTouchId {
                    if !saveTouchCancelled, saveRect.contains(p) {
                        IOSVirtualControlsLayoutPolicy.layout = draftLayout
                        ctx.enqueue(.pop)
                    }
                    saveTouchId = nil
                    saveTouchCancelled = false
                }
            }
        }

        // MARK: - Draw
        let dpadG = geometry(.dpad)
        let aG = geometry(.buttonA)

        var b = RenderUIBuilder(fontAtlas: ctx.fontAtlas)

        // Dim background (keep gameplay visible).
        b.addFilledRect(CGRect(origin: .zero, size: windowSizePx), color: SIMD4<Float>(0, 0, 0, 0.28))

        func drawElement(id: VirtualControlsElementId, geom g: VirtualControlsElementGeometry) {
            let isSel = (selected == id)
            let strokeWidth: CGFloat = isSel ? (3 * s) : max(1, s)
            let boxStroke = isSel ? SIMD4<Float>(1.0, 0.9, 0.2, 0.95) : SIMD4<Float>(1.0, 1.0, 1.0, 0.22)
            let ringStroke = SIMD4<Float>(1.0, 1.0, 1.0, isSel ? 0.35 : 0.22)

            b.addStrokeRect(g.containerRectPx, color: boxStroke, thickness: strokeWidth)
            b.addFilledCircle(centerPx: g.centerPx, radiusPx: g.radiusPx + max(1, s), color: ringStroke, segments: 40)

            switch id {
            case .dpad:
                let bg = SIMD4<Float>(0.0, 0.0, 0.0, 0.22)
                let thumb = SIMD4<Float>(1.0, 1.0, 1.0, 0.16)
                b.addFilledCircle(centerPx: g.centerPx, radiusPx: g.radiusPx, color: bg, segments: 40)
                b.addFilledCircle(centerPx: g.centerPx, radiusPx: g.radiusPx * 0.40, color: thumb, segments: 32)
            case .buttonA:
                let base = SIMD4<Float>(0.15, 0.55, 1.0, 0.28)
                b.addFilledCircle(centerPx: g.centerPx, radiusPx: g.radiusPx, color: base, segments: 40)
                b.addCenteredText("A", centerPx: g.centerPx, color: SIMD4<Float>(1, 1, 1, 0.90))
            }
        }

        drawElement(id: .dpad, geom: dpadG)
        drawElement(id: .buttonA, geom: aG)

        // Panel background.
        b.addFilledRect(panelRect, color: SIMD4<Float>(0.06, 0.06, 0.06, 0.92))
        b.addStrokeRect(panelRect, color: SIMD4<Float>(1, 1, 1, 0.12), thickness: max(1, s))

        // Panel text.
        let titleY = panelRect.minY + (10 * s)
        if let sel = selected {
            let rPts = getLayout(sel).radiusPts
            let name = (sel == .dpad) ? "摇杆" : "A键"
            b.addText("选中：\(name)  大小：\(Int(rPts))pt", topLeftPx: CGPoint(x: panelRect.minX + panelPaddingX, y: titleY), color: SIMD4<Float>(1, 1, 1, 0.88))
        } else {
            b.addText("点击摇杆或A键后可拖拽移动；上方滑条调大小", topLeftPx: CGPoint(x: panelRect.minX + panelPaddingX, y: titleY), color: SIMD4<Float>(1, 1, 1, 0.75))
        }

        // Slider track.
        let trackBg = (selected == nil) ? SIMD4<Float>(1, 1, 1, 0.10) : SIMD4<Float>(1, 1, 1, 0.18)
        b.addFilledRect(trackRect, color: trackBg)
        b.addStrokeRect(trackRect, color: SIMD4<Float>(0, 0, 0, 0.35), thickness: max(1, s))

        if let sel = selected {
            let rr = radiusRangePts(for: sel)
            let v = getLayout(sel).radiusPts
            let frac = CGFloat((v - rr.min) / max(1e-6, (rr.max - rr.min)))
            let x = trackRect.minX + min(trackRect.width, max(0, trackRect.width * frac))
            let thumbRect = CGRect(x: x - (6 * s), y: trackRect.minY - (6 * s), width: 12 * s, height: trackRect.height + 12 * s)
            b.addFilledRect(thumbRect, color: SIMD4<Float>(1, 0.9, 0.2, 0.95))
        }

        // Save button.
        let saveBg = (saveTouchId != nil && !saveTouchCancelled) ? SIMD4<Float>(0.15, 0.55, 1.0, 0.85) : SIMD4<Float>(0.15, 0.55, 1.0, 0.70)
        b.addFilledRect(saveRect, color: saveBg)
        b.addStrokeRect(saveRect, color: SIMD4<Float>(1, 1, 1, 0.18), thickness: max(1, s))
        b.addCenteredText("保存", centerPx: CGPoint(x: saveRect.midX, y: saveRect.midY), color: SIMD4<Float>(1, 1, 1, 0.92))

        return b.finishDrawList()
    }
}
#endif

