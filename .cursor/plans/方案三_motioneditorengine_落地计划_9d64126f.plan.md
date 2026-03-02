---
name: 方案三_MotionEditorEngine_落地计划
overview: 实现真正的 `MotionEditor`（独立 Engine+Runtime），支持 `fbx-nier.glb` 网格+骨骼显示，并复用同一份 orbit 相机交互逻辑以保证与 `Nier2BSkeletonViewerScene` 手感一致；同时把平台 presentation backends 上移到 `SharedHost`，避免 MotionEditor 依赖 `Legacy`。
todos:
  - id: phase0-promote-presentation-backends
    content: 把 iOS/macOS Presentation backends 从 `Legacy/Platforms` 上移到 `SharedHost/Presentation/Platforms` 并修复引用。
    status: pending
  - id: phase1-orbit-to-sharedhost
    content: 把 orbit 相机 rig+controller 上移到 `SharedHost/Camera`，并让 GameApp 与 MotionEditor 共用。
    status: pending
  - id: phase2-motioneditor-runtime-phase1
    content: 实现 `MotionEditorPhase1Runtime`：orbit 相机交互 + 构造 RenderFrame（fbx-nier.glb 网格+骨骼）。
    status: pending
  - id: phase3-motioneditor-engine
    content: "实现 `MotionEditorEngine : ShellEngine`（独立 Host 子系统 + runtime tick/render + bind/unbind）。"
    status: pending
  - id: phase4-wire-mainshell-to-motioneditor
    content: MainShell editor slot 切换为 `MotionEditorEngine`（替换 EditorStub）。
    status: pending
  - id: phase5-fix-bundle-asset-locator
    content: 增强 `BundleAssetLocator` 的 subdirectory fallback，确保 `fbx-nier.glb` 能在现有目录结构下被找到。
    status: pending
  - id: phase6-acceptance-check
    content: 验证：切到 Editor 后网格+骨骼可见，且相机交互手感与现有 Viewer 一致。
    status: pending
isProject: false
---

## 决策结论（来自你的选择）

- **显示模式**：网格 + 叠加骨骼（与现有 `Nier2BSkeletonViewerScene` 观感一致）。
- **相机交互一致性**：把 orbit 相机控制代码 **上移到 `SharedHost/Camera`**，Game 与 MotionEditor 共用同一份实现。
- **平台 presentation backends 位置**：把 `IOS/Mac PresentationBackends` **上移到 `SharedHost/Presentation/Platforms`**，不让 MotionEditor 依赖 `Legacy`。

## 现有可复用基础（关键代码点）

- 当前 `EngineRuntime` 证明了 Host 子系统组合方式（Presentation/Input/Viewport/Renderer/AssetManager），其初始化与 tick 顺序可作为 MotionEditorEngine 的模板：
  - `[GameEngine_Ver_1/GameApp/Runtime/EngineRuntime.swift](GameEngine_Ver_1/GameApp/Runtime/EngineRuntime.swift)` 里 `init(...)` 与 `tickRenderFrame()`。
- `RenderItem` 已支持 `.glb(name:)` 以及 `debugDrawSkeleton` 画骨骼：
  - `[GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift](GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift)`。
- `.glb` 的 bundle 定位目前只尝试 `bundle root` 与 `subdirectory: "GameEngine_Ver_1"`：
  - `[GameEngine_Ver_1/SharedHost/Assets/AssetIO.swift](GameEngine_Ver_1/SharedHost/Assets/AssetIO.swift)`。
- `Nier2BSkeletonViewerScene` 的相机交互链路：它把输入喂给相机控制系统并最终输出 `RenderCamera(viewMatrix: orbitRig.viewMatrix, lens: lens)`：
  - `[GameEngine_Ver_1/GameApp/Runtime/Scenes/Nier2BSkeletonViewerScene.swift](GameEngine_Ver_1/GameApp/Runtime/Scenes/Nier2BSkeletonViewerScene.swift)`。

## 目标架构（MotionEditor 独立 Engine+Runtime）

```mermaid
sequenceDiagram
    participant MTKView as MTKView(ContentView)
    participant MotionEditorEngine as MotionEditorEngine
    participant MotionEditorRuntime as MotionEditorRuntime
    participant Renderer as Renderer

    MTKView->>MotionEditorEngine: inputIngress (touch/mouse/keys)
    MotionEditorEngine->>MotionEditorEngine: events.drain + presentation.flush + input.commitFrame
    MotionEditorEngine->>MotionEditorRuntime: tick(ctx: MotionEditorHostFrameContext)
    MotionEditorRuntime-->>MotionEditorEngine: RenderFrame
    MotionEditorEngine->>Renderer: drawFrame(frame)
```



