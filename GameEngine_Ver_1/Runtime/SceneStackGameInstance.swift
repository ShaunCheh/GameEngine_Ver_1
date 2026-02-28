import CoreGraphics
import Foundation
import simd

/// Default GameInstance implementation based on SceneStack.
///
/// Responsibilities migrated from EngineRuntime:
/// - SceneStack orchestration (update/render/input gating)
/// - Global menu behavior (HUD button + macOS ESC toggle)
/// - Overlay UI merge (ImmediateUI + Scene overlay + iOS virtual controls)
/// - Pointer capture policy (requested via host port)
final class SceneStackGameInstance: GameInstance {
    private let menuScene: MenuScene
    private let sceneEntries: [SceneSwitchEntry]
    private let sceneStack: SceneStack

#if os(iOS)
    private var virtualControls = VirtualControlsSystem()
#endif

#if os(macOS)
    private var prevPressedKeys: Set<InputSystem.KeyCode> = []
    private var prevPressedMouseButtons: Set<InputSystem.MouseButton> = []

    // Debug pick HUD state (macOS).
    private var pickHudLastHover: RenderPickResult? = nil
    private var pickHudLastClick: RenderPickResult? = nil
    private var pickHudLastHoverRequestPos: CGPoint? = nil
    private var pickHudFrameCounter: UInt64 = 0
#endif

    init(
        rootScene: GameScene,
        sceneEntries: [SceneSwitchEntry],
        menuScene: MenuScene = MenuScene()
    ) {
        self.menuScene = menuScene
        self.sceneEntries = sceneEntries
        self.sceneStack = SceneStack(root: rootScene)
    }

