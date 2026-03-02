---
name: ShellEngine_定义与接入
overview: 在 MainShellApp 内引入统一的 `ShellEngine` 抽象，让 Game 与 Editor 以“各自独立的 Engine+Runtime + 平台后端”作为 slot 切换单位；并把 Presentation feed/control backend 归属到 engine 内部，由 engine 提供平台 bind/unbind。
todos:
  - id: add-shellengine-protocol
    content: 新增 `ShellEngine` 协议（含 inputIngress + lifecycle + 平台 bind/unbind），并提供 backgroundTick/shutdown 默认实现。
    status: completed
  - id: add-engineruntime-adapter
    content: 新增 `EngineRuntimeShellEngine` wrapper，创建并持有平台 Presentation backends，转发生命周期与渲染调用。
    status: completed
  - id: migrate-appcoordinator
    content: 将 `AppCoordinator` / `RuntimeSlot` / factories 从 `ShellRuntime` 全量迁移为 `ShellEngine`。
    status: completed
  - id: migrate-ios-shellvc
    content: 改造 `MainShellViewController_iOS`：移除 backend 字段，改为创建/缓存 engine，并在切换时 bind/unbind + 更新 `mtkView.ingress`。
    status: completed
  - id: migrate-macos-shellvc
    content: 改造 `MainShellViewController_macOS`：同 iOS，特别处理 window.delegate 绑定的 unbind 顺序。
    status: completed
  - id: sanity-check
    content: 在两端平台上快速走通：启动->Game 渲染、切换到 Editor、用三种 leaving policy 往返切换、后台 tick 仍不渲染。
    status: completed
isProject: false
---

## 目标

- **定义一个跨 Game/Editor 的 `ShellEngine` 协议**，作为 `AppCoordinator` 统一管理的对象。
- **engine 内部持有并管理平台 Presentation backends（feed/control）**，对外只暴露 `bind/unbind` 与 `inputIngress`，让 `MainShellViewController_*` 不再持有 backend 实例。
- **把当前 `EngineRuntime + Nier2BGameInstance` 与 `EditorStubGameInstance` 以 wrapper 的方式适配为 `ShellEngine`**，先跑通现有切换/生命周期/后台 tick 逻辑，为后续替换为真正 `MotionEditorEngine` 留接口。

## 现状要点（用于对齐接口形状）

- `MTKView` 子类已统一通过 `weak var ingress: InputIngressPort?` 接收输入（iOS/macOS 都一致），例如 `[GameEngine_Ver_1/Platforms/iOS/iOSContentView.swift](GameEngine_Ver_1/Platforms/iOS/iOSContentView.swift)`、`[GameEngine_Ver_1/Platforms/macOS/macOSViewController.swift](GameEngine_Ver_1/Platforms/macOS/macOSViewController.swift)`。
- `EngineRuntime` 已暴露 `let inputIngress: InputIngress`，并通过工厂生成 `PresentationFeedPort/PresentationControlPort`（见 `[GameEngine_Ver_1/Runtime/EngineRuntime.swift](GameEngine_Ver_1/Runtime/EngineRuntime.swift)`）。
- 目前 `AppCoordinator` 管的是 `ShellRuntime`（协议 + `extension EngineRuntime: ShellRuntime`），以及 `MainShellViewController_*` 自己持有并 bind/unbind platform backend（见 `[GameEngine_Ver_1/MainShell/AppCoordinator.swift](GameEngine_Ver_1/MainShell/AppCoordinator.swift)`、`[GameEngine_Ver_1/MainShell/Platforms/iOS/MainShellViewController_iOS.swift](GameEngine_Ver_1/MainShell/Platforms/iOS/MainShellViewController_iOS.swift)`、`[GameEngine_Ver_1/MainShell/Platforms/macOS/MainShellViewController_macOS.swift](GameEngine_Ver_1/MainShell/Platforms/macOS/MainShellViewController_macOS.swift)`）。

## 设计方案

### `ShellEngine` 协议（新增）

放在 `[GameEngine_Ver_1/MainShell/ShellEngine.swift](GameEngine_Ver_1/MainShell/ShellEngine.swift)`（或同目录合理位置）。建议包含：

- **渲染/采样/生命周期**：`tickRenderFrame()`、`refreshPresentationSample()`、`onFocusLost()`、`backgroundTick(now:deadline:)`、`shutdown()`（保留现有语义：后台 tick 不允许渲染）。
- **输入入口**：`var inputIngress: InputIngressPort? { get }`（供 `mtkView.ingress = activeEngine.inputIngress`）。
- **平台绑定（engine 拥有 backends）**：用条件编译提供平台专用 bind/unbind：
  - iOS/visionOS：`bind(view: UIView, scene: UIWindowScene?, rootViewController: UIViewController?)` / `unbind()`
  - macOS：`bind(view: NSView, window: NSWindow)` / `unbind()`

