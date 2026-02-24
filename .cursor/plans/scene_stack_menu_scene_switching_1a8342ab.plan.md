---
name: scene_stack_menu_scene_switching
overview: 按方案B实现 SceneStack：主世界（Nier2BScene）作为栈底 Scene，菜单本身也作为 Scene push/pop；通过菜单切换/叠加 Scene（含三视图Scene复用主世界内容、武器/地图占位Scene），并把“是否更新下层/是否渲染下层/是否透传输入”做成每个Scene的可配置策略。
todos: []
isProject: false
---

# SceneStack（方案B）+ MenuScene：在 Nier2B 游戏内切换/叠加 Scene

## 现状与问题（结合代码）

- `EngineRuntime` 目前硬编码单一场景：`private let demoScene = Nier2BScene()`，菜单 registry 也只注册它，因此“菜单内容/副作用”跟该 scene 绑定，`[GameEngine_Ver_1/Runtime/EngineRuntime.swift](GameEngine_Ver_1/Runtime/EngineRuntime.swift)`。
- 但工程里已经有“多个 scene 的雏形”：`CubeDemoScene` 与 `Nier2BScene` 都具备 `update(...) + render*` 输出接口形态，只是 runtime 没有统一抽象与切换机制。

## 目标

- 引入 **SceneStack（栈式场景管理）**：
  - 栈底是主世界 Scene（Nier2B 主世界）。
  - 通过菜单 push/pop 切换 Scene（例如三视图、武器 viewer、地图 viewer）。
- 菜单本身也作为一个 **MenuScene**（打开=push，关闭=pop）。
- 每个 Scene 提供 **策略参数**（可配置）：
  - **是否允许下层继续 update**（物理/动画/系统）。
  - **是否允许下层继续 render**（作为背景）。
  - **是否允许输入透传到下层**。
- 第一期范围：
  - 可用：主世界（Nier2B） + 三视图（复用主世界内容）。
  - 占位：武器 Viewer Scene + 地图 Viewer Scene（先跑通切换与返回）。

## 设计（核心数据结构）

- 新增 `GameScene` 协议（类约束），统一 `update / render / wantsPointerLockedToCenter / debugMenuSections`。
- 新增 `SceneStackPolicy`：
  - `allowsUpdateBelow` / `allowsRenderBelow` / `allowsInputBelow`（或反向命名 `blocks`* 也可）。
- 新增 `SceneStack`：
  - `push(scene:)` / `pop()` / `popToRoot()`。
  - 每帧计算：
    - **updateSet**：从栈顶向下收集，直到遇到不允许 updateBelow 的 scene；执行顺序 bottom→top。
    - **renderSet**：从栈顶向下收集，直到遇到不允许 renderBelow 的 scene；渲染顺序 bottom→top。
    - **inputRouting**：栈顶拿 rawInput；若栈顶不允许 inputBelow，则向下传递“清空后的 InputSnapshot”。

```mermaid
flowchart TD
  engineRuntime["EngineRuntime.tickRenderFrame()<br/>驱动: 输入/更新/渲染"] --> sceneStack["SceneStack<br/>栈式场景管理"]
  sceneStack --> updateSet["updateSet<br/>bottom→top"]
  sceneStack --> renderSet["renderSet<br/>bottom→top"]
  renderSet --> renderFrame["RenderFrame<br/>main+extraPasses+ui"]
  renderFrame --> renderer["Renderer.drawFrame()"]
```



## 关键改造点（文件级）

### 1) 抽象 Scene 接口

- **新增**：`GameEngine_Ver_1/Runtime/Scenes/GameScene.swift`
  - `protocol GameScene: AnyObject, DebugMenuSectionProviding`（或让菜单 provider 另行可选）。
  - 必要接口建议包含：
    - `var sceneId: String { get }`
    - `var sceneTitle: String { get }`
    - `var policy: SceneStackPolicy { get }`
    - `var wantsPointerLockedToCenter: Bool { get }`
    - `func update(input: InputSystem.InputSnapshot, viewportRectPxTopLeft: CGRect)`
    - `func buildRenderFrame(windowSizePx:safeArea:viewportLayout:uiFrame:) -> RenderFrame`（或输出 render components，让 runtime 组装）
    - `func onMenuVisibilityChanged(isVisible: Bool, rawPressedKeys: Set<InputSystem.KeyCode>)`（用于你现有的“关闭菜单时同步 prevPressedKeys”语义）

### 2) 实现 SceneStack

- **新增**：`GameEngine_Ver_1/Runtime/Scenes/SceneStack.swift`
  - 保存 `[GameScene]`。
  - 提供 `topScene`、`topNonMenuScene`（便于菜单显示“当前场景/返回/切换目标”）。
  - 提供 `computeUpdateScenes()` / `computeRenderScenes()` / `routeInput(...)`。

### 3) 菜单纳入栈：MenuScene

