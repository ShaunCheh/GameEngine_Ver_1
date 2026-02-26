import CoreGraphics
import Foundation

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

        // Consume completed pick results (async from the renderer).
        if let pick = ctx.takeLatestPickResult() {
#if DEBUG
            print("[Pick] consume result mesh=\(pick.mesh) joint=\(pick.jointIndex) topNonMenu=\(sceneStack.topNonMenu.sceneId)")
#endif
            // Only apply picks to the current top gameplay scene (not the menu overlay).
            if let viewer = sceneStack.topNonMenu as? Nier2BSkeletonViewerScene {
                if viewer.acceptsPick(mesh: pick.mesh) {
                    viewer.setSelectedSkeletonBone(pick.jointIndex)
                } else {
#if DEBUG
                    print("[Pick] drop result: viewer.acceptsPick=false mesh=\(pick.mesh)")
#endif
                }
            }
        }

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
                display: display,
                windowSizePx: windowSizePx,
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

        // Click release -> request a skeleton pick (GPU picking, async).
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
                // Clear selection immediately; if a hit happens, it will be applied when the pick result arrives.
                viewer.setSelectedSkeletonBone(nil)
                ctx.requestPick(RenderPickRequest(positionPxTopLeft: p))
            }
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

            s.update(input: sceneInput, viewportRectPxTopLeft: mainViewportRectPx)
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

