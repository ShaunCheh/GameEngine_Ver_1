---
name: 方案A_文件树重整_Game_vs_MotionEditor
overview: 采用方案 A（单 target、目录强隔离）重整 `GameEngine_Ver_1/` 文件树：把 Host(MainShell)、GameApp、MotionEditorApp、SharedHost 明确分层，确保 MotionEditor 不依赖 Game 的 `GameInstance/SceneStack/World/Systems` 等运行时基础设施。
todos:
  - id: draft-final-tree
    content: 确定最终目录命名（SharedHost/GameApp/MotionEditorApp/Legacy）并冻结一版目标文件树。
    status: pending
  - id: map-existing-to-new
    content: 按映射表列出需要搬迁的现有目录/文件清单（含 Physics、World/Systems、Runtime、Input/Presentation/Rendering 等）。
    status: pending
  - id: xcodeproj-rewire
    content: 更新 Xcode 工程文件引用与 target membership，确保单 target 仍能完整编译。
    status: pending
  - id: fix-path-sensitive-assets
    content: 核对 `Shaders.metal`、模型/贴图等资源路径与构建设置，必要时调整到 SharedHost 或各自 App 资源目录。
    status: pending
  - id: add-motioneditor-skeleton
    content: 新增 `MotionEditorApp/{Engine,Runtime,Document,Tools,Evaluation,UI}` 空骨架与最小协议（为 Phase1 骨骼显示准备）。
    status: pending
isProject: false
---

## 目标

- **明确区分**：Host(MainShell) vs GameApp(Game Engine+Runtime) vs MotionEditorApp(MotionEditor Engine+Runtime) vs SharedHost(可共享的最小宿主服务)。
- **为 MotionEditor Phase 1/2 铺路**：MotionEditor 走自己的 `Engine/Runtime/Document/Tools/Evaluation`，不复用 Game 的 `GameInstance/SceneStack/World/Systems`。
- **保持单 target**（方案A）：不拆 framework/SPM，只通过目录/命名约束边界。

## 当前现状（基于 repo 扫描）

- `GameEngine_Ver_1/` 根下目前混合放置了：
  - 宿主服务：`Input/Presentation/Rendering/Viewport/Eventing/Assets/Engine` 等
  - Game 侧模拟：`World/Systems/PhysicsWorld.swift/PhysicsTypes.swift` 等
  - Game 侧 runtime：`Runtime/`（含 `GameInstance.swift`、Scene、demo/控制器等）
  - HostShell：`MainShell/`（含 `ShellEngine.swift`、`EngineRuntimeShellEngine.swift`、`AppCoordinator.swift`、`MainShellViewController_`*）
  - 旧平台入口：`Platforms/`（包含 `iOSViewController.swift` / `macOSViewController.swift` 等 legacy 路径）

## 目标文件树（方案A）

> 下面是“最终希望长成”的树；执行时可分 2-3 次迭代搬迁，避免一次性大挪动。

```text
GameEngine_Ver_1/
  MainShell/                          # HostApp / ModeHost / 平台入口与切换
    AppCoordinator.swift
    ShellEngine.swift
    EngineRuntimeShellEngine.swift    # 过渡期 adapter（后续可被 GameEngine/MotionEditorEngine 替代）
    Platforms/
      iOS/
        MainShellAppDelegate.swift
        MainShellViewController_iOS.swift
      macOS/
        MainShellAppDelegate_macOS.swift
        MainShellViewController_macOS.swift

  SharedHost/                         # 允许 Game 与 MotionEditor 共享的“最小宿主服务”
    Eventing/
    Assets/
      Models/
        Raw/                          # 共享源模型：.glb/.stl/.obj（Game + MotionEditor 共用）
    Input/
    Presentation/
    Viewport/
    Rendering/                         # Renderer/RenderFrame/RenderSurface/ImmediateUI 等
    EngineHost/                        # 当前的 `Engine/Engine.swift` 等更偏基础设施的内容
    Camera/                            # 如为通用相机数学/控制可放这里；若强依赖 World 则放 GameApp
    Gltf/
    SimdMath.swift

  GameApp/                            # Game 侧：Engine + Runtime + Simulation
    Engine/                            # GameEngine（未来建议直接实现 ShellEngine；当前可继续用 adapter）
    Runtime/                           # GameInstance/SceneStack/Scenes/Nier2B/CubeDemo 等
    Simulation/                        # World/Systems/Physics/Stores 等
      World/
      Systems/
      Physics/

  MotionEditorApp/                     # MotionEditor 侧：完全独立的一套 engine/runtime
    Engine/                            # MotionEditorEngine : ShellEngine（待实现）
    Runtime/                            # ViewportRuntime（编辑器运行时）
    Document/                           # MotionEditorDocument（可序列化）
    Tools/                              # FK/IK/选择/变换/时间轴工具
    Evaluation/                         # clip/pose/rig solver（纯算法）
    UI/                                 # editor UI（可选，按你后续 UI 体系决定）

  Legacy/                               # 旧入口/旧平台控制器（可选，避免混淆）
    Platforms/                          # 从根 `Platforms/` 迁来，或逐步删减
```

