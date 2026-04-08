20260408_163303_gameapp_engine_runtime_complete_rename

## 背景 / 目的

本记录用于如实说明当前工作区里刚完成的 **GameApp 命名收口** 修改。

本次目标不是改行为，而是把 `GameApp` 这一侧仍残留的旧命名统一到已经确认的职责边界上：

- `EngineRuntime` -> `GameEngine`
- `GameInstance` -> `GameRuntime`
- `Nier2BGameInstance` -> `Nier2BGameRuntime`
- `SceneStackGameInstance` -> `SceneStackGameRuntime`
- `EngineRuntimeShellEngine` -> `GameShellEngine`
- `EditorStubGameInstance` -> `EditorStubGameRuntime`

说明：

- 本记录基于 **当前未提交工作区**、`git diff`、以及当前文件内容整理。
- 为避免噪音，下面不直接粘贴 raw `git diff`，而是用代码块按“修改前 / 修改后”说明。
- 当前 `git status` 下，物理改名尚未 `git add`，因此表现为 `D old` + `?? new`，而不是 `R old -> new`；这是当前工作区状态的一部分。

## 时间戳来源

```bash
# 来源: system command date
# Command: date +"%Y%m%d_%H%M%S"
20260408_163303
```

## 文件层面的实际变化

### 新增文件

- `GameEngine_Ver_1/GameApp/Engine/GameEngine.swift`
- `GameEngine_Ver_1/GameApp/Runtime/GameRuntime.swift`
- `GameEngine_Ver_1/GameApp/Runtime/Nier2BGameRuntime.swift`
- `GameEngine_Ver_1/GameApp/Runtime/SceneStackGameRuntime.swift`
- `GameEngine_Ver_1/MainShell/GameShellEngine.swift`
- `GameEngine_Ver_1/MainShell/EditorStubGameRuntime.swift`

### 删除旧文件

- `GameEngine_Ver_1/GameApp/Runtime/EngineRuntime.swift`
- `GameEngine_Ver_1/GameApp/Runtime/GameInstance.swift`
- `GameEngine_Ver_1/GameApp/Runtime/Nier2BGameInstance.swift`
- `GameEngine_Ver_1/GameApp/Runtime/SceneStackGameInstance.swift`
- `GameEngine_Ver_1/MainShell/EngineRuntimeShellEngine.swift`
- `GameEngine_Ver_1/MainShell/EditorStubGameInstance.swift`

### 联动修改文件

- `GameEngine_Ver_1/GameApp/Runtime/EngineLoop.swift`
- `GameEngine_Ver_1/MainShell/Platforms/macOS/MainShellViewController_macOS.swift`
- `GameEngine_Ver_1/MainShell/Platforms/iOS/MainShellViewController_iOS.swift`
- `GameEngine_Ver_1/Legacy/Platforms/macOS/macOSViewController.swift`
- `GameEngine_Ver_1/Legacy/Platforms/iOS/iOSViewController.swift`
- `GameEngine_Ver_1/GameApp/Runtime/CubeDemoScene.swift`
- `GameEngine_Ver_1/GameApp/Runtime/Nier2BScene.swift`
- `GameEngine_Ver_1/GameApp/Runtime/Scenes/MenuScene.swift`
- `GameEngine_Ver_1/GameApp/Simulation/World/CameraStore.swift`

## 核心改动 1：Game host 从 `EngineRuntime` 收口为 `GameEngine`

### 修改前

```swift
// 文件路径: GameEngine_Ver_1/GameApp/Runtime/EngineRuntime.swift
// 类型: EngineRuntime
// 函数: init(...) / tickRenderFrame() / onFocusLost()
// 作用: 旧的 Game host，内部持有 game: GameInstance，并在 tickRenderFrame() 中推进具体游戏实例
final class EngineRuntime {
    // ... 省略与本次命名无关的成员 ...
    private let game: GameInstance

    init(
        mtkView: MTKView,
        viewportPolicy: ViewportSystem.ViewportPolicy,
        inputSamplingMode: InputSystem.InputSamplingMode = .frameSampled,
        game: GameInstance,
        makePresentationFeed: PresentationFeedFactory,
        makePresentationControl: PresentationControlFactory
    ) {
        // ... 省略宿主初始化细节 ...
        self.game = game
    }

    func tickRenderFrame() {
        // ... 省略 hostCtx 组装逻辑 ...
        let frame = game.tickFrame(ctx: hostCtx)
        renderer.drawFrame(frame: frame)
    }

    func onFocusLost() {
        input.resetAll()
        game.onFocusLost()
    }
}
```

