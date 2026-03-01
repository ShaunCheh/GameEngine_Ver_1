---
name: MainShellApp 外壳接入计划
overview: 实现一个新的 MainShellApp（iOS+macOS）作为唯一 App 入口，把现有 GameEngine_Ver_1 的运行时装配迁移为“可被 App 壳加载/暂停/恢复/终止”的运行时对象，先确保 Game 能跑通，再为后续 Editor runtime 预留槽位与生命周期状态机。
todos:
  - id: phase0-targets
    content: 创建 MainShellApp target，并将 GameEngine_Ver_1 target 改为库/移除 @main 入口（解决入口冲突）
    status: pending
  - id: phase1-run-game
    content: 在 MainShellApp（iOS+macOS）中接入现有 EngineRuntime+Nier2BGameInstance，确保可运行可渲染
    status: pending
  - id: phase2-coordinator
    content: 引入 AppCoordinator 与统一 EngineLoop 路由，为模式切换预留架构（仍只跑 Game）
    status: pending
  - id: phase3-editor-stub
    content: 加入 EditorRuntime 空壳，验证双槽位切换与实例隔离
    status: pending
  - id: phase4-lifecycle
    content: 实现 pause/backgroundContinue/terminate 三态生命周期状态机与平台事件对接
    status: pending
  - id: phase5-editor-skeleton
    content: 搭建 Editor Document/UndoRedo/Timeline/Evaluation/Tools 目录与最小接口，为真正编辑器迭代铺路
    status: pending
isProject: false
---

# MainShellApp（替换入口）分阶段落地计划

## 目标与约束

- **目标**：先把外层 `MainShellApp` 做出来，并在 iOS+macOS 两端都能“驱动并显示”现有 Game（当前是 `EngineRuntime + Nier2BGameInstance()`）。
- **约束**：`GameEngine_Ver_1` 现有代码里同时存在 iOS/macOS 的 `@main` 入口（例如 `[GameEngine_Ver_1/Platforms/macOS/macOSAppDelegate.swift](/Users/shaun/Library/Mobile%20Documents/com~apple~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/Platforms/macOS/macOSAppDelegate.swift)` 与 `[GameEngine_Ver_1/Platforms/iOS/iOSAppDelegate.swift](/Users/shaun/Library/Mobile%20Documents/com~apple~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/Platforms/iOS/iOSAppDelegate.swift)`），因此你选择的“replace 策略”要求把这些入口迁出/剥离，否则会产生 `@main` 冲突。
- **平台**：按你选择 **iOS+macOS 同步推进**。

## 现状关键接入点（用于迁移对照）

- iOS 现有装配点在 `[GameEngine_Ver_1/Platforms/iOS/iOSViewController.swift](/Users/shaun/Library/Mobile%20Documents/com~apple~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/Platforms/iOS/iOSViewController.swift)`：创建 `MTKView` → 创建 `EngineRuntime(mtkView:..., game: Nier2BGameInstance())` → `mtkView.ingress = runtime.inputIngress` → `mtkView.delegate = EngineLoop(runtime:)`。
- macOS 现有装配点在 `[GameEngine_Ver_1/Platforms/macOS/macOSViewController.swift](/Users/shaun/Library/Mobile%20Documents/com~apple~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/Platforms/macOS/macOSViewController.swift)`：同样创建 `MTKView`、`EngineRuntime`、绑定 feed/control backend、安装 focus observers。
- 渲染驱动入口是 `[GameEngine_Ver_1/Runtime/EngineLoop.swift](/Users/shaun/Library/Mobile%20Documents/com~apple~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/Runtime/EngineLoop.swift)`：`draw(in:) { runtime.tickRenderFrame() }`。

---

## 阶段 0：工程/target 结构调整（只做“能编译链接”的最小拆分）

**目的**：让 `MainShellApp` 成为唯一 App 入口，同时把引擎代码变成可被 App 壳复用的模块（Framework 或静态库 target）。