## “什么能共享 / 什么坚决不共享”（方案A 的硬约束）

- **允许共享（放 `SharedHost/`）**：Input、Presentation、Rendering（含 RenderFrame/Renderer）、Viewport、Eventing、Assets、纯数学/格式解析（GLTF 等）。
- **坚决不共享（只放 `GameApp/`）**：`GameInstance`、`SceneStack`、`World`、`Systems`、Game-specific store（如 `ThirdPersonControllerStore` 等）、游戏 demo/场景。
- **MotionEditor 专属（只放 `MotionEditorApp/`）**：Document/UndoRedo/Timeline/Evaluation/Tools 以及其 runtime 状态。
- **共享模型（源资产）**：确认 `.glb/.stl/.obj` 会同时用于 Game 与 MotionEditor，因此统一归到 `SharedHost/Assets/Models/Raw/`，避免散落在 `GameEngine_Ver_1/` 根目录。

## 迁移映射（从现有路径到目标路径）

> 这部分是“方案A落地”的核心：先搬目录，再做最小编译修复。

- `GameEngine_Ver_1/Input/` -> `GameEngine_Ver_1/SharedHost/Input/`
- `GameEngine_Ver_1/Presentation/` -> `GameEngine_Ver_1/SharedHost/Presentation/`
- `GameEngine_Ver_1/Rendering/` -> `GameEngine_Ver_1/SharedHost/Rendering/`
- `GameEngine_Ver_1/Viewport/` -> `GameEngine_Ver_1/SharedHost/Viewport/`
- `GameEngine_Ver_1/Eventing/` -> `GameEngine_Ver_1/SharedHost/Eventing/`
- `GameEngine_Ver_1/Assets/` -> `GameEngine_Ver_1/SharedHost/Assets/`
- `GameEngine_Ver_1/Engine/` -> `GameEngine_Ver_1/SharedHost/EngineHost/`
- `GameEngine_Ver_1/Runtime/` -> `GameEngine_Ver_1/GameApp/Runtime/`
- `GameEngine_Ver_1/World/` -> `GameEngine_Ver_1/GameApp/Simulation/World/`
- `GameEngine_Ver_1/Systems/` -> `GameEngine_Ver_1/GameApp/Simulation/Systems/`
- `GameEngine_Ver_1/PhysicsWorld.swift` + `PhysicsTypes.swift` -> `GameEngine_Ver_1/GameApp/Simulation/Physics/`
- `GameEngine_Ver_1/Platforms/` -> `GameEngine_Ver_1/Legacy/Platforms/`（或逐步删除，只保留 MainShell 入口）
- `GameEngine_Ver_1/fbx-nier.glb` + `cube.obj` + `nier_2b.stl` + `nier_2b_.stl` -> `GameEngine_Ver_1/SharedHost/Assets/Models/Raw/`

> `MainShell/` 目录保持不动；后续 MotionEditor 会新增 `MotionEditorApp/`*。

## 执行步骤（不拆 target 的最小风险做法）

1. **先新建目标目录树**（`SharedHost/`、`GameApp/`、`MotionEditorApp/`、`Legacy/`），并把现有代码“物理移动”到新路径。
2. **修复文件引用/工程引用**：在 Xcode project 中更新 file references（因为是单 target，Swift 跨文件无需 import，但工程必须包含文件）。
3. **跑一轮基础检查**：
  - 入口是否仍走 `MainShell`（iOS/macOS）
  - Game/Editor stub 切换是否仍工作（ingress、bind/unbind、focus 生命周期）
4. **新增 MotionEditorApp 骨架空目录与最小接口**（下一步迭代），确保从文件树上已经“独立成 app-like”。

## 风险点与规避

- **Xcode file reference 丢失**：物理移动后必须同步更新 `.xcodeproj` 中的引用，否则会编译漏文件。
- **资源/metal shader 位置**：`Shaders.metal` 若被移动，需确认 target membership 与编译设置仍正确。
- **Legacy 平台入口混淆**：建议把根 `Platforms/` 整体迁到 `Legacy/Platforms/`，并在后续逐步删掉不用的入口，避免误用。