### 修改后

```swift
// 文件路径: GameEngine_Ver_1/GameApp/Engine/GameEngine.swift
// 类型: GameEngine
// 函数: init(...) / tickRenderFrame() / onFocusLost()
// 作用: 改名后的 Game host，内部依赖切换为 runtime: GameRuntime，保留原有 host 驱动职责
final class GameEngine {
    // ... 省略与本次命名无关的成员 ...
    private let runtime: GameRuntime

    init(
        mtkView: MTKView,
        viewportPolicy: ViewportSystem.ViewportPolicy,
        inputSamplingMode: InputSystem.InputSamplingMode = .frameSampled,
        runtime: GameRuntime,
        makePresentationFeed: PresentationFeedFactory,
        makePresentationControl: PresentationControlFactory
    ) {
        // ... 省略宿主初始化细节 ...
        self.runtime = runtime
    }

    func tickRenderFrame() {
        // ... 省略 hostCtx 组装逻辑 ...
        let frame = runtime.tickFrame(ctx: hostCtx)
        renderer.drawFrame(frame: frame)
    }

    func onFocusLost() {
        input.resetAll()
        runtime.onFocusLost()
    }
}
```

本质变化：

- 类型名从 `EngineRuntime` 收口为 `GameEngine`。
- 宿主侧持有对象从 `game: GameInstance` 改为 `runtime: GameRuntime`。
- 主职责未变，仍然是 Input / Presentation / Viewport / Assets / Renderer 的宿主装配者。

## 核心改动 2：游戏根协议从 `GameInstance` 收口为 `GameRuntime`

### 修改前

```swift
// 文件路径: GameEngine_Ver_1/GameApp/Runtime/GameInstance.swift
// 类型: GameInstance
// 函数: tickFrame(ctx:) / onFocusLost()
// 作用: 旧的游戏根协议，文档边界仍使用 EngineRuntime / GameInstance 命名
/// Boundary:
/// - Host (`EngineRuntime`) owns platform integration, sampling and core services.
/// - Game (`GameInstance`) owns scene organization (SceneStack), routing, and per-frame gameplay decisions.
protocol GameInstance: AnyObject {
    func tickFrame(ctx: GameHostFrameContext) -> RenderFrame
    func onFocusLost()
}
```

### 修改后

```swift
// 文件路径: GameEngine_Ver_1/GameApp/Runtime/GameRuntime.swift
// 类型: GameRuntime
// 函数: tickFrame(ctx:) / onFocusLost()
// 作用: 改名后的游戏根协议，文档边界同步为 GameEngine / GameRuntime
/// Boundary:
/// - Host (`GameEngine`) owns platform integration, sampling and core services.
/// - Game (`GameRuntime`) owns scene organization (SceneStack), routing, and per-frame gameplay decisions.
protocol GameRuntime: AnyObject {
    func tickFrame(ctx: GameHostFrameContext) -> RenderFrame
    func onFocusLost()
}
```

本质变化：

- 协议名完成收口。
- 协议注释里的 host/runtime 边界一起改正，避免后续继续把“engine”和“runtime”混写。

## 核心改动 3：具体游戏根实现与 SceneStack runtime 收口

### 修改前