> 约束：避免让 `AppCoordinator` 依赖 UIKit/AppKit；平台 bind 仍由 `MainShellViewController_`* 调用，但具体 backend 对象由 engine 内部持有。

### `EngineRuntimeShellEngine` 适配器（新增）

新增一个 wrapper 类（例如 `[GameEngine_Ver_1/MainShell/EngineRuntimeShellEngine.swift](GameEngine_Ver_1/MainShell/EngineRuntimeShellEngine.swift)`）：

- 内部持有 `EngineRuntime`。
- 在创建 `EngineRuntime` 时，利用其 `makePresentationFeed/makePresentationControl` 工厂闭包 **捕获并保存** 实际 backend 实例（例如 `IOSPresentationFeedBackend`、`IOSPresentationControlBackend`、`MacPresentationFeedBackend`、`MacPresentationControlBackend`），以便实现 `bind/unbind`。
- `inputIngress` 直接转发 `runtime.inputIngress`。
- `tickRenderFrame/refreshPresentationSample/onFocusLost/...` 转发到 `EngineRuntime`（如 `onFocusLost()` 现有实现）。

### `AppCoordinator` 全量迁移为管理 `ShellEngine`

修改 `[GameEngine_Ver_1/MainShell/AppCoordinator.swift](GameEngine_Ver_1/MainShell/AppCoordinator.swift)`：

- `ShellRuntime` -> `ShellEngine`（slot 字段、factory 类型、初始化参数全部替换）。
- `RuntimeSlot.runtime` 改为 `ShellEngine?`。
- `makeGameRuntime/makeEditorRuntime` 改为 `makeGameEngine/makeEditorEngine`（返回 `ShellEngine?`）。
- `switchMode` 的 `.terminate` 分支依旧调用 `shutdown()` 并置空。

### 两端 `MainShellViewController_`* 收敛：只管理 view + engine 创建与绑定

分别修改：

- `[GameEngine_Ver_1/MainShell/Platforms/iOS/MainShellViewController_iOS.swift](GameEngine_Ver_1/MainShell/Platforms/iOS/MainShellViewController_iOS.swift)`
- `[GameEngine_Ver_1/MainShell/Platforms/macOS/MainShellViewController_macOS.swift](GameEngine_Ver_1/MainShell/Platforms/macOS/MainShellViewController_macOS.swift)`

改动要点：

- 删除 `gameFeedBackend/gameControlBackend/editorFeedBackend/editorControlBackend` 等字段。
- `gameRuntime/editorRuntime` 替换为 `gameEngine/editorEngine`（类型 `ShellEngine?` 或具体 `EngineRuntimeShellEngine?`）。
- `ensureGameRuntime()`/`ensureEditorRuntime()` 替换为 `ensureGameEngine()`/`ensureEditorEngine()`：内部创建 `EngineRuntimeShellEngine(mtkView:..., game: Nier2BGameInstance()/EditorStubGameInstance(), viewportPolicy:...)`。
- `bindPlatformBackendsForActiveMode(...)` 变为 `bindActiveEngineToPlatform(...)`：
  - 确保当前 mode 的 engine 已存在
  - `mtkView.ingress = activeEngine.inputIngress`
  - 调用 `activeEngine.bind(...)`
  - 在切换前/后对离开的 engine 调用 `unbind()`（避免 macOS window.delegate 之类的残留）。
- `terminateGameRuntime/terminateEditorRuntime` 变为 `terminateGameEngine/terminateEditorEngine`：调用 engine 的 `unbind()` 并置空强引用。

## 风险与验证点

- **macOS `NSWindow.delegate` 争用**：当前 feed backend 绑定会设置 `window.delegate = self`，切换时务必 `unbind()` 离开方再 `bind()` 进入方。
- **输入链路**：每次切换后必须更新 `mtkView.ingress` 指向当前 engine 的 `inputIngress`。
- **生命周期**：`onAppWillResignActive/onAppDidBecomeActive` 仍由 `MainShellViewController_`* 转发到 `AppCoordinator`，Coordinator 再转发到 active engine。

## 交付物

- 新增 `ShellEngine` 协议文件 + `EngineRuntimeShellEngine` 适配器。
- `AppCoordinator`、iOS/macOS `MainShellViewController_`* 完整迁移到 `ShellEngine`。
- 现有 Game/Editor stub 仍可切换，且 `.pause/.backgroundContinue/.terminate` 行为保持不变。

