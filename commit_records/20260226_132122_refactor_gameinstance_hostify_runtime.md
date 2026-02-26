20260226_132122_refactor_gameinstance_hostify_runtime

## 时间戳（来自系统 `date` 命令）

```bash
# File: commit_records/20260226_132122_refactor_gameinstance_hostify_runtime.md
# Command: date +%Y%m%d_%H%M%S
20260226_132122
```

## 背景 / 目标

在这次重构前，`EngineRuntime` 同时承担了两类职责：

1. **宿主（Host）职责**：Presentation / Viewport / Input 的采样与刷新、RenderSurface/Renderer 绑定、平台控制 port（例如方向锁、指针捕获）的转发等。
2. **游戏（Game）职责**：SceneStack（Scene 组织）、菜单/路由、ImmediateUI + SceneOverlay + iOS 虚拟按键的 overlay 合并、以及“哪些 Scene 更新/渲染/输入阻断”的策略。

目标是引入一个明确的“游戏根”层 `GameInstance`：

- `EngineRuntime` **只做 Host**：采样平台状态 + 提供核心系统 + 驱动渲染。
- `GameInstance` **做 Game root**：持有 SceneStack/菜单/路由/全局游戏状态，产出每帧 `RenderFrame`。

## 变更范围

- **新增**
  - `GameEngine_Ver_1/Runtime/GameInstance.swift`
  - `GameEngine_Ver_1/Runtime/SceneStackGameInstance.swift`
  - `GameEngine_Ver_1/Runtime/Nier2BGameInstance.swift`
- **修改**
  - `GameEngine_Ver_1/Runtime/EngineRuntime.swift`
  - `GameEngine_Ver_1/Platforms/iOS/iOSViewController.swift`
  - `GameEngine_Ver_1/Platforms/macOS/macOSViewController.swift`

## 核心改动：修改前 / 修改后（代码对比）

### 1) `EngineRuntime`：从“内置 SceneStack + 菜单/路由”到“Host 注入 GameInstance”

#### 修改前：`EngineRuntime` 直接持有 SceneStack、菜单 Scene、Scenes 列表（节选）

```swift
// File: GameEngine_Ver_1/Runtime/EngineRuntime.swift
// Symbol: EngineRuntime (properties + init) —— 修改前
// 功能注释（文档补充）：EngineRuntime 内部创建/持有 SceneStack、菜单 Scene、以及可切换的 Scenes 列表（menuSceneEntries）。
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
        // ...
    }
}
```

#### 修改后：`EngineRuntime` 只保留宿主核心系统，并通过构造参数注入 `GameInstance`（节选）

```swift
// File: GameEngine_Ver_1/Runtime/EngineRuntime.swift
// Symbol: EngineRuntime (properties + init) —— 修改后
// 功能注释（文档补充）：EngineRuntime 变为 Host；SceneStack/菜单/路由等“游戏组织”改由 GameInstance 管理。
import Foundation
import MetalKit
import simd

final class EngineRuntime {
    // ...

    let renderSurface: RenderSurface
    let renderer: Renderer
    private let game: GameInstance

    // Immediate-mode UI (menu overlay).
    private var ui = ImmediateUI()
    private let uiFontAtlas: CoreTextFontAtlas

    init(
        mtkView: MTKView,
        viewportPolicy: ViewportSystem.ViewportPolicy,
        inputSamplingMode: InputSystem.InputSamplingMode = .frameSampled,
        game: GameInstance,
        makePresentationFeed: PresentationFeedFactory,
        makePresentationControl: PresentationControlFactory
    ) {
        // ...
        self.game = game
    }
}
```

### 2) `tickRenderFrame`：大逻辑从 `EngineRuntime` 迁移到 `SceneStackGameInstance`

#### 修改前：`tickRenderFrame()` 内部负责菜单/overlay/虚拟按键/SceneStack 更新与渲染选择（节选）