```swift
// 文件路径: GameEngine_Ver_1/GameApp/Runtime/Nier2BGameInstance.swift
// 类型: Nier2BGameInstance
// 函数: init() / tickFrame(ctx:)
// 作用: 旧的具体游戏根实现，内部依赖 SceneStackGameInstance
final class Nier2BGameInstance: GameInstance {
    private let impl: SceneStackGameInstance

    init() {
        let mainWorldScene = Nier2BScene()
        // ... 省略 sceneEntries ...
        self.impl = SceneStackGameInstance(rootScene: mainWorldScene, sceneEntries: entries)
    }

    func tickFrame(ctx: GameHostFrameContext) -> RenderFrame {
        // ... 省略 debug heartbeat ...
        return impl.tickFrame(ctx: ctx)
    }
}
```

### 修改后

```swift
// 文件路径: GameEngine_Ver_1/GameApp/Runtime/Nier2BGameRuntime.swift
// 类型: Nier2BGameRuntime
// 函数: init() / tickFrame(ctx:)
// 作用: 改名后的具体游戏根实现，内部依赖 SceneStackGameRuntime
final class Nier2BGameRuntime: GameRuntime {
    private let impl: SceneStackGameRuntime

    init() {
        let mainWorldScene = Nier2BScene()
        // ... 省略 sceneEntries ...
        self.impl = SceneStackGameRuntime(rootScene: mainWorldScene, sceneEntries: entries)
    }

    func tickFrame(ctx: GameHostFrameContext) -> RenderFrame {
        // ... 省略 debug heartbeat ...
        return impl.tickFrame(ctx: ctx)
    }
}
```

### SceneStack 层的同步改名

```swift
// 文件路径: GameEngine_Ver_1/GameApp/Runtime/SceneStackGameRuntime.swift
// 类型: SceneStackGameRuntime
// 函数: tickFrame(ctx:) / onFocusLost()
// 作用: SceneStack 编排层从 *Instance 统一改为 *Runtime，并同步修正文档注释
/// Default GameRuntime implementation based on SceneStack.
///
/// Responsibilities migrated from GameEngine:
final class SceneStackGameRuntime: GameRuntime {
    // ... 省略具体 SceneStack 编排逻辑 ...
}
```

本质变化：

- `Nier2BGameInstance` -> `Nier2BGameRuntime`
- `SceneStackGameInstance` -> `SceneStackGameRuntime`
- 运行时主链统一成 `GameRuntime -> SceneStackGameRuntime -> GameScene`

## 核心改动 4：Shell 适配器从 `EngineRuntimeShellEngine` 收口为 `GameShellEngine`

### 修改前

```swift
// 文件路径: GameEngine_Ver_1/MainShell/EngineRuntimeShellEngine.swift
// 类型: EngineRuntimeShellEngine
// 函数: init(...) / tickRenderFrame() / requestOrientationLock(...)
// 作用: 旧的 Shell adapter，包装 EngineRuntime，并接收 game: GameInstance
final class EngineRuntimeShellEngine: ShellEngine {
    private let runtime: EngineRuntime

    init(
        mtkView: MTKView,
        viewportPolicy: ViewportSystem.ViewportPolicy,
        inputSamplingMode: InputSystem.InputSamplingMode = .frameSampled,
        game: GameInstance
    ) {
        let rt = EngineRuntime(
            mtkView: mtkView,
            viewportPolicy: viewportPolicy,
            inputSamplingMode: inputSamplingMode,
            game: game,
            makePresentationFeed: { store, events in /* ... */ },
            makePresentationControl: { _events in /* ... */ }
        )
        self.runtime = rt
    }
}
```

### 修改后

```swift
// 文件路径: GameEngine_Ver_1/MainShell/GameShellEngine.swift
// 类型: GameShellEngine
// 函数: init(...) / tickRenderFrame() / requestOrientationLock(...)
// 作用: 改名后的 Shell adapter，包装 GameEngine，并接收 runtime: GameRuntime
final class GameShellEngine: ShellEngine {
    private let engine: GameEngine

    init(
        mtkView: MTKView,
        viewportPolicy: ViewportSystem.ViewportPolicy,
        inputSamplingMode: InputSystem.InputSamplingMode = .frameSampled,
        runtime: GameRuntime
    ) {
        let eng = GameEngine(
            mtkView: mtkView,
            viewportPolicy: viewportPolicy,
            inputSamplingMode: inputSamplingMode,
            runtime: runtime,
            makePresentationFeed: { store, events in /* ... */ },
            makePresentationControl: { _events in /* ... */ }
        )
        self.engine = eng
    }
}
```