- **0.1 新建 target**：创建 `MainShellApp`（iOS+macOS），作为新的可运行 App。
- **0.2 改造现有 `GameEngine_Ver_1` target**：将其从“App target（含 @main）”转成“库 target（不含 @main）”。
  - 把 `@main` 所在文件迁移到 `MainShellApp` target，或通过编译条件把它们从库 target 中排除。
  - 迁移/排除的核心文件：
    - iOS：`[GameEngine_Ver_1/Platforms/iOS/iOSAppDelegate.swift](/Users/shaun/Library/Mobile%20Documents/com~apple~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/Platforms/iOS/iOSAppDelegate.swift)`
    - macOS：`[GameEngine_Ver_1/Platforms/macOS/macOSAppDelegate.swift](/Users/shaun/Library/Mobile%20Documents/com~apple~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/Platforms/macOS/macOSAppDelegate.swift)`
- **0.3 共享源代码的归属**：`MainShellApp` 只依赖引擎库 target，不直接把引擎源文件编进 app（避免重复编译、符号冲突）。

**验收标准**

- Xcode 中只保留一个“用于运行”的 App 入口：`MainShellApp`。
- 引擎库 target 可被 `MainShellApp` 正常 link。

---

## 阶段 1：MainShellApp 最小外壳（只跑 Game，先不做 Editor）

**目的**：用新壳把现有 Game 跑起来，证明“壳→引擎库→EngineRuntime→Renderer”链路打通。

### 1.1 AppShell：最小生命周期接口（先不做后台继续）

- 新增一个非常小的 runtime 协议（命名示例）：
  - `AppRuntime`: `tickRenderFrame()`、`onWillResignActive()`、`onDidBecomeActive()`、`shutdown()`。
- `MainShellApp` 持有 `currentRuntime`，先固定为 `GameRuntime`。

### 1.2 GameRuntime：把现有装配逻辑封装为“可被壳控制的对象”

- 把现有 VC 中的装配逻辑搬进 `GameRuntime`（或 `GameEngineHost`）：
  - 组合 `MTKView`（平台端创建）与 `EngineRuntime`（引擎库创建）。
  - 把 `mtkView.ingress = runtime.inputIngress` 与 `mtkView.delegate = EngineLoop(runtime:)` 作为标准接入步骤（来自 iOS/macOS 现状代码）。

### 1.3 iOS 平台壳：提供一个容器 VC 承载 MTKView

- `MainShellApp` iOS 侧保留 UIKit 入口（或 SwiftUI 包一层），核心是提供一个 `UIViewController`：
  - 创建 `MTKView`（可复用你现有 `iOSMTKContentView` 类）
  - 把 view 交给 `GameRuntime.attach(to:)` 或在 runtime 初始化时注入。
- 绑定 iOS 的 active/resign 通知，转发给 `currentRuntime`（对应你现在 iOS 的 `onAppWillResignActive -> runtime.onFocusLost()` 思路）。

### 1.4 macOS 平台壳：提供一个 MainWindow + 容器 VC

- 新建 `MainShellApp` 的 `AppDelegate`（只在 app target 中）：创建 window → 设置 content VC。
- content VC 创建 `MTKView`（可复用 `macOSMTKContentView`）并挂接 `GameRuntime`。
- 继续安装 `didResignKey` 等 focus observers，并转发给 `currentRuntime.onWillResignActive()`。

**验收标准**

- iOS：运行 `MainShellApp` 后能看到现有引擎画面/清屏色（并能响应基本输入）。
- macOS：运行 `MainShellApp` 后能看到现有引擎画面/清屏色，窗口失焦会触发 `onWillResignActive`（输入被 reset、指针捕获释放）。

---

## 阶段 2：AppCoordinator + Mode 切换骨架（仍然只让 Game 真正跑）

**目的**：把“外壳必须存在的协调点”提前立起来，为后续 Editor runtime 插槽做准备，但不急着实现 Editor。

- `AppCoordinator`：
  - `activeMode: .game/.editor`
  - `gameSlot: RuntimeSlot`、`editorSlot: RuntimeSlot`（先让 editorSlot 为空或 stub）
  - `switchMode(to:policy:)`（policy 先只实现 `.terminate` 和 `.pause`）
