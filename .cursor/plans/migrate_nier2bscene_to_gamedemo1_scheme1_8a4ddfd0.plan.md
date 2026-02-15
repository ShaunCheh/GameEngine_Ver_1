---
name: migrate_nier2bscene_to_gamedemo1_scheme1
overview: 把 `Nier2BScene` 从引擎 target 解耦并“移植”到新 macOS SwiftUI target `GameDemo1`：通过 Scene 注入让 `EngineRuntime` 不再硬编码依赖场景，并复用现有 MTKView/输入/渲染管线，而不是复制整套代码。
todos:
  - id: add-render-scene-protocol
    content: 新增 `RenderScene` 协议（update + renderCamera/renderLighting/modelMatrix + 可选 mesh config）
    status: pending
  - id: refactor-engine-runtime-scene-injection
    content: EngineRuntime 改为 scene 注入，移除对 Nier2BScene 的硬编码依赖
    status: pending
  - id: move-nier2bscene-into-gamedemo1
    content: 将 `GameEngine_Ver_1/Runtime/Nier2BScene.swift` 移动到 `GameDemo1/` 并实现 RenderScene
    status: pending
  - id: make-mainviewcontroller-configurable
    content: macOS MainViewController 支持注入 scene/config；旧 macOS AppDelegate 默认用 CubeDemoScene
    status: pending
  - id: embed-engine-in-gamedemo1-swiftui
    content: GameDemo1 ContentView 用 NSViewControllerRepresentable 嵌入 MainViewController，并传入 Nier2BScene
    status: pending
  - id: wire-target-membership
    content: 修改 pbxproj：GameDemo1 target 引入引擎 root group，同时排除旧 macOSAppDelegate.swift 避免 @main 冲突
    status: pending
  - id: verify-stl-resource
    content: 确认 `nier_2b.stl` 在 GameDemo1 bundle 内可加载；必要时共享资源 target membership
    status: pending
  - id: write-commit-record
    content: 新增 commit_records 记录本次迁移（before/after 代码块 + 路径/函数注释）
    status: pending
isProject: false
---

# 方案1：EngineRuntime 场景注入 + Nier2BScene 移到 GameDemo1

## 关键结论（基于现状代码）

- `EngineRuntime` 目前硬编码 `private let demoScene = Nier2BScene()`（`[GameEngine_Ver_1/Runtime/EngineRuntime.swift](/Users/shaun/Library/Mobile%20Documents/com~apple~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/Runtime/EngineRuntime.swift)`），所以要“移植 Nier2BScene 到新 target”，必须先**把 Runtime 对具体 Scene 的依赖抽掉**。
- `GameDemo1` 是 **macOS SwiftUI app**（`SDKROOT = macosx`），且自身已有 `@main`（`[GameDemo1/GameDemo1App.swift](/Users/shaun/Library/Mobile%20Documents/com~apple~CloudDocs/Develop/GameEngine_Ver_1/GameDemo1/GameDemo1App.swift)`）。因此把 `GameEngine_Ver_1/Platforms/macOS/macOSAppDelegate.swift`（也有 `@main`）编进 `GameDemo1` 会冲突，必须通过 **target exclusion** 或 **编译条件** 解决。

## 实施策略（不复制 Nier2BScene）

- **移动（不是复制）** `Nier2BScene.swift` 到 `GameDemo1/`，让它自然属于新 target（file-system synchronized group）。
- **Scene 注入**：`EngineRuntime` 持有 `any RenderScene`（或 type-erased scene），由 host（macOS/iOS VC 或 SwiftUI host）在初始化时传入。
- **Host 复用而不复制**：把现有 `MainViewController` 改成“可配置的 engine host”，通过闭包/配置注入 scene 与 mesh；`GameEngine_Ver_1` 与 `GameDemo1` 都复用它，而不是各自复制一份。

## 具体改动点（按依赖链路）

### 1) 定义渲染侧 Scene 协议（Runtime ↔ Scene 边界）

新增文件（建议）：

- `GameEngine_Ver_1/Runtime/RenderScene.swift`

协议建议只暴露 Runtime 真正需要的能力（避免把 Scene 绑死到某个具体结构体）：

- `func update(input: InputSystem.InputSnapshot, viewportRectPxTopLeft: CGRect)`
- `var renderCamera: RenderCamera { get }`
- `var renderLighting: RenderLightingRig { get }`
- `var modelMatrix: simd_float4x4 { get }`
- （二选一）
  - **A（更干净）**：Scene 提供 `meshResource` / `meshShadingMode`（Runtime 不再 hardcode `.stl(name:"nier_2b")`）
  - **B（更少改动）**：Runtime init 继续接收 `meshResource/meshShadingMode`（Scene 只管相机/变换）

