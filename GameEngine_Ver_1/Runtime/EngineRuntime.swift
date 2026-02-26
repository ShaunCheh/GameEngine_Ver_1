import Foundation
import MetalKit
import simd

final class EngineRuntime {

    typealias PresentationFeedFactory = (PresentationSystem.LatestDisplayStateStore, EventBus) -> PresentationSystem.PresentationFeedPort
    typealias PresentationControlFactory = (EventBus) -> PresentationSystem.PresentationControlPort?

    let events = EventBus()

    let displayStore: PresentationSystem.LatestDisplayStateStore
    let inputStore: InputSystem.InputAccumulatorStore

    let presentation: PresentationSystem
    let viewports: ViewportSystem
    let input: InputSystem

    let presentationFeed: PresentationSystem.PresentationFeedPort
    private let presentationControl: PresentationSystem.PresentationControlPort?

    let inputIngress: InputIngress

    let renderSurface: RenderSurface
    let renderer: Renderer
    private let mainWorldScene = Nier2BScene()
    private let menuScene = MenuScene()
    private lazy var sceneStack: SceneStack = SceneStack(root: mainWorldScene)
    private lazy var menuSceneEntries: [SceneSwitchEntry] = [
        SceneSwitchEntry(
            sceneId: "scene.nier2b.threeView",
            title: "三视图 / 3-View",
            makeScene: { [mainWorldScene] in
                Nier2BThreeViewScene(mainWorld: mainWorldScene)
            }
        ),
        SceneSwitchEntry(
            sceneId: "scene.viewer.nier2b.skeleton",
            title: "角色骨架 / Character Skeleton",
            makeScene: {
                Nier2BSkeletonViewerScene()
            }
        ),
        SceneSwitchEntry(
            sceneId: "scene.viewer.weapon",
            title: "武器展示 / Weapon Viewer (占位)",
            makeScene: {
                PlaceholderViewerScene(id: "scene.viewer.weapon", title: "武器展示 / Weapon Viewer")
            }
        ),
        SceneSwitchEntry(
            sceneId: "scene.viewer.map",
            title: "地图展示 / Map Viewer (占位)",
            makeScene: {
                PlaceholderViewerScene(id: "scene.viewer.map", title: "地图展示 / Map Viewer")
            }
        ),
    ]

    // Immediate-mode UI (menu overlay).
    private var ui = ImmediateUI()
    private let uiFontAtlas: CoreTextFontAtlas
#if os(iOS)
    private var virtualControls = VirtualControlsSystem()
#endif
#if os(macOS)
    private var prevPressedKeys: Set<InputSystem.KeyCode> = []
#endif

    init(
        mtkView: MTKView,
        viewportPolicy: ViewportSystem.ViewportPolicy,
        inputSamplingMode: InputSystem.InputSamplingMode = .frameSampled,
        makePresentationFeed: PresentationFeedFactory,
        makePresentationControl: PresentationControlFactory
    ) {
        // Configure MTKView features needed for 3D rendering.
        mtkView.depthStencilPixelFormat = .depth32Float
        mtkView.clearDepth = 1.0

        // MSAA (anti-aliasing): reduces jagged edges on model silhouettes.
        //
        // Note:
        // - Must be set BEFORE creating pipeline states in Renderer.
        // - Also must be supported by the underlying MTLDevice.
        let desiredSampleCount: Int = {
#if os(iOS) || os(tvOS) || os(visionOS)
            return 2
#else
            return 4
#endif
        }()
        if let dev = mtkView.device, dev.supportsTextureSampleCount(desiredSampleCount) {
            mtkView.sampleCount = desiredSampleCount
        } else if let dev = mtkView.device, dev.supportsTextureSampleCount(2) {
            mtkView.sampleCount = 2
        } else {
            mtkView.sampleCount = 1
        }

        let initial = PresentationSystem.DisplayState(
            windowLogicalSize: .zero,
            scale: 1,
            safeAreaInsets: .init(),
            orientation: .unknown
        )

        self.displayStore = PresentationSystem.LatestDisplayStateStore(initial: initial)
        self.inputStore = InputSystem.InputAccumulatorStore()

        self.presentation = PresentationSystem(initial: initial, store: displayStore, events: events)
        self.viewports = ViewportSystem(initialDisplay: initial, policy: viewportPolicy, events: events)
        self.input = InputSystem(store: inputStore, events: events, samplingMode: inputSamplingMode)

        self.inputIngress = InputIngress(store: inputStore, events: events, scaleProvider: { [weak presentation] in
            presentation?.state.scale ?? 1
        })

        self.presentationFeed = makePresentationFeed(displayStore, events)
        self.presentationControl = makePresentationControl(events)
        self.presentation.bindControlPort(presentationControl)

        self.renderSurface = RenderSurface(mtkView: mtkView, events: events)
        self.renderer = Renderer(
            mtkView: mtkView,
            viewports: viewports
        )

        guard let dev = mtkView.device else {
            fatalError("MTKView.device must be set before creating UI font atlas")
        }
        self.uiFontAtlas = CoreTextFontAtlas(device: dev)
    }

