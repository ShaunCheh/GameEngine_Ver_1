import Foundation
import MetalKit
import simd

final class GameEngine {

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
    let assets: AssetManager
    let renderer: Renderer
    private let runtime: GameRuntime

    // Immediate-mode UI (menu overlay).
    private var ui = ImmediateUI()
    private let uiFontAtlas: CoreTextFontAtlas

    init(
        mtkView: MTKView,
        viewportPolicy: ViewportSystem.ViewportPolicy,
        inputSamplingMode: InputSystem.InputSamplingMode = .frameSampled,
        runtime: GameRuntime,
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
        guard let dev = mtkView.device else {
            fatalError("MTKView.device must be set before creating AssetManager / Renderer / UI font atlas")
        }
        self.assets = AssetManager(device: dev)
        self.renderer = Renderer(mtkView: mtkView, viewports: viewports, assets: self.assets)
        self.uiFontAtlas = CoreTextFontAtlas(device: dev)
        self.runtime = runtime
    }

    func refreshPresentationSample() {
        presentationFeed.refreshSample()
    }

    func tickRenderFrame() {
        events.drain()
        presentation.flushControlCommands()
        input.commitFrame()
        let rawInput = input.current

        let display = presentation.state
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
        let hostCtx = GameHostFrameContext(
            display: display,
            viewportLayout: viewports.layout,
            rawInput: rawInput,
            assets: assets,
            ui: ui,
            fontAtlas: uiFontAtlas,
            requestOrientationLock: { [weak self] lock in
                guard let self else { return }
                self.presentation.enqueueOrientationLock(lock)
                self.presentation.flushControlCommands()
            },
            requestPointerCapture: { [weak self] mode in
                guard let self else { return }
                self.presentation.enqueuePointerCapture(mode)
                self.presentation.flushControlCommands()
            },
            requestPick: { [weak self] req in
                guard let self else { return }
                self.renderer.requestPick(req)
            },
            takeLatestPickResults: { [weak self] in
                guard let self else { return [] }
                return self.renderer.takeLatestPickResults()
            }
        )

        let frame = runtime.tickFrame(ctx: hostCtx)
        renderer.drawFrame(frame: frame)
    }

    func onFocusLost() {
        input.resetAll()
        runtime.onFocusLost()
        // Always release pointer capture when losing focus.
        presentation.enqueuePointerCapture(.free)
        presentation.flushControlCommands()
    }
}