    func tickFrame(ctx: GameHostFrameContext) -> RenderFrame {
        let display = ctx.display
        let layout = ctx.viewportLayout
        let rawInput = ctx.rawInput

        let windowSizePx = layout.windowPixelSize
        let mainViewportRectPx: CGRect = layout.viewports.first?.rectPxTopLeft ?? .zero

        // Consume completed GPU pick results (async from the renderer).
        // If the current viewer is in CPU picking mode, we ignore GPU results to avoid stale updates.
        let picks = ctx.takeLatestPickResults()
        if !picks.isEmpty {
            for pick in picks {
#if DEBUG
                print("[Pick] consume result kind=\(pick.kind) serial=\(pick.debugSerial) mesh=\(pick.mesh) joint=\(pick.jointIndex) topNonMenu=\(sceneStack.topNonMenu.sceneId)")
#endif
                // Only apply picks to the current top gameplay scene (not the menu overlay).
                if let viewer = sceneStack.topNonMenu as? Nier2BSkeletonViewerScene,
                   viewer.debugPickBackend == .gpu,
                   viewer.acceptsPick(mesh: pick.mesh)
                {
                    switch pick.kind {
                    case .click:
#if os(macOS)
                        pickHudLastClick = pick
#endif
                        viewer.setSelectedSkeletonBone(pick.jointIndex)
                    case .hover:
#if os(macOS)
                        pickHudLastHover = pick
#endif
                        viewer.setHoveredPickJointIndex(pick.jointIndex)
                    }
                } else {
#if DEBUG
                    print("[Pick] drop result: topNonMenu not viewer or mesh mismatch (mesh=\(pick.mesh))")
#endif
                }
            }
        }

#if os(macOS)
        pickHudFrameCounter &+= 1
#endif

#if os(macOS)
        // Track mouse button edges (for click-release triggers).
        let leftWasDown = prevPressedMouseButtons.contains(.left)
        let leftIsDown = rawInput.pressedMouseButtons.contains(.left)
        let leftReleasedThisFrame = leftWasDown && !leftIsDown
        prevPressedMouseButtons = rawInput.pressedMouseButtons
#else
        let leftReleasedThisFrame = false
#endif

#if os(macOS)
        // Mouse unlock modifier (hold Option to release cursor).
        let optionDown = rawInput.pressedKeys.contains(58) || rawInput.pressedKeys.contains(61) // L/R Option
#else
        let optionDown = false
#endif

#if os(macOS)
        // Toggle menu (ESC): keyCode 53 on typical macOS hardware.
        let escKeyCode = 53
        if rawInput.pressedKeys.contains(escKeyCode), !prevPressedKeys.contains(escKeyCode) {
            let wasMenuOnTop = (sceneStack.top.sceneId == MenuScene.sceneIdStatic)
            if wasMenuOnTop {
                sceneStack.enqueue(.pop)
            } else {
                sceneStack.enqueue(.push(menuScene))
            }
            // ESC toggle is applied immediately (matches prior behavior).
            sceneStack.applyPendingActions()
            let isMenuOnTop = (sceneStack.top.sceneId == MenuScene.sceneIdStatic)
            if wasMenuOnTop != isMenuOnTop {
                sceneStack.topNonMenu.onMenuVisibilityChanged(isVisible: isMenuOnTop, rawPressedKeys: rawInput.pressedKeys)
                if !isMenuOnTop {
                    menuScene.debugMenuState.resetNavigation()
                }
            }
        }
        prevPressedKeys = rawInput.pressedKeys
#endif

        // UI frame begin
        ctx.ui.beginFrame(windowSizePx: windowSizePx, input: rawInput, fontAtlas: ctx.fontAtlas)

        let makeOverlayCtx: () -> SceneOverlayUIContext = { [unowned self] in
            SceneOverlayUIContext(
                ui: ctx.ui,
                fontAtlas: ctx.fontAtlas,
                assets: ctx.assets,
                display: display,
                windowSizePx: windowSizePx,
                mainViewportRectPxTopLeft: mainViewportRectPx,
                rawInput: rawInput,
                currentScene: self.sceneStack.topNonMenu,
                sceneStackDepth: self.sceneStack.scenes.count,
                sceneEntries: self.sceneEntries,
                enqueue: { [weak self] action in
                    self?.sceneStack.enqueue(action)
                },
                requestOrientationLock: ctx.requestOrientationLock
            )
        }

        var isMenuOnTopNow = (sceneStack.top.sceneId == MenuScene.sceneIdStatic)
        var sceneOverlayDrawList = sceneStack.top.buildOverlayUI(ctx: makeOverlayCtx()) ?? RenderUIDrawList()

        // Click release -> select a skeleton bone.
        //
        // Rule:
        // - Only pick when menu is NOT on top.
        // - Hit test is against skeleton entities only (renderer-side).
        if !isMenuOnTopNow, let viewer = sceneStack.topNonMenu as? Nier2BSkeletonViewerScene {
            // iOS: touch ended
            let endedTouchPos: CGPoint? = rawInput.touches.first(where: { $0.phase == .ended })?.positionPx

#if os(macOS)
            let mouseReleasePos: CGPoint? = (leftReleasedThisFrame && rawInput.hasPointerPositionPx) ? rawInput.pointerPositionPx : nil
#else
            let mouseReleasePos: CGPoint? = nil
#endif

            if let p = endedTouchPos ?? mouseReleasePos {
#if DEBUG
                print("[Pick] request at px=\(p) serial=\(rawInput.serial) scene=\(viewer.sceneId)")
#endif
                // If the user is manipulating the gizmo, do not treat mouse release as a skeleton pick.
                if viewer.isGizmoDragging {
                    // gizmoDragState will clear in scene.update() on release edge.
                } else {
                switch viewer.debugPickBackend {
                case .gpu:
                    // Clear selection immediately; if a hit happens, it will be applied when the pick result arrives.
                    viewer.setSelectedSkeletonBone(nil)
                    ctx.requestPick(RenderPickRequest(positionPxTopLeft: p, debugSerial: rawInput.serial, kind: .click))
                case .cpu:
                    let j = viewer.cpuPickJointIndex(positionPxTopLeft: p, viewportRectPxTopLeft: mainViewportRectPx)
                    viewer.setSelectedSkeletonBone(j)
                }
                }
            }

#if os(macOS)
            // Hover pick probe (for debugging cursor->bone mapping).
            if viewer.debugHoverPickEnabled, rawInput.hasPointerPositionPx, !viewer.isGizmoDragging {
                let p = rawInput.pointerPositionPx
                let movedEnough: Bool = {
                    guard let prev = pickHudLastHoverRequestPos else { return true }
                    let dx = p.x - prev.x
                    let dy = p.y - prev.y
                    return (dx * dx + dy * dy) >= 1.0
                }()
                let rateOk = (pickHudFrameCounter % 3) == 0 // ~20Hz at 60fps
                if movedEnough || rateOk {
                    pickHudLastHoverRequestPos = p
                    switch viewer.debugPickBackend {
                    case .gpu:
                        viewer.setHoveredPickJointIndex(nil)
                        ctx.requestPick(RenderPickRequest(positionPxTopLeft: p, debugSerial: rawInput.serial, kind: .hover))
                    case .cpu:
                        let j = viewer.cpuPickJointIndex(positionPxTopLeft: p, viewportRectPxTopLeft: mainViewportRectPx)
                        viewer.setHoveredPickJointIndex(j)
                    }
                }
            }
#endif
        }

        // Top-left menu button (HUD). Only shown when the menu is NOT visible.
        let s = max(1.0, display.scale)
        if !isMenuOnTopNow, sceneStack.top.wantsHudOpenMenuButton {
            let safeLeftPx = display.safeAreaInsets.left * s
            let safeTopPx = display.safeAreaInsets.top * s
            let marginPx = 12 * s
            let w = 96 * s
            let h = ctx.ui.style.widgetHeight
            let r = CGRect(x: safeLeftPx + marginPx, y: safeTopPx + marginPx, width: w, height: h)
            if ctx.ui.buttonAt("菜单##hud.openMenu", rectPx: r) {
                sceneStack.enqueue(.push(menuScene))
                // Apply immediately so this frame also blocks gameplay input (matches old menu behavior).
                sceneStack.applyPendingActions()
                isMenuOnTopNow = (sceneStack.top.sceneId == MenuScene.sceneIdStatic)
                if isMenuOnTopNow {
                    sceneStack.topNonMenu.onMenuVisibilityChanged(isVisible: true, rawPressedKeys: rawInput.pressedKeys)
                    // Build menu overlay immediately in the same frame.
                    sceneOverlayDrawList = sceneStack.top.buildOverlayUI(ctx: makeOverlayCtx()) ?? RenderUIDrawList()
                }
            }
        }

        // iOS virtual controls (self-drawn overlay + input synthesis)
        var virtualControlsOut: VirtualControlsSystem.FrameOutput? = nil
#if os(iOS)
        let wantsVirtualControls = (!isMenuOnTopNow && sceneStack.top.wantsVirtualController)
        if wantsVirtualControls {
            virtualControlsOut = virtualControls.step(
                input: rawInput,
                display: display,
                windowSizePx: windowSizePx,
                fontAtlas: ctx.fontAtlas
            )
        } else {
            virtualControls.resetAll()
        }
#endif

        // Merge overlay draw lists: ImmediateUI + Scene overlay + VirtualControls.
        let immediateDrawList = ctx.ui.endFrame()
        var mergedDrawList = RenderUIDrawList()
        if !immediateDrawList.isEmpty {
            mergedDrawList.append(immediateDrawList)
        }
        if !sceneOverlayDrawList.isEmpty {
            mergedDrawList.append(sceneOverlayDrawList)
        }
        if let vc = virtualControlsOut, !vc.drawList.isEmpty {
            mergedDrawList.append(vc.drawList)
        }

#if os(macOS)
        // Debug Pick HUD: draw cursor crosshair + picked bone info next to the pointer.
        if let viewer = sceneStack.topNonMenu as? Nier2BSkeletonViewerScene,
           viewer.debugPickHudEnabled,
           rawInput.hasPointerPositionPx
        {
            let p = rawInput.pointerPositionPx

            @inline(__always)
            func decodeJoint(packed: UInt32, alpha: UInt8) -> Int? {
                if alpha == 0 { return nil }
                return Int(packed & 0xFFF)
            }

            let s = max(1.0, display.scale)
            let crossHalf: CGFloat = 7 * s
            let thick: CGFloat = max(1, 2 * s)
            let pad: CGFloat = 6 * s
            let tipOffset: CGFloat = 14 * s

            var b = RenderUIBuilder(fontAtlas: ctx.fontAtlas)

            // Crosshair at cursor.
            b.addFilledRect(CGRect(x: p.x - crossHalf, y: p.y - thick * 0.5, width: crossHalf * 2, height: thick),
                            color: SIMD4<Float>(1, 1, 0, 0.92))
            b.addFilledRect(CGRect(x: p.x - thick * 0.5, y: p.y - crossHalf, width: thick, height: crossHalf * 2),
                            color: SIMD4<Float>(1, 1, 0, 0.92))

            let hover = pickHudLastHover
            let click = pickHudLastClick

            let hoverTop = hover.flatMap { decodeJoint(packed: $0.packedTopLeft, alpha: $0.alphaTopLeft) }
            let hoverMetal = hover.flatMap { decodeJoint(packed: $0.packedMetalFlipped, alpha: $0.alphaMetalFlipped) }
            let clickTop = click.flatMap { decodeJoint(packed: $0.packedTopLeft, alpha: $0.alphaTopLeft) }
            let clickMetal = click.flatMap { decodeJoint(packed: $0.packedMetalFlipped, alpha: $0.alphaMetalFlipped) }

            var lines: [String] = []
            lines.append("pos=(\(Int(p.x)),\(Int(p.y))) serial=\(rawInput.serial)")
            if let h = hover {
                lines.append("hover: chosen=\(h.jointIndex) top=\(hoverTop.map(String.init) ?? "nil") metal=\(hoverMetal.map(String.init) ?? "nil") a(top=\(h.alphaTopLeft) metal=\(h.alphaMetalFlipped)) packed(top=\(h.packedTopLeft) metal=\(h.packedMetalFlipped))")
            } else {
                lines.append("hover: (none)")
            }
            if let c = click {
                lines.append("click: chosen=\(c.jointIndex) top=\(clickTop.map(String.init) ?? "nil") metal=\(clickMetal.map(String.init) ?? "nil") a(top=\(c.alphaTopLeft) metal=\(c.alphaMetalFlipped)) serial=\(c.debugSerial)")
            } else {
                lines.append("click: (none)")
            }

            // Gizmo debug overlay (hot/active axis + raw/snap angles) for validating delta/absolute + Shift snapping.
            let shiftDown = rawInput.pressedKeys.contains(56) || rawInput.pressedKeys.contains(60) // L/R Shift
            let hotAxis = viewer.debugGizmoHotAxis?.rawValue ?? "nil"
            let activeAxis = viewer.debugGizmoActiveAxis?.rawValue ?? "nil"
            lines.append("gizmo: hot=\(hotAxis) active=\(activeAxis)")
            if let a = viewer.debugGizmoAnglesDeg() {
                @inline(__always) func f2(_ v: Float) -> String { String(format: "%.2f", v) }
                let stepStr = String(format: "%.1f", viewer.debugGizmoSnapStepDeg)
                lines.append("gizmoAngle(\(viewer.debugGizmoDragModeName)): raw=\(f2(a.rawDeg))° snap=\(f2(a.snappedDeg))° applied=\(f2(a.appliedDeg))° step=\(stepStr)° shift=\(shiftDown)")
            }

            // Tooltip background.
            let lh = ctx.fontAtlas.lineHeightPx()
            var maxW: CGFloat = 0
            for t in lines {
                maxW = max(maxW, ctx.fontAtlas.measure(text: t).width)
            }
            let tipW = maxW + pad * 2
            let tipH = CGFloat(lines.count) * lh + pad * 2
            let tipRect = CGRect(x: p.x + tipOffset, y: p.y + tipOffset, width: tipW, height: tipH)
            b.addFilledRect(tipRect, color: SIMD4<Float>(0, 0, 0, 0.65))
            b.addStrokeRect(tipRect, color: SIMD4<Float>(1, 1, 1, 0.35), thickness: 1)
            for (i, t) in lines.enumerated() {
                let y = tipRect.minY + pad + CGFloat(i) * lh
                b.addText(t, topLeftPx: CGPoint(x: tipRect.minX + pad, y: y), color: SIMD4<Float>(1, 1, 1, 0.95))
            }

            let hud = b.finishDrawList()
            if !hud.isEmpty { mergedDrawList.append(hud) }
        }
#endif

        let uiFrame: RenderUIFrame? = {
            guard !mergedDrawList.isEmpty else { return nil }
            return RenderUIFrame(drawList: mergedDrawList, atlasTexture: ctx.fontAtlas.texture)
        }()

        // Update scenes (bottom -> top), with input filtered by stack policies.
        let updateScenes = sceneStack.updateScenes()
        for s in updateScenes {
            guard let idx = sceneStack.scenes.firstIndex(where: { ObjectIdentifier($0) == ObjectIdentifier(s) }) else {
                continue
            }

            var sceneInput = rawInput
            if sceneStack.isInputBlockedBelow(index: idx) {
                sceneInput.pointerDeltaPx = .zero
                sceneInput.scrollDelta = .zero
                sceneInput.magnificationDelta = 0
                sceneInput.rotationDeltaRad = 0
                sceneInput.pressedMouseButtons = []
                sceneInput.pressedKeys = []
                sceneInput.touches = []
                sceneInput.hasPointerPositionPx = false
            } else if optionDown {
                // When cursor is released (Option held), prevent mouse movement from driving camera look.
                sceneInput.pointerDeltaPx = .zero
            }

#if os(iOS)
            if let vc = virtualControlsOut, !sceneStack.isInputBlockedBelow(index: idx) {
                // Touches consumed by the virtual controls should not leak to ANY scene below
                // (even if input is otherwise allowed through).
                if !vc.consumedTouchIds.isEmpty, !sceneInput.touches.isEmpty {
                    sceneInput.touches.removeAll(where: { vc.consumedTouchIds.contains($0.id) })
                }

                // Synthetic gameplay inputs are injected only into the TOP scene.
                if ObjectIdentifier(s) == ObjectIdentifier(sceneStack.top) {
                    sceneInput.pressedKeys.formUnion(vc.syntheticPressedKeys)
                    sceneInput.pointerDeltaPx.x += vc.syntheticPointerDeltaPx.x
                    sceneInput.pointerDeltaPx.y += vc.syntheticPointerDeltaPx.y
                }
            }
#endif

            s.update(input: sceneInput, viewportRectPxTopLeft: mainViewportRectPx, assets: ctx.assets)
        }

        // Pointer capture (FPS-style): lock cursor to window center in Fly mode (macOS).
        let captureMode: PresentationSystem.PointerCaptureMode =
            (isMenuOnTopNow || optionDown || !sceneStack.top.wantsPointerLockedToCenter) ? .free : .lockedCenter
        ctx.requestPointerCapture(captureMode)

        // Render selection (SceneStackPolicy gating).
        let renderScenes = sceneStack.renderScenes()
        let baseScene = renderScenes.first ?? sceneStack.scenes.first!
        let baseOutput = baseScene.renderOutput(display: display, viewportLayout: layout)

        var extraPasses = baseOutput.extraPasses
        if renderScenes.count > 1 {
            for s in renderScenes.dropFirst() {
                let out = s.renderOutput(display: display, viewportLayout: layout)
                if !out.extraPasses.isEmpty {
                    extraPasses.append(contentsOf: out.extraPasses)
                }
            }
        }

        let frame = RenderFrame(
            camera: baseOutput.mainCamera,
            lighting: baseOutput.mainLighting,
            items: baseOutput.mainItems,
            debugLineBatches: baseOutput.mainDebugLineBatches,
            extraPasses: extraPasses,
            ui: uiFrame
        )

        // Apply stack mutations requested during this frame (menu buttons / ESC).
        let wasMenuOnTop = isMenuOnTopNow
        let menuUnderSceneBeforeApply = sceneStack.topNonMenu
        sceneStack.applyPendingActions()
        let isMenuOnTopAfter = (sceneStack.top.sceneId == MenuScene.sceneIdStatic)
        if wasMenuOnTop != isMenuOnTopAfter {
            // When closing the menu, notify the scene that WAS underneath it (not a newly pushed overlay scene).
            let targetScene = wasMenuOnTop ? menuUnderSceneBeforeApply : sceneStack.topNonMenu
            targetScene.onMenuVisibilityChanged(isVisible: isMenuOnTopAfter, rawPressedKeys: rawInput.pressedKeys)
            if !isMenuOnTopAfter {
                menuScene.debugMenuState.resetNavigation()
            }
        }

        return frame
    }

    func onFocusLost() {
#if os(iOS)
        virtualControls.resetAll()
#endif
#if os(macOS)
        prevPressedKeys.removeAll(keepingCapacity: true)
#endif
    }
}