    func refreshPresentationSample() {
        presentationFeed.refreshSample()
    }

    func tickRenderFrame() {
        events.drain()
        presentation.flushControlCommands()
        input.commitFrame()
        let rawInput = input.current
        let mainViewportRectPx: CGRect = viewports.layout.viewports.first?.rectPxTopLeft ?? .zero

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

        // UI (menu overlay)
        let display = presentation.state
        let windowSizePx = viewports.layout.windowPixelSize
        let s = max(1.0, display.scale)
        ui.style.padding = 14 * s
        ui.style.itemSpacing = 10 * s
        ui.style.panelTitleHeight = 28 * s
        ui.style.widgetHeight = 30 * s
        ui.style.checkboxSize = 18 * s
        ui.style.scrollbarWidth = 12 * s
        ui.style.scrollbarPadding = 2 * s
        ui.style.scrollbarMinThumbHeight = 24 * s
        uiFontAtlas.setFontSizePxIfNeeded(16.0 * s)
        ui.beginFrame(windowSizePx: windowSizePx, input: rawInput, fontAtlas: uiFontAtlas)

        var uiFrame: RenderUIFrame? = nil
        let makeOverlayCtx: () -> SceneOverlayUIContext = { [unowned self] in
            SceneOverlayUIContext(
                ui: ui,
                fontAtlas: uiFontAtlas,
                display: display,
                windowSizePx: windowSizePx,
                rawInput: rawInput,
                currentScene: sceneStack.topNonMenu,
                sceneStackDepth: sceneStack.scenes.count,
                sceneEntries: menuSceneEntries,
                enqueue: { [weak self] action in
                    self?.sceneStack.enqueue(action)
                },
                requestOrientationLock: { [weak self] (lock: PresentationSystem.OrientationLock) in
                    guard let self else { return }
                    self.presentation.enqueueOrientationLock(lock)
                    self.presentation.flushControlCommands()
                }
            )
        }

        var isMenuOnTopNow = (sceneStack.top.sceneId == MenuScene.sceneIdStatic)
        var sceneOverlayDrawList = sceneStack.top.buildOverlayUI(ctx: makeOverlayCtx()) ?? RenderUIDrawList()

        // Top-left menu button (HUD). Only shown when the menu is NOT visible.
        if !isMenuOnTopNow, sceneStack.top.wantsHudOpenMenuButton {
            let safeLeftPx = display.safeAreaInsets.left * s
            let safeTopPx = display.safeAreaInsets.top * s
            let marginPx = 12 * s
            let w = 96 * s
            let h = ui.style.widgetHeight
            let r = CGRect(x: safeLeftPx + marginPx, y: safeTopPx + marginPx, width: w, height: h)
            if ui.buttonAt("菜单##hud.openMenu", rectPx: r) {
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

        var virtualControlsOut: VirtualControlsSystem.FrameOutput? = nil
#if os(iOS)
        let wantsVirtualControls = (!isMenuOnTopNow && sceneStack.top.wantsVirtualController)
        if wantsVirtualControls {
            virtualControlsOut = virtualControls.step(
                input: rawInput,
                display: display,
                windowSizePx: windowSizePx,
                fontAtlas: uiFontAtlas
            )
        } else {
            virtualControls.resetAll()
        }
#endif

        let immediateDrawList = ui.endFrame()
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
        if !mergedDrawList.isEmpty {
            uiFrame = RenderUIFrame(drawList: mergedDrawList, atlasTexture: uiFontAtlas.texture)
        }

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
        presentation.enqueuePointerCapture(captureMode)
        presentation.flushControlCommands() // apply immediately in the same frame

        let layout = viewports.layout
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
        renderer.drawFrame(frame: frame)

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
    }

    func onFocusLost() {
        input.resetAll()
#if os(iOS)
        virtualControls.resetAll()
#endif
        // Always release pointer capture when losing focus.
        presentation.enqueuePointerCapture(.free)
        presentation.flushControlCommands()
    }
}
