---
name: GameInstance_游戏根重构
overview: 引入 GameInstance 作为“游戏根”，由其持有 SceneStack 与菜单/场景路由；EngineRuntime 退化为平台驱动与渲染宿主（采样 Presentation/Input、提供 UI/字体/平台请求端口、调用 GameInstance 产出 RenderFrame 并交给 Renderer）。
todos:
  - id: define-gameinstance
    content: 新增 `GameInstance` 协议与 `GameHostFrameContext`（宿主->游戏的每帧上下文）
    status: pending
  - id: sceneStack-gameinstance
    content: 实现 `SceneStackGameInstance`：迁移 EngineRuntime 内 SceneStack/菜单/overlay 合并/输入过滤/渲染选择逻辑
    status: pending
  - id: nier2b-gameinstance
    content: 实现 `Nier2BGameInstance`：提供 root `Nier2BScene` 与 `SceneSwitchEntry` 列表
    status: pending
  - id: hostify-engineruntime
    content: 重构 `EngineRuntime` 为宿主：注入 `GameInstance`，每帧调用 `game.tickFrame` 并绘制 RenderFrame
    status: pending
  - id: update-platform-wiring
    content: 更新 iOS/macOS ViewController：创建并注入 `Nier2BGameInstance`
    status: pending
  - id: verify-behavior
    content: 编译与运行回归：启动/菜单/场景切换/虚拟按键/指针捕获
    status: pending
isProject: false
---

# 引入 GameInstance（游戏根）并让其持有 SceneStack

## 目标

- **把“游戏组织/路由/菜单/SceneStack 驱动”从 `EngineRuntime` 中抽离**，形成明确的“游戏根”对象：`GameInstance`。
- `**EngineRuntime` 只保留宿主职责**：
  - 每帧：`EventBus.drain()`、`Presentation.flushControlCommands()`、`InputSystem.commitFrame()`
  - 统一设置 UI 缩放/字体图集尺寸
  - 调用 `game.tickFrame(...)` 得到 `RenderFrame`
  - `Renderer.drawFrame(frame:)`
- **保持现有行为不变**（菜单 HUD 按钮/ESC、SceneStackPolicy 输入阻断、overlay 合并、iOS 虚拟按键注入、菜单开关通知等）

## 目标架构（分层）

```mermaid
flowchart TD
  Platform["平台<br/>iOS/macOS ViewController + MTKView"] --> EngineRuntimeHost["EngineRuntime<br/>宿主: 采样+驱动+渲染"]
  EngineRuntimeHost --> GameInstance["GameInstance<br/>游戏根: SceneStack+路由+菜单"]
  GameInstance --> SceneStack["SceneStack<br/>容器: update/render/input 穿透"]
  SceneStack --> GameScene["GameScene<br/>Nier2BScene/MenuScene/Viewer..."]
  GameScene --> RenderFrame["RenderFrame<br/>渲染契约"]
  RenderFrame --> Renderer["Renderer<br/>Metal 绘制"]
```



## 新增/调整的核心接口

### 1) `GameInstance` 协议（游戏根接口）

新增文件：`[GameEngine_Ver_1/Runtime/GameInstance.swift](GameEngine_Ver_1/Runtime/GameInstance.swift)`

建议接口（示意）：

```swift
// GameEngine_Ver_1/Runtime/GameInstance.swift
protocol GameInstance: AnyObject {
    func tickFrame(ctx: GameHostFrameContext) -> RenderFrame
    func onFocusLost()
}

struct GameHostFrameContext {
    let display: PresentationSystem.DisplayState
    let viewportLayout: ViewportSystem.ViewportLayout
    let rawInput: InputSystem.InputSnapshot

    let ui: ImmediateUI
    let fontAtlas: CoreTextFontAtlas

    // 宿主提供的“平台请求端口”（立即生效）
    let requestOrientationLock: (PresentationSystem.OrientationLock) -> Void
    let requestPointerCapture: (PresentationSystem.PointerCaptureMode) -> Void
}
```

要点：

- `GameInstance` **持有 SceneStack/MenuScene/场景路由**，所以 `tickFrame` 会负责：
  - UI overlay 构建与合并（ImmediateUI + scene overlay + virtual controls）
  - SceneStack 更新/渲染选择
  - 菜单显示/隐藏、HUD 按钮、macOS ESC toggle
  - iOS 虚拟按键注入与触摸消费
  - 指针捕获策略（通过 `requestPointerCapture`）

### 2) `SceneStackGameInstance`（通用实现：复用现有 SceneStack 模型）

新增文件：`[GameEngine_Ver_1/Runtime/SceneStackGameInstance.swift](GameEngine_Ver_1/Runtime/SceneStackGameInstance.swift)`

职责：

- 把当前 `[GameEngine_Ver_1/Runtime/EngineRuntime.swift](GameEngine_Ver_1/Runtime/EngineRuntime.swift)` 中“SceneStack + 菜单 + overlay 合并 + 输入过滤 + 渲染选择 + applyPendingActions”的整段逻辑，迁移为一个可复用的默认实现。

构造参数建议：

- `rootScene: GameScene`
- `sceneEntries: [SceneSwitchEntry]`（或闭包 `() -> [SceneSwitchEntry]`，便于动态解锁/刷新）
- `menuScene: MenuScene = MenuScene()`（默认即可）

