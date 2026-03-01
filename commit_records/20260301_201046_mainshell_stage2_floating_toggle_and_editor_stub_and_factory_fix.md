20260301_201046_mainshell_stage2_floating_toggle_and_editor_stub_and_factory_fix

本记录用于总结两类修改：
- **阶段 2 补充实施**：在 `MTKView` 上叠加一个悬浮按钮，用于在 Game/Editor 间切换；并引入 Editor stub runtime，使切换后可以继续渲染与接收输入。
- **编译错误修复**：修复 `nil is not compatible with closure result type 'any ShellRuntime'`（factory 闭包返回类型不允许 `nil`）的问题。

时间戳来源（系统命令）：

```bash
# Command: date +%Y%m%d_%H%M%S
20260301_201046
```

---

## 一、阶段 2：悬浮开关（覆盖在 MTKView 上）+ Editor stub runtime

### 修改前（概念）
- MainShell 的根视图通常直接是 `MTKView`（`loadView { view = mtkView }`）。
- `AppCoordinator` 虽然存在，但没有 UI 触发点去调用 `switchMode(...)`。
- `editorSlot` 没有真正的 runtime，切换无法验证“双槽位 + 独立实例”。

### 修改后（如实记录）
#### 1) iOS：容器 View + MTKView + 悬浮 UIButton
文件：`GameEngine_Ver_1/MainShell/Platforms/iOS/MainShellViewController_iOS.swift`

关键变化：
- `loadView()` 不再直接 `view = mtkView`，而是创建 `root UIView`，把 `mtkView` 与 `modeButton` 作为子视图叠加；按钮固定在右上角安全区。
- `onToggleMode()` 点击按钮后调用 `AppCoordinator.switchMode(to:leavingPolicy:)` 并重新绑定当前模式的 ingress 与 presentation backends。

```swift
// File: GameEngine_Ver_1/MainShell/Platforms/iOS/MainShellViewController_iOS.swift
// Class: MainShellViewController_iOS
// Function: loadView()
// Purpose: 用容器 View 承载 MTKView，并叠加一个悬浮按钮用于模式切换（覆盖在 MTKView 上方）
override func loadView() {
    let root = UIView(frame: .zero)
    root.addSubview(mtkView)
    root.addSubview(modeButton)
    // ... constraints: mtkView full screen, modeButton top-right in safe area ...
    view = root
}

// File: GameEngine_Ver_1/MainShell/Platforms/iOS/MainShellViewController_iOS.swift
// Function: onToggleMode()
// Purpose: 点击切换 Game/Editor（当前 leavingPolicy=pause），并重绑 ingress + platform backends
@objc private func onToggleMode() {
    let next: AppMode = (coordinator.activeMode == .game) ? .editor : .game
    coordinator.switchMode(to: next, leavingPolicy: .pause)
    bindPlatformBackendsForActiveMode()
    updateModeButtonTitle()
}
```

#### 2) macOS：容器 View + MTKView + 悬浮 NSButton
文件：`GameEngine_Ver_1/MainShell/Platforms/macOS/MainShellViewController_macOS.swift`

关键变化：
- `loadView()` 改为创建 `root NSView`，把 `mtkView` 与 `modeButton` 叠加；按钮固定右上角。
- `onToggleMode()` 调用 `switchMode(...)` 并重绑 ingress + platform backends（需要 `NSWindow`）。

```swift
// File: GameEngine_Ver_1/MainShell/Platforms/macOS/MainShellViewController_macOS.swift
// Class: MainShellViewController_macOS
// Function: loadView()
// Purpose: 用容器 NSView 承载 MTKView，并叠加一个悬浮按钮用于模式切换
override func loadView() {
    let root = NSView(frame: mtkView.frame)
    root.addSubview(mtkView)
    root.addSubview(modeButton)
    // ... constraints: mtkView full, modeButton top-right ...
    view = root
}

// File: GameEngine_Ver_1/MainShell/Platforms/macOS/MainShellViewController_macOS.swift
// Function: onToggleMode()
// Purpose: 点击切换 Game/Editor，并重绑 ingress + platform backends（window 维度）
@objc private func onToggleMode() {
    let next: AppMode = (coordinator.activeMode == .game) ? .editor : .game
    coordinator.switchMode(to: next, leavingPolicy: .pause)
    if let window = view.window { bindPlatformBackendsForActiveMode(window: window) }
    updateModeButtonTitle()
}
```

