20260302_144347_shellengine_define_and_wire_engine_slots

## 背景 / 目的

这次改动的目标是：**把 MainShellApp 的 mode 切换单位从 `ShellRuntime`（仅 runtime）升级为 `ShellEngine`（engine 级别）**。

动机：
- **Game 与 Editor 更像两个 App**：各自管理各自资源、平台后端（Presentation feed/control）、生命周期；切换时可以接受重新加载/销毁。
- **平台 Host（UIKit/AppKit + Window/Scene + MTKView）保持不变**：但 backend 的 bind/unbind 归属应该在 engine 内部，而不是散落在 shell view controller。

## 改动概览

- 新增 `ShellEngine` 协议：统一暴露 `inputIngress`、tick/lifecycle、平台 bind/unbind；并补充 shell 侧可选 `requestOrientationLock`。
- 新增 `EngineRuntimeShellEngine` 适配器：用 wrapper 把现有 `EngineRuntime` 适配成 `ShellEngine`，并把 `PresentationFeed/Control backend` 的创建与 bind/unbind 收进 engine 内部。
- `AppCoordinator`：从 `ShellRuntime` 全量迁移为管理 `ShellEngine`（slot 存 engine，factory 也变成 engine factory）。
- iOS/macOS 的 `MainShellViewController_*`：移除 backend 字段与 runtime 工厂细节，改为创建/缓存 engine；切换时先 `unbind()` leaving engine，再切换并 `bind()` active engine。
- 为避免旧路径编译断裂：同步更新旧的 `Platforms/iOS/iOSViewController.swift` 与 `Platforms/macOS/macOSViewController.swift`，让它们也使用 `EngineRuntimeShellEngine + AppCoordinator(gameEngine:)`。

## 关键改动 1：新增 `ShellEngine` 协议

### 修改前（没有 `ShellEngine`）

之前的 `AppCoordinator` 内部定义 `ShellRuntime`，并直接 `extension EngineRuntime: ShellRuntime`，导致：
- shell 只能管理 “runtime tick/lifecycle”，但 **平台 backends 的 bind/unbind 仍在 VC 外层**。
- 想把 “Editor = 独立 engine/runtime” 的边界固化时，接口不够表达“engine owns backends”。

### 修改后：`ShellEngine`（新增文件）

```swift
// File: GameEngine_Ver_1/MainShell/ShellEngine.swift
// Protocol: ShellEngine
// Purpose:
// - 让 shell 以 engine 为 slot 单位进行切换与生命周期管理
// - engine 内部持有 platform presentation backends，通过 bind/unbind 连接/断开平台对象
// - 统一暴露 inputIngress 给 MTKView 子类转发输入
protocol ShellEngine: AnyObject {
    // Func/Var: inputIngress
    // Purpose: 平台输入入口（iOS/macOS 的 MTKView 子类将触摸/鼠标/键盘事件转发到这里）
    var inputIngress: InputIngressPort? { get }

    // Func: tickRenderFrame / refreshPresentationSample
    // Purpose: 每帧渲染与 presentation 采样
    func tickRenderFrame()
    func refreshPresentationSample()

    // Func: onFocusLost
    // Purpose: 失焦/退后台时重置输入、释放 pointer capture 等
    func onFocusLost()

    // Func: backgroundTick / shutdown
    // Purpose: 后台工作 tick（禁止渲染）与可选销毁钩子
    func backgroundTick(now: TimeInterval, deadline: TimeInterval)
    func shutdown()

    // Func: requestOrientationLock
    // Purpose: shell 侧请求（不来自 runtime），用于启动时等场景强制设置横竖屏锁定
    func requestOrientationLock(_ lock: PresentationSystem.OrientationLock)

    // Func: bind/unbind (platform-specific)
    // Purpose: engine 拥有平台 backend，并在这里绑定/解绑 view/window/scene 等平台对象
#if os(iOS) || os(visionOS)
    func bind(view: UIView, scene: UIWindowScene?, rootViewController: UIViewController?)
    func unbind()
#elseif os(macOS)
    func bind(view: NSView, window: NSWindow)
    func unbind()
#else
    func unbind()
#endif
}
```

## 关键改动 2：新增 `EngineRuntimeShellEngine`（把 backends 收进 engine）

### 修改前（backends 在 VC 层创建与持有）

以 iOS 侧 Editor runtime 工厂为例，backends 由 VC 持有：

