20260302_161353_phase3_add_motioneditor_engine_shellengine_host

## 目的

落实方案三的核心：实现真正的 **MotionEditorEngine（Host）**，使 MotionEditor 不再复用 Game 的 `GameInstance/SceneStack/World/Systems`，而是：

- Engine（Host）拥有平台集成与核心服务：Presentation/Input/Viewport/Renderer/AssetManager/Eventing
- Runtime 只负责编辑器状态与每帧输出 `RenderFrame`（Phase2 已完成 `MotionEditorRuntime`）

本阶段完成后，MotionEditor 的 Engine/Runtime 结构已经独立成型，下一阶段（Phase4）只需把 MainShell 的 editor slot 切换到该 engine。

## 修改前

MotionEditorApp 下没有真正的 Engine（只有目录骨架/占位文件）。

## 修改后

新增 `MotionEditorEngine : ShellEngine`：

```text
# File: GameEngine_Ver_1/MotionEditorApp/Engine/MotionEditorEngine.swift
# Purpose: MotionEditor 的独立 Engine（Host），实现 ShellEngine，驱动 MotionEditorRuntime 输出 RenderFrame 并交给 Renderer 绘制
```

## 核心实现（after）

```swift
// File: GameEngine_Ver_1/MotionEditorApp/Engine/MotionEditorEngine.swift
// Class: MotionEditorEngine
// Purpose:
// - Own platform integration (Presentation feed/control backends, MTKView config)
// - Own core host services (EventBus, PresentationSystem, ViewportSystem, InputSystem, AssetManager, Renderer)
// - Call MotionEditorRuntime.tick(ctx:) to produce a RenderFrame, then renderer.drawFrame(frame:)
final class MotionEditorEngine: ShellEngine {
    // Func: init(mtkView:viewportPolicy:inputSamplingMode:runtime:)
    // Purpose: 组装 Host 服务（对齐现有 EngineRuntime 的初始化顺序与约束）
    init(mtkView: MTKView,
         viewportPolicy: ViewportSystem.ViewportPolicy,
         inputSamplingMode: InputSystem.InputSamplingMode = .frameSampled,
         runtime: MotionEditorRuntime)

    // Func: tickRenderFrame()
    // Purpose: 典型 tick 顺序：
    // - events.drain()
    // - presentation.flushControlCommands()
    // - input.commitFrame()
    // - runtime.tick(ctx) -> RenderFrame
    // - renderer.drawFrame(frame)
    func tickRenderFrame()

    // Func: bind/unbind()
    // Purpose: 通过平台 backends 将 view/window/scene 接入 Presentation feed/control
    // - iOS: IOSPresentationFeedBackend / IOSPresentationControlBackend
    // - macOS: MacPresentationFeedBackend / MacPresentationControlBackend
    func unbind()
}
```

### Host->Runtime 的上下文（承接 Phase2）

`MotionEditorEngine.tickRenderFrame()` 内部组装 `MotionEditorHostFrameContext`，把 display/input/assets 以及 pick/pointerCapture 回调传给 runtime：

```swift
// File: GameEngine_Ver_1/MotionEditorApp/Engine/MotionEditorEngine.swift
// Function: tickRenderFrame()
let hostCtx = MotionEditorHostFrameContext(
    display: display,
    viewportLayout: viewports.layout,
    rawInput: rawInput,
    assets: assets,
    requestPointerCapture: { mode in /* enqueuePointerCapture + flush */ },
    requestPick: { req in renderer.requestPick(req) },
    takeLatestPickResults: { renderer.takeLatestPickResults() }
)
let frame = runtime.tick(ctx: hostCtx)
renderer.drawFrame(frame: frame)
```

## 与现有架构的关系

- 该 Engine 的组合方式参考了现有 `EngineRuntime`（GameHost）里的初始化与 tick 顺序：\n
  `GameEngine_Ver_1/GameApp/Runtime/EngineRuntime.swift`。\n
  区别在于：MotionEditorEngine 不持有 `GameInstance`，而持有 `MotionEditorRuntime`。\n
- Presentation backends 已在 Phase0 上移至 SharedHost，因此 MotionEditorEngine 不依赖 Legacy。\n
\n## 下一步（Phase4）\n\n- 在 `MainShellViewController_*` 的 `ensureEditorEngine()` 中，把 editor slot 从 `EngineRuntimeShellEngine(game: EditorStubGameInstance())` 替换为 `MotionEditorEngine(runtime: MotionEditorPhase1Runtime())`。\n
- 确认 `fbx-nier.glb` 能通过 `BundleAssetLocator` 定位并加载（如有路径问题再增强 locator fallback）。\n