#### 3) 新增 Editor stub `GameInstance`（用于 editorSlot 的“独立 runtime”验证）
文件：`GameEngine_Ver_1/MainShell/EditorStubGameInstance.swift`

目的：
- 让 Editor 模式运行一套**独立的** `EngineRuntime`（独立的 EventBus/Input/Renderer/Presentation/Assets 等），用于验证 mode switch 链路。
- 注意：这是阶段 2/3 的临时占位，不是最终 Editor 架构。

```swift
// File: GameEngine_Ver_1/MainShell/EditorStubGameInstance.swift
// Class: EditorStubGameInstance
// Function: tickFrame(ctx:)
// Purpose: 作为 Editor slot 的占位内容（目前用 skeleton viewer），用于验证切换时独立 runtime 能正常渲染
final class EditorStubGameInstance: GameInstance {
    func tickFrame(ctx: GameHostFrameContext) -> RenderFrame { impl.tickFrame(ctx: ctx) }
}
```

#### 4) 两端装配：为 coordinator 注入 editor runtime factory，并在切换时重绑 ingress/backends
iOS/macOS 的 `viewDidLoad()` 都做了同样模式：
- `coordinator = AppCoordinator(gameRuntime: gameRuntime)`
- `coordinator.makeEditorRuntime = { ... EngineRuntime(game: EditorStubGameInstance()) ... }`
- 切换到 editor 时：
  - `mtkView.ingress = editorRuntime.inputIngress`
  - 绑定 editor 的 `PresentationFeedBackend` / `PresentationControlBackend`

---

## 二、编译错误修复：factory 闭包返回类型支持 nil

### 错误现象（修改前）
编译报错（示例路径）：

```text
MainShellViewController_iOS.swift:110:42
'nil' is not compatible with closure result type 'any ShellRuntime'
```

触发原因：
- `AppCoordinator.makeEditorRuntime` 原类型是 `(() -> ShellRuntime)?`（非可选返回）。
- 但在 iOS/macOS 注入 factory 时使用了弱引用模式：

```swift
// File: GameEngine_Ver_1/MainShell/Platforms/iOS/MainShellViewController_iOS.swift
// Function: viewDidLoad()
// Purpose: 使用 weak self 注入 factory，避免 VC->runtime->backend->VC 的循环引用
coordinator.makeEditorRuntime = { [weak self] in
    guard let self else { return nil } // <-- 这里返回 nil，导致类型不匹配
    // ...
}
```

### 修复方式（修改后）
文件：`GameEngine_Ver_1/MainShell/AppCoordinator.swift`

将 factory 的类型改为“可返回可选 runtime”，使 `guard let self else { return nil }` 合法：

```swift
// File: GameEngine_Ver_1/MainShell/AppCoordinator.swift
// Class: AppCoordinator
// Function: switchMode(to:leavingPolicy:)
// Purpose: factory 返回可选，允许 weak self 的 nil early-return，避免编译错误
var makeGameRuntime: (() -> ShellRuntime?)?
var makeEditorRuntime: (() -> ShellRuntime?)?
```

并在 `switchMode(...)` 中用 `makeEditorRuntime?() ?? nil` 赋值给 slot：

```swift
// File: GameEngine_Ver_1/MainShell/AppCoordinator.swift
// Function: switchMode(to:leavingPolicy:)
// Purpose: 进入新 mode 且 slot.runtime 为空时，尝试通过 factory 创建；创建失败则保持 terminated
enteringSlot.runtime = makeEditorRuntime?() ?? nil
```

---

## 三、当前阶段的验收点（对应 plan 的阶段 2/3）
- iOS/macOS 均出现一个**覆盖在 MTKView 上方**的悬浮按钮，可在 Game/Editor 间切换。
- Editor 模式使用 `EditorStubGameInstance`，通过 `EngineRuntime` 创建为独立实例，能继续渲染并接收输入。
- 修复 factory 返回类型后，iOS/macOS 的 weak self 注入不再产生编译错误。