```swift
// File: GameEngine_Ver_1/MainShell/Platforms/iOS/MainShellViewController_iOS.swift
// Func: coordinator.makeEditorRuntime (before)
// Purpose:
// - 在 VC 里创建 EngineRuntime
// - 并把 IOSPresentationFeedBackend / IOSPresentationControlBackend 保存到 VC 字段，用于后续 bind/unbind
coordinator.makeEditorRuntime = { [weak self] in
    guard let self else { return nil }
    if let existing = self.editorRuntime { return existing }

    let rt = EngineRuntime(
        mtkView: self.mtkView,
        viewportPolicy: .singleFullScreen(.fitNoCrop),
        game: EditorStubGameInstance(),
        makePresentationFeed: { [weak self] store, events in
            let feed = IOSPresentationFeedBackend(store: store, events: events)
            self?.editorFeedBackend = feed
            return feed
        },
        makePresentationControl: { [weak self] _events in
            let ctrl = IOSPresentationControlBackend()
            self?.editorControlBackend = ctrl
            return ctrl
        }
    )
    self.editorRuntime = rt
    return rt
}
```

问题：切换单位是 runtime，但 backends 与平台绑定分散在 VC 层，**很难把“engine owns platform wiring”变成硬边界**。

### 修改后：用 `EngineRuntimeShellEngine` 适配现有 `EngineRuntime`

```swift
// File: GameEngine_Ver_1/MainShell/EngineRuntimeShellEngine.swift
// Class: EngineRuntimeShellEngine
// Purpose:
// - wrapper 现有 EngineRuntime，使其实现 ShellEngine
// - 在 init 中通过 EngineRuntime 的工厂闭包创建并持有 platform feed/control backends
// - 提供 bind/unbind，把平台对象连接/断开到 backend
final class EngineRuntimeShellEngine: ShellEngine {
    private let runtime: EngineRuntime

    // Func: init(...)
    // Purpose: 创建 EngineRuntime，并捕获 backends 以支持 bind/unbind
    init(mtkView: MTKView, viewportPolicy: ViewportSystem.ViewportPolicy, inputSamplingMode: InputSystem.InputSamplingMode = .frameSampled, game: GameInstance) {
        // Create backends via init-time local variables to avoid capturing self before init completes.
        var feedLocal: IOSPresentationFeedBackend?
        var controlLocal: IOSPresentationControlBackend?

        let rt = EngineRuntime(
            mtkView: mtkView,
            viewportPolicy: viewportPolicy,
            inputSamplingMode: inputSamplingMode,
            game: game,
            makePresentationFeed: { store, events in
                let b = IOSPresentationFeedBackend(store: store, events: events)
                feedLocal = b
                return b
            },
            makePresentationControl: { _events in
                let b = IOSPresentationControlBackend()
                controlLocal = b
                return b
            }
        )
        self.runtime = rt
        self.feedBackend = feedLocal
        self.controlBackend = controlLocal
    }

    // Var: inputIngress
    // Purpose: MTKView 子类转发输入时使用
    var inputIngress: InputIngressPort? { runtime.inputIngress }

    // Func: requestOrientationLock
    // Purpose: shell 侧请求横竖屏锁定（复用 EngineRuntime.presentation）
    func requestOrientationLock(_ lock: PresentationSystem.OrientationLock) {
        runtime.presentation.enqueueOrientationLock(lock)
        runtime.presentation.flushControlCommands()
    }

    // Func: bind/unbind (iOS)
    // Purpose: 连接/断开平台对象（UIView/Scene/RootVC）到 backend
    func bind(view: UIView, scene: UIWindowScene?, rootViewController: UIViewController?) {
        feedBackend?.bind(view: view, scene: scene)
        controlBackend?.bind(scene: scene, rootViewController: rootViewController)
    }
    func unbind() {
        feedBackend?.unbind()
        controlBackend?.bind(scene: nil, rootViewController: nil)
    }
}
```

> macOS 侧同理，只是 bind/unbind 的参数是 `NSView + NSWindow`，并且 feed backend 会设置 `window.delegate = self`，因此切换时先 `unbind()` 很关键。

## 关键改动 3：`AppCoordinator` 从 `ShellRuntime` 迁移到 `ShellEngine`

### 修改前：slot 持有 `ShellRuntime`，并在文件内定义协议

```swift
// File: GameEngine_Ver_1/MainShell/AppCoordinator.swift
// Protocol: ShellRuntime (before)
// Purpose: coordinator 只关心 tick/lifecycle；EngineRuntime 直接 conform
protocol ShellRuntime: AnyObject {
    func tickRenderFrame()
    func refreshPresentationSample()
    func onFocusLost()
    func backgroundTick(now: TimeInterval, deadline: TimeInterval)
    func shutdown()
}
extension EngineRuntime: ShellRuntime {}
```

### 修改后：slot 持有 `ShellEngine`，factory 返回 engine

```swift
// File: GameEngine_Ver_1/MainShell/AppCoordinator.swift
// Class: RuntimeSlot / AppCoordinator (after)
// Purpose:
// - slot 单位变为 ShellEngine
// - 退出策略（pause/backgroundContinue/terminate）对 engine 生效
final class RuntimeSlot {
    var engine: ShellEngine?
    var state: RuntimeSlotState = .terminated
}

final class AppCoordinator: NSObject, EngineLoopDriver {
    // Func/Var: makeGameEngine/makeEditorEngine
    // Purpose: 为被 terminate 的 slot 重新创建 engine
    var makeGameEngine: (() -> ShellEngine?)?
    var makeEditorEngine: (() -> ShellEngine?)?

    // Func: init(gameEngine:)
    // Purpose: 初始启动时注入 Game engine
    init(gameEngine: ShellEngine) { /* ... */ }

    // Func: switchMode(to:leavingPolicy:)
    // Purpose: leavingPolicy==terminate 时调用 engine.shutdown 并置空引用
}
```