本质变化：

- 适配器类名收口为 `GameShellEngine`。
- 内部被包装对象从 `EngineRuntime` 改为 `GameEngine`。
- 外部输入参数从 `game: GameInstance` 改为 `runtime: GameRuntime`。

## 核心改动 5：入口装配点同步切到新命名

### 修改前

```swift
// 文件路径: GameEngine_Ver_1/MainShell/Platforms/macOS/MainShellViewController_macOS.swift
// 类型: MainShellViewController_macOS
// 函数: ensureGameEngine()
// 作用: 旧的 MainShell Game 装配点，创建 EngineRuntimeShellEngine(game: Nier2BGameInstance())
private var gameEngine: EngineRuntimeShellEngine?

private func ensureGameEngine() -> EngineRuntimeShellEngine? {
    if let existing = gameEngine { return existing }
    let eng = EngineRuntimeShellEngine(
        mtkView: mtkView,
        viewportPolicy: .singleFullScreen(.fitNoCrop),
        game: Nier2BGameInstance()
    )
    gameEngine = eng
    return eng
}
```

### 修改后

```swift
// 文件路径: GameEngine_Ver_1/MainShell/Platforms/macOS/MainShellViewController_macOS.swift
// 类型: MainShellViewController_macOS
// 函数: ensureGameEngine()
// 作用: 改名后的 MainShell Game 装配点，创建 GameShellEngine(runtime: Nier2BGameRuntime())
private var gameEngine: GameShellEngine?

private func ensureGameEngine() -> GameShellEngine? {
    if let existing = gameEngine { return existing }
    let eng = GameShellEngine(
        mtkView: mtkView,
        viewportPolicy: .singleFullScreen(.fitNoCrop),
        runtime: Nier2BGameRuntime()
    )
    gameEngine = eng
    return eng
}
```

这一类入口同步修改的文件包括：

- `GameEngine_Ver_1/MainShell/Platforms/macOS/MainShellViewController_macOS.swift`
- `GameEngine_Ver_1/MainShell/Platforms/iOS/MainShellViewController_iOS.swift`
- `GameEngine_Ver_1/Legacy/Platforms/macOS/macOSViewController.swift`
- `GameEngine_Ver_1/Legacy/Platforms/iOS/iOSViewController.swift`

本质变化：

- 外层装配语义改成 “创建 Game shell engine，再注入具体 Game runtime”。
- `MainShell` 和 `Legacy` 两套入口都同步到新命名，避免编译时出现一新一旧。

## 核心改动 6：`EngineLoop` 的桥接对象从 `EngineRuntime` 改为 `GameEngine`

### 修改前

```swift
// 文件路径: GameEngine_Ver_1/GameApp/Runtime/EngineLoop.swift
// 类型: EngineLoop
// 函数: convenience init(runtime:) / extension EngineRuntime: EngineLoopDriver
// 作用: 旧桥接写法仍直接面向 EngineRuntime
final class EngineLoop: NSObject, MTKViewDelegate {
    convenience init(runtime: EngineRuntime) {
        self.init(driver: runtime)
    }
}

extension EngineRuntime: EngineLoopDriver {
    func engineLoopDraw(in view: MTKView) { tickRenderFrame() }
    func engineLoop(_ view: MTKView, drawableSizeWillChange size: CGSize) { refreshPresentationSample() }
}
```

### 修改后

