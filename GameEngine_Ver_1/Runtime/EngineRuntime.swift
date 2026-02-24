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
    private let demoScene = Nier2BScene()

    // Immediate-mode UI (menu overlay).
    private var ui = ImmediateUI()
    private let uiFontAtlas: CoreTextFontAtlas
    private let debugMenuRegistry = DebugMenuRegistry()
    private var debugMenuState = DebugMenuState()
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

        debugMenuRegistry.register(provider: demoScene)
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
            toggleMenuVisible(rawPressedKeys: rawInput.pressedKeys)
        }
        prevPressedKeys = rawInput.pressedKeys
#endif
        let menuVisibleBeforeUI = debugMenuState.isVisible

        // UI (menu overlay)
        let display = presentation.state
        let windowSizePx = viewports.layout.windowPixelSize
        let s = max(1.0, display.scale)
        ui.style.padding = 14 * s
        ui.style.itemSpacing = 10 * s
        ui.style.panelTitleHeight = 28 * s
        ui.style.widgetHeight = 30 * s
        ui.style.checkboxSize = 18 * s
        uiFontAtlas.setFontSizePxIfNeeded(16.0 * s)
        ui.beginFrame(windowSizePx: windowSizePx, input: rawInput, fontAtlas: uiFontAtlas)

        var uiFrame: RenderUIFrame? = nil
        if debugMenuState.isVisible {
            ui.dimBackground()

            let s = max(1.0, display.scale)
            let panelW = min(windowSizePx.width - (40 * s), 520 * s)
            let panelH = min(windowSizePx.height - (40 * s), 340 * s)
            let panelX = max(20 * s, (windowSizePx.width - panelW) * 0.5)
            let panelY = max(20 * s, (windowSizePx.height - panelH) * 0.5)
            let panel = CGRect(x: panelX, y: panelY, width: panelW, height: panelH)

            let sections = debugMenuRegistry.sections()
            let title = DebugMenuRenderer.currentTitle(sections: sections, state: &debugMenuState)
            ui.beginMenuPanel(title: "\(title)##debugMenu.panel", rectPx: panel)

            // Close is now inside the menu (top-left HUD button is hidden while menu is open).
            if ui.button("关闭 / Close##debugMenu.action.close") {
                setMenuVisible(false, rawPressedKeys: rawInput.pressedKeys)
            }

            DebugMenuRenderer.renderContents(ui: ui, sections: sections, state: &debugMenuState)
            ui.endPanel()
        }

        // Top-left menu button (HUD). Only shown when the menu is NOT visible.
        if !debugMenuState.isVisible {
            let safeLeftPx = display.safeAreaInsets.left * s
            let safeTopPx = display.safeAreaInsets.top * s
            let marginPx = 12 * s
            let w = 96 * s
            let h = ui.style.widgetHeight
            let r = CGRect(x: safeLeftPx + marginPx, y: safeTopPx + marginPx, width: w, height: h)
            if ui.buttonAt("菜单##debugMenu.hud.open", rectPx: r) {
                setMenuVisible(true, rawPressedKeys: rawInput.pressedKeys)
            }
        }

        let drawList = ui.endFrame()
        if !drawList.isEmpty {
            uiFrame = RenderUIFrame(drawList: drawList, atlasTexture: uiFontAtlas.texture)
        }

        // If menu is visible, UI captures input (simulation still runs, controls are disabled).
        var sceneInput = rawInput
        if menuVisibleBeforeUI || debugMenuState.isVisible {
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
        demoScene.update(input: sceneInput, viewportRectPxTopLeft: mainViewportRectPx)

        // Pointer capture (FPS-style): lock cursor to window center in Fly mode (macOS).
        let captureMode: PresentationSystem.PointerCaptureMode =
            (debugMenuState.isVisible || optionDown || !demoScene.wantsPointerLockedToCenter) ? .free : .lockedCenter
        presentation.enqueuePointerCapture(captureMode)
        presentation.flushControlCommands() // apply immediately in the same frame

        let frame = RenderFrame(camera: demoScene.renderCamera,
                                lighting: demoScene.renderLighting,
                                items: demoScene.renderItems,
                                debugLineBatches: demoScene.renderDebugLineBatches,
                                ui: uiFrame)
        renderer.drawFrame(frame: frame)
    }

    // MARK: - Debug menu visibility

    private func setMenuVisible(_ visible: Bool, rawPressedKeys: Set<InputSystem.KeyCode>) {
        guard debugMenuState.isVisible != visible else { return }
        debugMenuState.isVisible = visible
        if !visible {
            debugMenuState.resetNavigation()
        }
        demoScene.onMenuVisibilityChanged(isVisible: visible, rawPressedKeys: rawPressedKeys)
    }

    private func toggleMenuVisible(rawPressedKeys: Set<InputSystem.KeyCode>) {
        setMenuVisible(!debugMenuState.isVisible, rawPressedKeys: rawPressedKeys)
    }

    func onFocusLost() {
        input.resetAll()
        // Always release pointer capture when losing focus.
        presentation.enqueuePointerCapture(.free)
        presentation.flushControlCommands()
    }
}