## 关键改动 4：iOS/macOS 的 MainShell VC 改为“engine owns backends”

### 修改前
- VC 持有 `gameFeedBackend/gameControlBackend/editorFeedBackend/editorControlBackend`
- VC 创建 `EngineRuntime`，并在工厂里把 backend 赋值到 VC 字段
- 切换时 VC 自己负责 bind/unbind backend

### 修改后
- VC 只缓存 `gameEngine/editorEngine`（`EngineRuntimeShellEngine`）
- 每次切换：
  - 先对 leaving engine `unbind()`（避免残留 platform delegate/scene binding）
  - `coordinator.switchMode(...)`
  - 绑定 active engine：`mtkView.ingress = activeEngine.inputIngress` + `activeEngine.bind(...)`

代表性代码（iOS）：

```swift
// File: GameEngine_Ver_1/MainShell/Platforms/iOS/MainShellViewController_iOS.swift
// Func: toggleMode(leavingPolicy:) + bindPlatformBackendsForActiveMode (after)
// Purpose:
// - 切换前先 unbind leaving engine
// - 切换后 bind active engine，并更新 mtkView.ingress 指向 active engine 的 inputIngress
private func toggleMode(leavingPolicy: RuntimeExitPolicy) {
    let leavingMode = coordinator.activeMode
    let next: AppMode = (coordinator.activeMode == .game) ? .editor : .game

    switch leavingMode {
    case .game:  gameEngine?.unbind()
    case .editor: editorEngine?.unbind()
    }

    coordinator.switchMode(to: next, leavingPolicy: leavingPolicy)

    if leavingPolicy == .terminate {
        switch leavingMode {
        case .game:  terminateGameEngine()
        case .editor: terminateEditorEngine()
        }
    }

    bindPlatformBackendsForActiveMode()
}

private func bindPlatformBackendsForActiveMode() {
    let scene = view.window?.windowScene
    let rootVC: UIViewController = self
    switch coordinator.activeMode {
    case .game:
        guard let eng = ensureGameEngine() else { return }
        mtkView.ingress = eng.inputIngress
        eng.bind(view: view, scene: scene, rootViewController: rootVC)
    case .editor:
        guard let eng = ensureEditorEngine() else { return }
        mtkView.ingress = eng.inputIngress
        eng.bind(view: view, scene: scene, rootViewController: rootVC)
    }
}
```

macOS 侧同理（bind 参数为 `view + window`），并在切换前优先 `unbind()` 避免 `NSWindow.delegate` 争用。

## 兼容性修复：旧 `Platforms/*/*ViewController.swift` 同步接线

由于 `AppCoordinator` 初始化签名从 `init(gameRuntime:)` 改为 `init(gameEngine:)`，旧的 `iOSViewController` / `macOSViewController` 若保留会直接编译失败。

因此这次也同步把它们改为使用 `EngineRuntimeShellEngine`：
- iOS：`GameEngine_Ver_1/Platforms/iOS/iOSViewController.swift`
- macOS：`GameEngine_Ver_1/Platforms/macOS/macOSViewController.swift`

示例（iOS）：

```swift
// File: GameEngine_Ver_1/Platforms/iOS/iOSViewController.swift
// Func: viewDidLoad/viewDidAppear (after)
// Purpose:
// - 旧路径也改为 engine 模式，避免因 AppCoordinator 签名变化导致编译断裂
engine = EngineRuntimeShellEngine(
    mtkView: mtkView,
    viewportPolicy: .singleFullScreen(.fitNoCrop),
    game: Nier2BGameInstance()
)
mtkView.ingress = engine.inputIngress
coordinator = AppCoordinator(gameEngine: engine)
engine.bind(view: view, scene: view.window?.windowScene, rootViewController: self)
```

## 文件清单

### 新增
- `GameEngine_Ver_1/MainShell/ShellEngine.swift`
- `GameEngine_Ver_1/MainShell/EngineRuntimeShellEngine.swift`

### 修改
- `GameEngine_Ver_1/MainShell/AppCoordinator.swift`
- `GameEngine_Ver_1/MainShell/Platforms/iOS/MainShellViewController_iOS.swift`
- `GameEngine_Ver_1/MainShell/Platforms/macOS/MainShellViewController_macOS.swift`
- `GameEngine_Ver_1/Platforms/iOS/iOSViewController.swift`
- `GameEngine_Ver_1/Platforms/macOS/macOSViewController.swift`