- `EngineLoop`：从“直接持有 EngineRuntime”改为“调用 coordinator.onDrawFrame()”，由 coordinator 决定是否转发到当前前台 runtime。

**验收标准**

- 在不引入 Editor 的情况下，Game 仍能正常运行。
- 可以通过一个临时触发点（菜单项/快捷键/按钮）调用 `switchMode`，并验证 Game 的 pause/terminate 路径不会崩。

---

## 阶段 3：引入 Editor 的空壳 Runtime（验证双槽位生命周期，不做真正编辑器功能）

**目的**：验证“Game 与 Editor 是两个 App”的语义：各自 runtime 独立创建/暂停/恢复/终止；切换时可接受重载。

- 新增 `EditorRuntime`（最小实现）：
  - 也创建一套 `EngineRuntime`（先复用同一个 `GameInstance` 或一个最简单的 `EditorPlaceholderGameInstance`），只为证明链路可复用。
  - 确认 editorSlot 与 gameSlot 的 `EventBus/Input/Renderer/AssetManager` 都是各自独立实例（避免串台）。

**验收标准**

- Game↔Editor 可切换。
- 两边各自 pause/terminate 都可工作。

---

## 阶段 4：加入“暂停 / 后台继续 / 终止”三态（这是你新增需求的核心）

**目的**：把切换语义从“销毁/重建”升级到可控状态机。

- 设计 `RuntimeSlotState`：`foregroundActive` / `paused` / `backgroundRunning` / `terminated`。
- 设计 `SwitchPolicy`：`.pause` / `.backgroundContinue` / `.terminate`。
- 设计 `AppRuntime` 的生命周期回调（建议最小集）：
  - `activate(reason:)`
  - `deactivate(reason:policy:)`
  - `renderTick(frame:)`（仅前台调用）
  - `backgroundTick(deadline:)`（仅 backgroundRunning 调用）
  - `shutdown()`
- AppShell 对接平台生命周期事件：
  - iOS：`UIApplication.willResignActive/didBecomeActive`（你现有 iOS VC 已在监听）
  - macOS：窗口失焦/应用失活通知（你现有 macOS VC 已在做）
- 后台继续的“硬闸门”：backgroundTick 禁止调用 `Renderer.drawFrame` / `MTKView.currentDrawable` 相关逻辑。

**验收标准**

- 切到后台或切换模式时，前台渲染必停。
- 选择 backgroundContinue 的 runtime 能持续进行“非渲染任务”（先用计数器/假任务验证），不会触发 Metal/Drawable。

---

## 阶段 5：为 Editor 真正的 Engine/Runtime 铺路（不实现全部，只搭骨架目录与接口）

**目的**：把 Editor 从“一个 Scene”升级为“以 Document 为权威”的编辑器内核，后续可迭代。

- 建立 Editor 目录骨架：`Document/UndoRedo/Timeline/Evaluation/Tools/ViewportInteraction/UI`。
- 把当前 `Nier2BSkeletonViewerScene` 中可复用的“骨骼求值/CPU picking/gizmo 数学”抽到 `Evaluation/` 与 `Tools/`（后续阶段做）。

**验收标准**

- EditorRuntime 的骨架可编译，且与 Host 生命周期契约对齐。

---

## 建议的最终目标文件树（落地后的形态）

（此树用于指导重构，不要求一次到位）

- `Apps/MainShellApp/AppShell/`*
- `Apps/MainShellApp/Platforms/iOS/*`, `Apps/MainShellApp/Platforms/macOS/*`
- `GameApp/GameEngine/Host/*`, `GameApp/GameEngine/Runtime/*`
- `EditorApp/EditorEngine/Host/*`, `EditorApp/EditorEngine/Runtime/*`
- 引擎共享实现仍保留在当前 `GameEngine_Ver_1/*`（后续可再整理到 `Shared/*`，但不强求与 MainShellApp 同步）。