内部持有状态（从 EngineRuntime 迁移）：

- `sceneStack: SceneStack`
- `menuScene: MenuScene`
- `sceneEntries`
- macOS：`prevPressedKeys`（ESC 边沿检测）
- iOS：`virtualControls: VirtualControlsSystem`（以及其 reset 状态）

关键：**严格复刻现有语义**

- 菜单打开/关闭需要“立即 applyPendingActions”以便同帧阻断下层输入（HUD 按钮/ESC 行为一致）。
- `onMenuVisibilityChanged(...)` 的通知目标要保留当前修复后的逻辑（关闭菜单时通知“原本在菜单下方的 scene”）。

### 3) `Nier2BGameInstance`（当前 app 的具体游戏根）

新增文件：`[GameEngine_Ver_1/Runtime/Nier2BGameInstance.swift](GameEngine_Ver_1/Runtime/Nier2BGameInstance.swift)`

职责：

- 只负责“**提供 root scene + scene entries**”，把具体内容从 `EngineRuntime` 抽走。

内容迁移点（来自 `EngineRuntime.menuSceneEntries`）：

- root：`Nier2BScene()`
- entries：
  - `Nier2BThreeViewScene(mainWorld: root)`
  - `Nier2BSkeletonViewerScene()`
  - `PlaceholderViewerScene(...)` 等

实现方式（推荐）：

- `final class Nier2BGameInstance: SceneStackGameInstance { init() { ... } }`
  - 在 `init` 中创建 `let main = Nier2BScene()`
  - 组 `entries`（闭包 capture `main`）
  - `super.init(rootScene: main, sceneEntries: entries)`

## 需要改动的现有文件

### A) 宿主化 `EngineRuntime`

修改文件：`[GameEngine_Ver_1/Runtime/EngineRuntime.swift](GameEngine_Ver_1/Runtime/EngineRuntime.swift)`

改动要点：

- **新增依赖**：`private let game: GameInstance`
- **删除/迁移**：
  - `mainWorldScene`、`menuScene`、`sceneStack`、`menuSceneEntries`
  - HUD 菜单按钮逻辑、macOS ESC toggle 逻辑
  - iOS `virtualControls` 与注入逻辑
  - SceneStack 更新/渲染选择、applyPendingActions、menu 可见性通知
- `tickRenderFrame()` 调整为：
  - 仍保留：`events.drain()`、`presentation.flushControlCommands()`、`input.commitFrame()`
  - 仍保留：按 `display.scale` 设置 `ui.style` 与 `uiFontAtlas.setFontSizePxIfNeeded(...)`
  - 构造 `GameHostFrameContext`（把 `requestOrientationLock` / `requestPointerCapture` 用闭包封装成“立即生效”）
  - `let frame = game.tickFrame(ctx: hostCtx)`
  - `renderer.drawFrame(frame: frame)`
- `onFocusLost()`：
  - 仍保留 `input.resetAll()` + release pointer capture
  - **新增**：`game.onFocusLost()`（让 GameInstance 清理虚拟按键/菜单输入边沿等状态）

### B) 平台层创建并注入 GameInstance

#### iOS

修改：`[GameEngine_Ver_1/Platforms/iOS/iOSViewController.swift](GameEngine_Ver_1/Platforms/iOS/iOSViewController.swift)`

- 创建 `let game = Nier2BGameInstance()`
- 初始化 `EngineRuntime(..., game: game, ...)`

#### macOS

修改：`[GameEngine_Ver_1/Platforms/macOS/macOSViewController.swift](GameEngine_Ver_1/Platforms/macOS/macOSViewController.swift)`

- 同上：创建并注入 `Nier2BGameInstance()`

## 迁移顺序（确保每一步都能编译）

- 新增 `GameInstance` + `GameHostFrameContext`
- 新增 `SceneStackGameInstance`（先在内部临时复制 `EngineRuntime.tickRenderFrame` 中与 SceneStack 相关的逻辑，保证能独立产出 `RenderFrame`）
- 新增 `Nier2BGameInstance`（提供 root + entries）
- 改造 `EngineRuntime`：新增 `game`，把 `tickRenderFrame` 改为“宿主调用 game.tickFrame”
- 更新 iOS/macOS ViewController 构造 `EngineRuntime` 的参数
- 删除 `EngineRuntime` 内原有 SceneStack/菜单/虚拟按键相关成员与逻辑（已迁移到 `SceneStackGameInstance`）

## 回归验证（最小但关键）

- **编译检查**：全量 `swiftc -typecheck`（确保新文件被纳入编译）
- **启动验证**：iOS/macOS 启动后仍进入 `Nier2BScene` 主世界
- **菜单验证**：
  - iOS：左上角 HUD 菜单按钮可打开/关闭
  - macOS：ESC 可打开/关闭
  - 关闭菜单后当前 scene 的输入边沿不异常（依赖 `onMenuVisibilityChanged`）
- **Scene 切换验证**：Scenes 列表仍能进入 `三视图` / `角色骨架` 等
- **iOS 虚拟按键验证**：需要时仍能注入 WASD/Space 与 look delta（并且 touch 不泄漏到下层 scene）