```swift
// File: GameEngine_Ver_1/Runtime/EngineRuntime.swift
// Function: EngineRuntime.tickRenderFrame() —— 修改前
// 功能注释（文档补充）：tickRenderFrame 内完成“输入提交→菜单切换→UI overlay 合并→SceneStack update/render→指针捕获→Renderer.drawFrame”。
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
    uiFontAtlas.setFontSizePxIfNeeded(16.0 * s)
    ui.beginFrame(windowSizePx: windowSizePx, input: rawInput, fontAtlas: uiFontAtlas)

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
    // ...（省略：HUD 按钮、iOS 虚拟按键、SceneStack update/render、指针捕获、RenderFrame 组装等）
}
```

#### 修改后：`EngineRuntime.tickRenderFrame()` 变成纯 Host 驱动（节选）

```swift
// File: GameEngine_Ver_1/Runtime/EngineRuntime.swift
// Function: EngineRuntime.tickRenderFrame() —— 修改后
// 功能注释（文档补充）：Host 采样 + 配置 UI style → 构造 GameHostFrameContext → game.tickFrame 产出 RenderFrame → Renderer.drawFrame。
func tickRenderFrame() {
    events.drain()
    presentation.flushControlCommands()
    input.commitFrame()
    let rawInput = input.current

    let display = presentation.state
    let s = max(1.0, display.scale)
    uiFontAtlas.setFontSizePxIfNeeded(16.0 * s)

    let hostCtx = GameHostFrameContext(
        display: display,
        viewportLayout: viewports.layout,
        rawInput: rawInput,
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
        }
    )

    let frame = game.tickFrame(ctx: hostCtx)
    renderer.drawFrame(frame: frame)
}
```

#### 修改后：原先的 SceneStack/菜单/overlay/虚拟按键逻辑迁移到 `SceneStackGameInstance.tickFrame()`（完整实现）

```swift
// File: GameEngine_Ver_1/Runtime/SceneStackGameInstance.swift
// Function: SceneStackGameInstance.tickFrame(ctx:) —— 新增
// 功能注释（文档补充）：SceneStackGameInstance 是基于 SceneStack 的默认 GameInstance 实现；
// - 处理菜单（HUD + macOS ESC）/overlay 合并（ImmediateUI + Scene overlay + iOS virtual controls）
// - 控制 SceneStack 的 update/render/input gating，并最终产出每帧 RenderFrame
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
```

> 注：代码块首行的 `// File:` / `// Function:` / `// 功能注释` 是记录用的补充信息；其余内容来自对应源文件。

### 3) 引入 `GameInstance` 边界：`GameHostFrameContext` + `GameInstance`

```swift
// File: GameEngine_Ver_1/Runtime/GameInstance.swift
// Symbol: GameHostFrameContext / GameInstance —— 新增
// 功能注释（文档补充）：Host→Game 的每帧输入/显示事实与平台控制请求通道，Game→Host 的输出为 RenderFrame。
import CoreGraphics
import Foundation

struct GameHostFrameContext {
    let display: PresentationSystem.DisplayState
    let viewportLayout: ViewportSystem.ViewportLayout
    let rawInput: InputSystem.InputSnapshot

    let ui: ImmediateUI
    let fontAtlas: CoreTextFontAtlas

    let requestOrientationLock: (PresentationSystem.OrientationLock) -> Void
    let requestPointerCapture: (PresentationSystem.PointerCaptureMode) -> Void
}

protocol GameInstance: AnyObject {
    func tickFrame(ctx: GameHostFrameContext) -> RenderFrame
    func onFocusLost()
}
```

### 4) `Nier2BGameInstance`：把“主场景 + Scenes 列表”从 Host 迁回到 Game 层

```swift
// File: GameEngine_Ver_1/Runtime/Nier2BGameInstance.swift
// Symbol: Nier2BGameInstance.init() / tickFrame(ctx:) —— 新增
// 功能注释（文档补充）：定义“这个 app 的具体游戏内容”：root scene + menu 可切换 sceneEntries。
import Foundation

final class Nier2BGameInstance: GameInstance {
    private let impl: SceneStackGameInstance

    init() {
        let mainWorldScene = Nier2BScene()
        
        let entries: [SceneSwitchEntry] = [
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
        self.impl = SceneStackGameInstance(rootScene: mainWorldScene, sceneEntries: entries)
    }

    func tickFrame(ctx: GameHostFrameContext) -> RenderFrame {
        impl.tickFrame(ctx: ctx)
    }

    func onFocusLost() {
        impl.onFocusLost()
    }
}
```