我会默认采用 **A**，因为你已经在做“View = Camera + 渲染意图”的边界；mesh/shading 更像渲染意图。

### 2) 改造 `EngineRuntime`：scene 注入，移除对 `Nier2BScene` 的硬依赖

- 文件：`[GameEngine_Ver_1/Runtime/EngineRuntime.swift](/Users/shaun/Library/Mobile%20Documents/com~apple~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/Runtime/EngineRuntime.swift)`
- 改动：
  - `init(...)` 增加参数 `scene: any RenderScene`
  - 用 `scene` 的 mesh 配置创建 `Renderer`
  - `tickRenderFrame()` 调用 `scene.update(...)` 并把 `scene.renderCamera/renderLighting/modelMatrix` 传给 renderer

### 3) Scene 侧适配协议

- `CubeDemoScene`：实现 `RenderScene`
- **移动** `Nier2BScene.swift`：
  - 从 `GameEngine_Ver_1/Runtime/Nier2BScene.swift` **移动到** `GameDemo1/Nier2BScene.swift`
  - 并实现 `RenderScene`

> 这样 `GameDemo1` 拥有 Nier2BScene 的代码归属；旧 target 不再编译它。

### 4) Host 层复用：让 `MainViewController` 可配置（不要复制 host 代码）

- 文件：`[GameEngine_Ver_1/Platforms/macOS/macOSViewController.swift](/Users/shaun/Library/Mobile%20Documents/com~apple~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/Platforms/macOS/macOSViewController.swift)`
- 改造 `MainViewController`：
  - 增加 `init(config:)`（或 `init(makeScene:)`）
  - `viewDidLoad` 里用注入的 scene 创建 `EngineRuntime`
- 更新旧 macOS app 入口（`[GameEngine_Ver_1/Platforms/macOS/macOSAppDelegate.swift](/Users/shaun/Library/Mobile%20Documents/com~apple~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/Platforms/macOS/macOSAppDelegate.swift)`）：改为传 `CubeDemoScene()` 作为默认 scene。

### 5) `GameDemo1`：SwiftUI 嵌入 Engine Host，并传入 `Nier2BScene`

- 文件：`[GameDemo1/ContentView.swift](/Users/shaun/Library/Mobile%20Documents/com~apple~CloudDocs/Develop/GameEngine_Ver_1/GameDemo1/ContentView.swift)`
- 做法：新增一个 `NSViewControllerRepresentable` 包装 `MainViewController(config:)`，在 `ContentView.body` 里全屏展示。

### 6) 让 `GameDemo1` 编译到引擎 core（但不编译旧的 `@main`）

- 文件：`GameEngine_Ver_1.xcodeproj/project.pbxproj`
- 改动：
  - 将 `GameEngine_Ver_1` 的 `PBXFileSystemSynchronizedRootGroup` 加入 `GameDemo1` target 的 `fileSystemSynchronizedGroups`（让它能直接使用引擎源码，避免复制）。
  - 在 `GameDemo1` 的 build settings 增加 `EXCLUDED_SOURCE_FILE_NAMES = macOSAppDelegate.swift`（避免 `@main` 冲突）。

> 这一步是关键：否则 `GameDemo1` 无法引用引擎代码；但又必须排除旧 `@main`。

### 7) 资源校验

- 确认 `nier_2b.stl` 在 **GameDemo1.app bundle** 中可被 `Bundle.main.url(forResource:withExtension:)` 找到。
  - 若资源当前只存在于旧 target 的 bundle，需要把资源文件放在一个“两个 target 都能打包”的位置，或把资源加入 `GameDemo1`（资源可以共享 target membership，不算复制代码）。

## 验证点

- `GameEngine_Ver_1`（旧 app）：仍可运行（默认 `CubeDemoScene`）。
- `GameDemo1`（新 app）：启动后直接显示 Nier2BScene（相机交互与旧场景一致：orbit/zoom/roll/pan）。
- 不出现 `@main` 冲突（`GameDemo1App` 唯一入口；旧 `macOSAppDelegate.swift` 被排除）。

## 记录

- 完成后按你的规则新增一份 `commit_records/<timestamp>_migrate_nier2bscene_to_gamedemo1_scheme1.md` 说明迁移与边界变化。