## 分阶段实施（详细）

### Phase 0 — 抽离平台 presentation backends 到 SharedHost（清理依赖）

**目标**：MotionEditorEngine 的 bind/unbind 不引用 `Legacy/Platforms/`*。

- **移动文件**：
  - `GameEngine_Ver_1/Legacy/Platforms/iOS/IOSPresentationBackends.swift` -> `GameEngine_Ver_1/SharedHost/Presentation/Platforms/iOS/IOSPresentationBackends.swift`
  - `GameEngine_Ver_1/Legacy/Platforms/macOS/MacPresentationBackends.swift` -> `GameEngine_Ver_1/SharedHost/Presentation/Platforms/macOS/MacPresentationBackends.swift`
- **更新引用点**：
  - `[GameEngine_Ver_1/MainShell/EngineRuntimeShellEngine.swift](GameEngine_Ver_1/MainShell/EngineRuntimeShellEngine.swift)`（iOS/macOS 分支里使用的 backend 类型路径）
  - 任何 legacy view controller（若仍引用这些 backends）保持可编译即可（后续可完全弃用 legacy 入口）。

### Phase 1 — 把 orbit 相机模块上移到 SharedHost（保证交互一致）

**目标**：MotionEditorRuntime 不依赖 `GameApp/World/Systems` 也能获得与 `Nier2BSkeletonViewerScene` **同一套算法**的相机体验。

- **新增/迁移到 SharedHost 的文件（建议路径）**：
  - `GameEngine_Ver_1/SharedHost/Camera/OrbitCameraRig.swift`：包含 `OrbitCameraRig`、`OrbitCameraInputState`、`OrbitCameraControllerConfig`
  - `GameEngine_Ver_1/SharedHost/Camera/OrbitCameraController.swift`：包含 `OrbitCameraControllerSystem.step(...)`（保留现有 math/符号与默认参数，确保手感一致）
- **调整 GameApp 依赖**：
  - `GameEngine_Ver_1/GameApp/Simulation/World/CameraStore.swift`：移除/替换本地 `OrbitCameraRig/OrbitCameraInputState` 定义，改为引用 `SharedHost/Camera` 的类型。
  - `GameEngine_Ver_1/GameApp/Simulation/Systems/OrbitCameraControllerSystem.swift`：改为调用 SharedHost 的实现（或直接迁移该文件并在原路径保留 thin wrapper/重命名）。

> 验证标准：`Nier2BSkeletonViewerScene` 不改行为（drag/zoom/pan/roll 手感一致）。

### Phase 2 — 定义 MotionEditorRuntime 的最小接口与状态（Phase 1 功能）

**目标**：实现“加载 `fbx-nier.glb` + 网格+骨骼显示 + orbit 相机交互”。不引入 World/Systems/SceneStack。

- **新增文件**（在 `MotionEditorApp/Runtime`）：
  - `MotionEditorRuntime.swift`：
    - `protocol MotionEditorRuntime`（例如 `tick(ctx:) -> RenderFrame`、`onFocusLost()`）
  - `MotionEditorHostFrameContext.swift`：
    - `display`（`PresentationSystem.DisplayState`）
    - `viewportLayout`（`ViewportSystem.ViewportLayout`）
    - `rawInput`（`InputSystem.InputSnapshot`）
    - `assets`（`AssetManager`）
    - 可选：`requestPick`/`takeLatestPickResults`（先占位，后续骨骼选中/工具会用）
  - `MotionEditorPhase1Runtime.swift`：
    - 内部状态：
      - `orbitRig: OrbitCameraRig`
      - `orbitInputState: OrbitCameraInputState`
      - `lens: PerspectiveLens`
      - `orbitConfig: OrbitCameraControllerConfig`（使用与现有默认一致）
    - `tick(ctx:)`：
      - 调用 `OrbitCameraControllerSystem.step(...)`（SharedHost 版）
      - 构造 `RenderFrame`：
        - `RenderCamera(viewMatrix: orbitRig.viewMatrix, lens: lens)`
        - `RenderItem(mesh: .glb(name: "fbx-nier"), shading: .litLambert, skinningMode: .restPose, debugDrawSkeleton: true, debugSkeletonStyle: .rods3D(...))`
      - 先不做骨骼选中/拾取（后续 Phase 2/3 扩展）。

### Phase 3 — 实现真正的 MotionEditorEngine : ShellEngine

**目标**：MotionEditor 拥有独立的 Engine（Presentation/Input/Viewport/Renderer/Assets），不复用 `EngineRuntime` / `GameInstance`。