### 5) 平台注入点：iOS/macOS ViewController 构造 `EngineRuntime` 时注入 `game`

#### iOS 修改前 / 修改后

```swift
// File: GameEngine_Ver_1/Platforms/iOS/iOSViewController.swift
// Function: iOSViewController.viewDidLoad() —— 修改前
// 功能注释（文档补充）：原先 EngineRuntime 自带 SceneStack/菜单/路由；平台层无需提供 game。
runtime = EngineRuntime(
    mtkView: mtkView,
    viewportPolicy: .singleFullScreen(.fitNoCrop),
    makePresentationFeed: { [weak self] store, events in
        let feed = IOSPresentationFeedBackend(store: store, events: events)
        self?.feedBackend = feed
        return feed
    },
    makePresentationControl: { [weak self] _events in
        let ctrl = IOSPresentationControlBackend()
        self?.controlBackend = ctrl
        return ctrl
    }
)
```

```swift
// File: GameEngine_Ver_1/Platforms/iOS/iOSViewController.swift
// Function: iOSViewController.viewDidLoad() —— 修改后
// 功能注释（文档补充）：平台层显式创建并注入具体游戏实例（Nier2BGameInstance）。
runtime = EngineRuntime(
    mtkView: mtkView,
    viewportPolicy: .singleFullScreen(.fitNoCrop),
    game: Nier2BGameInstance(),
    makePresentationFeed: { [weak self] store, events in
        let feed = IOSPresentationFeedBackend(store: store, events: events)
        self?.feedBackend = feed
        return feed
    },
    makePresentationControl: { [weak self] _events in
        let ctrl = IOSPresentationControlBackend()
        self?.controlBackend = ctrl
        return ctrl
    }
)
```

#### macOS 修改前 / 修改后

```swift
// File: GameEngine_Ver_1/Platforms/macOS/macOSViewController.swift
// Function: MainViewController.viewDidLoad() —— 修改前
// 功能注释（文档补充）：原先 EngineRuntime 自带 SceneStack/菜单/路由；平台层无需提供 game。
runtime = EngineRuntime(
    mtkView: mtkView,
    viewportPolicy: .singleFullScreen(.fitNoCrop),
    makePresentationFeed: { [weak self] store, events in
        let feed = MacPresentationFeedBackend(store: store, events: events)
        self?.feedBackend = feed
        return feed
    },
    makePresentationControl: { [weak self] _events in
        let ctrl = MacPresentationControlBackend()
        self?.controlBackend = ctrl
        return ctrl
    }
)
```

```swift
// File: GameEngine_Ver_1/Platforms/macOS/macOSViewController.swift
// Function: MainViewController.viewDidLoad() —— 修改后
// 功能注释（文档补充）：平台层显式创建并注入具体游戏实例（Nier2BGameInstance）。
runtime = EngineRuntime(
    mtkView: mtkView,
    viewportPolicy: .singleFullScreen(.fitNoCrop),
    game: Nier2BGameInstance(),
    makePresentationFeed: { [weak self] store, events in
        let feed = MacPresentationFeedBackend(store: store, events: events)
        self?.feedBackend = feed
        return feed
    },
    makePresentationControl: { [weak self] _events in
        let ctrl = MacPresentationControlBackend()
        self?.controlBackend = ctrl
        return ctrl
    }
)
```

## 验证

- `swiftc -typecheck`（macOS target）通过
- `swiftc -typecheck`（iOS Simulator target，使用 Xcode iPhoneSimulator SDK）通过

## 备注

- 本记录文件仅用于“改动说明与代码对照”，**未做任何提交（commit/push）**。

