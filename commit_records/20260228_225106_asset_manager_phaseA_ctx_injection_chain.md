20260228_225106

## 目标

实现方案C PhaseA：把 `AssetManager` 通过宿主上下文链路贯通，做到：

- `EngineRuntime` 创建并持有的 `assets: AssetManager`
- 每帧通过 `GameHostFrameContext` 下发给 `GameInstance`
- 再由 `SceneStackGameInstance` 传入 `SceneOverlayUIContext`
- 最终让 `MenuScene.BuildContext` 在 UI 构建时也能拿到 `assets`

这样后续 PhaseB/PhaseC 才能在“系统/场景/菜单 UI”三条路径上统一使用集中式资产系统，而不是再去读 `Bundle.main` 或依赖 static cache。

## 修改前

- `GameHostFrameContext` 不包含 `assets`，导致系统层（例如 World/Systems）只能走各自 loader 或 static cache。
- `SceneOverlayUIContext` 与 `MenuScene.BuildContext` 也无法访问资产系统，菜单里无法做后续的缓存统计面板（PhaseD）。

## 修改后（关键改动）

### 1) `GameHostFrameContext` 增加 `assets: AssetManager`

```swift
// GameEngine_Ver_1/Runtime/GameInstance.swift
// struct GameHostFrameContext
// 功能：宿主每帧下发资产系统入口（Scheme C）
struct GameHostFrameContext {
    let display: PresentationSystem.DisplayState
    let viewportLayout: ViewportSystem.ViewportLayout
    let rawInput: InputSystem.InputSnapshot

    /// Centralized asset system (Scheme C).
    let assets: AssetManager

    let ui: ImmediateUI
    let fontAtlas: CoreTextFontAtlas
    // ...
}
```

### 2) `EngineRuntime` 构造 `GameHostFrameContext` 时注入 `assets`

```swift
// GameEngine_Ver_1/Runtime/EngineRuntime.swift
// func tickRenderFrame()
// 功能：将 EngineRuntime 持有的 assets 注入到每帧 hostCtx
let hostCtx = GameHostFrameContext(
    display: display,
    viewportLayout: viewports.layout,
    rawInput: rawInput,
    assets: assets,
    ui: ui,
    fontAtlas: uiFontAtlas,
    requestOrientationLock: { /* ... */ },
    requestPointerCapture: { /* ... */ },
    requestPick: { /* ... */ },
    takeLatestPickResults: { /* ... */ }
)
```

### 3) `SceneOverlayUIContext` 增加 `assets: AssetManager`

```swift
// GameEngine_Ver_1/Runtime/Scenes/GameScene.swift
// struct SceneOverlayUIContext
// 功能：让 overlay UI 构建链路能访问资产系统（PhaseD 统计面板/PhaseC 消费者迁移用）
struct SceneOverlayUIContext {
    let ui: ImmediateUI
    let fontAtlas: CoreTextFontAtlas
    /// Centralized asset system (Scheme C).
    let assets: AssetManager
    // ...
}
```

### 4) `SceneStackGameInstance` 构造 `SceneOverlayUIContext` 时透传 `ctx.assets`

```swift
// GameEngine_Ver_1/Runtime/SceneStackGameInstance.swift
// func tickFrame(ctx: GameHostFrameContext) -> RenderFrame
// 功能：把 hostCtx.assets 传到 overlay ctx（供 top scene 的 buildOverlayUI 使用）
SceneOverlayUIContext(
    ui: ctx.ui,
    fontAtlas: ctx.fontAtlas,
    assets: ctx.assets,
    display: display,
    windowSizePx: windowSizePx,
    mainViewportRectPxTopLeft: mainViewportRectPx,
    rawInput: rawInput,
    currentScene: self.sceneStack.topNonMenu,
    sceneStackDepth: self.sceneStack.scenes.count,
    sceneEntries: self.sceneEntries,
    enqueue: { /* ... */ },
    requestOrientationLock: ctx.requestOrientationLock
)
```

### 5) `MenuScene.BuildContext` 增加 `assets`，并从 `SceneOverlayUIContext` 传入

```swift
// GameEngine_Ver_1/Runtime/Scenes/MenuScene.swift
// struct BuildContext + func buildOverlayUI(ctx:)
// 功能：菜单 UI 构建路径拿到 assets（PhaseD 要在菜单里显示 stats）
func buildOverlayUI(ctx: SceneOverlayUIContext) -> RenderUIDrawList? {
    buildUI(ui: ctx.ui, ctx: BuildContext(
        display: ctx.display,
        windowSizePx: ctx.windowSizePx,
        rawPressedKeys: ctx.rawInput.pressedKeys,
        assets: ctx.assets,
        currentScene: ctx.currentScene,
        sceneStackDepth: ctx.sceneStackDepth,
        entries: ctx.sceneEntries,
        enqueue: ctx.enqueue,
        requestOrientationLock: ctx.requestOrientationLock
    ))
    return nil
}

struct BuildContext {
    let display: PresentationSystem.DisplayState
    let windowSizePx: CGSize
    let rawPressedKeys: Set<InputSystem.KeyCode>

    /// Centralized asset system (Scheme C).
    let assets: AssetManager

    let currentScene: GameScene
    let sceneStackDepth: Int
    let entries: [SceneSwitchEntry]
    // ...
}
```

## 文件清单

- 修改：`GameEngine_Ver_1/Runtime/GameInstance.swift`
- 修改：`GameEngine_Ver_1/Runtime/EngineRuntime.swift`
- 修改：`GameEngine_Ver_1/Runtime/SceneStackGameInstance.swift`
- 修改：`GameEngine_Ver_1/Runtime/Scenes/GameScene.swift`
- 修改：`GameEngine_Ver_1/Runtime/Scenes/MenuScene.swift`