```swift
// 文件路径: GameEngine_Ver_1/GameApp/Runtime/EngineLoop.swift
// 类型: EngineLoop
// 函数: convenience init(engine:) / extension GameEngine: EngineLoopDriver
// 作用: 改为直接面向 GameEngine，保持 draw / resize 回调职责不变
final class EngineLoop: NSObject, MTKViewDelegate {
    convenience init(engine: GameEngine) {
        self.init(driver: engine)
    }
}

extension GameEngine: EngineLoopDriver {
    func engineLoopDraw(in view: MTKView) { tickRenderFrame() }
    func engineLoop(_ view: MTKView, drawableSizeWillChange size: CGSize) { refreshPresentationSample() }
}
```

## 核心改动 7：Editor stub runtime 同步改名

### 修改前

```swift
// 文件路径: GameEngine_Ver_1/MainShell/EditorStubGameInstance.swift
// 类型: EditorStubGameInstance
// 函数: init() / tickFrame(ctx:)
// 作用: 旧的 Editor stub runtime，内部仍使用 *GameInstance / *SceneStackGameInstance 命名
final class EditorStubGameInstance: GameInstance {
    private let impl: SceneStackGameInstance
    // ... 省略初始化 ...
}
```

### 修改后

```swift
// 文件路径: GameEngine_Ver_1/MainShell/EditorStubGameRuntime.swift
// 类型: EditorStubGameRuntime
// 函数: init() / tickFrame(ctx:)
// 作用: 改名后的 Editor stub runtime，内部同步切到 GameRuntime / SceneStackGameRuntime
final class EditorStubGameRuntime: GameRuntime {
    private let impl: SceneStackGameRuntime
    // ... 省略初始化 ...
}
```

## 注释层同步修改

这次除了类型与文件改名，还同步修正了仍引用旧名的注释，避免后续阅读时继续被旧边界误导。

- `GameEngine_Ver_1/GameApp/Runtime/CubeDemoScene.swift`
- `GameEngine_Ver_1/GameApp/Runtime/Nier2BScene.swift`
- `GameEngine_Ver_1/GameApp/Runtime/Scenes/MenuScene.swift`
- `GameEngine_Ver_1/GameApp/Simulation/World/CameraStore.swift`

代表性示例：

```swift
// 文件路径: GameEngine_Ver_1/GameApp/Runtime/Nier2BScene.swift
// 类型: Nier2BScene
// 成员: menuPreviewFocusWorld / wantsPointerLockedToCenter
// 作用: 仅同步注释里的宿主命名，行为未改
/// Used by `GameEngine` to build orthographic 3-view cameras in a menu page.
var menuPreviewFocusWorld: SIMD3<Float> { objectPosition }

/// Used by `GameEngine` to request platform pointer capture in Fly mode.
var wantsPointerLockedToCenter: Bool {
    world.cameras.pointerCaptureWantsLockedCenter[cameraEntity] ?? (cameraMode == .fly || cameraMode == .thirdPerson)
}
```

## 本次没有做的事情

- 没有改 `GameScene`、`World`、`Systems` 的运行逻辑。
- 没有引入新的行为变化，只做命名与引用收口。
- 没有提交 commit。

## 验证结果

### 1. 旧标识在 `*.swift` 中已清零

本次确认过以下旧标识在 `GameEngine_Ver_1/**/*.swift` 中已无残留：

- `EngineRuntime`
- `GameInstance`
- `SceneStackGameInstance`
- `Nier2BGameInstance`
- `EngineRuntimeShellEngine`

### 2. macOS 构建验证通过

```bash
# 来源: build verification
# Command: xcodebuild -scheme "GameEngine_Ver_1" -sdk macosx -destination 'platform=macOS' build CODE_SIGNING_ALLOWED=NO
# Result: BUILD SUCCEEDED
```

## 结论

这次实际完成的是一轮 **GameApp host/runtime 命名收口**：

- Game host 统一为 `GameEngine`
- Game 根运行时统一为 `GameRuntime`
- SceneStack 编排层统一为 `SceneStackGameRuntime`
- MainShell/Legacy 入口统一改为创建 `GameShellEngine(runtime: Nier2BGameRuntime())`

当前工作区已经处于“**代码命名与文件路径一致**、**引用点收口**、**macOS 可构建**”的状态，但仍然是 **未提交** 状态。