- **新增**：`GameEngine_Ver_1/Runtime/Scenes/MenuScene.swift`
  - 内部持有 `ImmediateUI` 所需的菜单状态：`DebugMenuState`（导航栈）。
  - 作为 overlay scene：默认策略
    - `allowsRenderBelow = true`（显示背景）
    - `allowsUpdateBelow = true`（背景继续动，可后续在菜单里切换成暂停）
    - `allowsInputBelow = false`（避免穿透）
  - 菜单内容来源：
    - **全局 section**：`场景 / Scenes`（push 三视图/武器/地图，占位）+ `返回 / Back(pop)` + `回主世界(popToRoot)`。
    - **下层当前游戏 scene section**：把 `topNonMenuScene.debugMenuSections()` 合并进菜单（保持你现在的 debug toggles 体验）。
  - 关闭菜单时：调用新露出的 topNonMenuScene 的 `onMenuVisibilityChanged(isVisible: false, rawPressedKeys: rawInput.pressedKeys)`，保持你现有“防边沿触发”语义。

### 4) 主世界 Scene：复用现有 Nier2BScene

- **改造方式**：优先不大改 `Nier2BScene` 内部实现（world/相机/系统都在），通过 extension 或轻量 wrapper 让它实现 `GameScene`。
  - 文件：`[GameEngine_Ver_1/Runtime/Nier2BScene.swift](GameEngine_Ver_1/Runtime/Nier2BScene.swift)`
  - 将已有：`update(...) / wantsPointerLockedToCenter / renderCamera / renderLighting / renderItems / renderDebugLineBatches / onMenuVisibilityChanged(...) / debugMenuSections()` 直接映射到 `GameScene`。

### 5) 三视图 Scene：作为独立 Scene push 到栈顶（复用主世界内容）

- **新增**：`GameEngine_Ver_1/Runtime/Scenes/Nier2BThreeViewScene.swift`
  - 构造时持有对“主世界 scene”的引用（或抽象为 `ThreeViewPreviewProviding` 协议，提供 `focus/items/lighting`）。
  - 通过你已实现的 `RenderFrame.extraPasses` + `OrthographicLens` 生成三视图 pass。
  - 策略可配置（你要求可选）：默认
    - `allowsUpdateBelow = true`
    - `allowsRenderBelow = true`（如果你希望三视图叠加在主世界之上；若希望三视图独占，可设 false）
    - `allowsInputBelow = false`

### 6) 武器/地图占位 Scene

- **新增**：`WeaponViewerScene.swift`、`MapViewerScene.swift`
  - 第一版作为占位：
    - 3D：可先为空（只靠 clearColor 背景 + UI 提示）或复用一个简单 mesh。
    - 菜单 section：提供 `返回 / Back` 动作（pop）。

### 7) EngineRuntime 绑定 SceneStack

- **修改**：`[GameEngine_Ver_1/Runtime/EngineRuntime.swift](GameEngine_Ver_1/Runtime/EngineRuntime.swift)`
  - 替换 `demoScene` 为 `sceneStack`：init 时 push 主世界 scene。
  - ESC/左上角按钮：不再 toggle `debugMenuState`，而是 push/pop `MenuScene`。
  - 每帧：
    - `rawInput = input.current`
    - `updateSet` 逐个 update（bottom→top）
    - 只让栈顶（通常是 MenuScene）构建 UI（ImmediateUI begin/endFrame 仍由 runtime 驱动，scene 只负责填控件）。
    - `renderSet` 逐个产出 RenderFrame contribution，合成一个 `RenderFrame` 交给 Renderer：
      - 底层 scene 作为 main（`camera/lighting/items/debugLines`）
      - 上层 scene 的 3D 作为 `extraPasses`（必要时为每个 viewport 复制 pass rect）
      - UI 取栈顶 scene 的 `uiFrame`
    - pointer capture：依据栈顶 scene + menu + optionDown 统一决策。

## 验证

- `swiftc -typecheck -sdk "$(xcrun --sdk macosx --show-sdk-path)" GameEngine_Ver_1/**/*.swift`
- 运行手测：
  - 打开菜单 push MenuScene / 关闭 pop。
  - 菜单中切换到三视图/武器/地图（占位）并能 Back 回主世界。
  - 验证“下层 render/update 策略”开关是否按 scene policy 生效（背景动/不动、显示/不显示）。

## 实施 TODO

- 定义 `GameScene` + `SceneStackPolicy` + `SceneStack`
- 实现 `MenuScene`（SceneSwitcher section + 合并下层 scene sections）
- 让 `Nier2BScene` 接入 `GameScene`
- 新增 `Nier2BThreeViewScene`（复用主世界内容）
- 新增 `WeaponViewerScene`/`MapViewerScene` 占位
- 改造 `EngineRuntime` 使用 SceneStack
- typecheck + 手测