- **新增文件**（在 `MotionEditorApp/Engine`）：
  - `MotionEditorEngine.swift`：实现 `ShellEngine`
    - 成员：`events/displayStore/inputStore/presentation/viewports/input/inputIngress/renderSurface/assets/renderer`
    - platform backend：`IOSPresentationFeedBackend/IOSPresentationControlBackend` 或 macOS 对应（来自 SharedHost/Presentation/Platforms）
    - `runtime: MotionEditorRuntime`（Phase 1 用 `MotionEditorPhase1Runtime`）
    - `tickRenderFrame()` 的步骤对齐 `EngineRuntime.tickRenderFrame()`（参考 `[GameEngine_Ver_1/GameApp/Runtime/EngineRuntime.swift](GameEngine_Ver_1/GameApp/Runtime/EngineRuntime.swift)`）：
      - `events.drain()` -> `presentation.flushControlCommands()` -> `input.commitFrame()`
      - 组装 `MotionEditorHostFrameContext`
      - `let frame = runtime.tick(ctx: hostCtx)`
      - `renderer.drawFrame(frame: frame)`
    - `onFocusLost()`：`input.resetAll()` + `runtime.onFocusLost()` + `presentation.enqueuePointerCapture(.free)`
    - `bind/unbind`：连接/断开 platform feed/control backend

### Phase 4 — 接入 MainShell：Editor slot 切换为 MotionEditorEngine

**目标**：右上角按钮切换到 Editor 时，启动真正的 MotionEditor。

- **修改**：
  - `[GameEngine_Ver_1/MainShell/Platforms/iOS/MainShellViewController_iOS.swift](GameEngine_Ver_1/MainShell/Platforms/iOS/MainShellViewController_iOS.swift)`
  - `[GameEngine_Ver_1/MainShell/Platforms/macOS/MainShellViewController_macOS.swift](GameEngine_Ver_1/MainShell/Platforms/macOS/MainShellViewController_macOS.swift)`
- **要点**：
  - `ensureEditorEngine()` 不再创建 `EngineRuntimeShellEngine(game: EditorStubGameInstance())`，改为创建 `MotionEditorEngine(mtkView:..., viewportPolicy:..., runtime: MotionEditorPhase1Runtime(...))`。
  - `mtkView.ingress = editorEngine.inputIngress` 保持不变。
  - `EditorStubGameInstance.swift` 可保留在 MainShell 作为 Legacy stub（或后续迁到 `Legacy/`）。

### Phase 5 — 资源定位与 Bundle 查找策略（保证 fbx-nier.glb 能被找到）

**目标**：确保 `AssetManager` / glTF loaders 能在 bundle 内找到 `fbx-nier.glb`。

- **更新 `BundleAssetLocator` 搜索路径**（推荐做成列表式 fallback）：
  - 现状只尝试 `bundle root` 与 `subdirectory: "GameEngine_Ver_1"`（见 `[GameEngine_Ver_1/SharedHost/Assets/AssetIO.swift](GameEngine_Ver_1/SharedHost/Assets/AssetIO.swift)`）。
  - 由于模型现在位于 `GameEngine_Ver_1/SharedHost/Assets/Models/Raw/`，建议新增尝试：
    - `subdirectory: "GameEngine_Ver_1/SharedHost/Assets/Models/Raw"`
    - 以及必要时的其它保守路径（取决于 Xcode 是否保留 folder structure）。
- **验证项**：
  - MotionEditor 切换后，`Renderer` 能加载 `.glb(name:"fbx-nier")` 并显示网格+骨骼。

## 风险点与对策

- **Bundle 资源路径不匹配**：优先通过 `BundleAssetLocator` 增强 fallback，而不是把资源重新挪回根目录。
- **相机手感偏差**：强制复用同一份 orbit 实现（SharedHost），并保持默认 `OrbitCameraControllerConfig` 参数一致。
- **MotionEditor 误依赖 GameApp**：在实现 MotionEditorRuntime 时避免 `World/Systems/SceneStack/GameInstance`，只使用 `SharedHost` 的类型（Input/Presentation/Viewport/Rendering/Assets/Camera）。

## 交付标准（Phase 1 完成定义）

- 点击切换到 Editor，进入 MotionEditor：
  - 显示 `fbx-nier.glb` 网格 + 骨骼（骨骼样式与现有 Viewer 接近）
  - 拖拽旋转、pinch/scroll 缩放、两指/滚轮平移、旋转手势 roll 的体验与 `Nier2BSkeletonViewerScene` 一致
  - 不依赖 `GameInstance/SceneStack/World/Systems` 作为 MotionEditorRuntime 的基础架构

