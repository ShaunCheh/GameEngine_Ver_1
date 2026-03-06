---
name: macOS窗口可调尺寸_并保持字体不缩放
overview: 让 macOS 主窗口可自由调整尺寸，并在窗口 resize 后保持 UI 面板布局自适应、字体点大小不随窗口尺寸变化（只允许随 Retina backingScale 变化以保持同一 point size）。
todos:
  - id: diag-window-resize-lock
    content: 在 macOS 启动后输出一次性窗口可 resize 相关诊断（styleMask/min/max/约束），确认真正锁死原因
    status: pending
  - id: fix-window-resizable
    content: 在 AppDelegate/VC 层确保窗口 styleMask 与 minSize 配置允许 resize，并清理导致尺寸被强制回退的根因
    status: pending
  - id: ui-layout-resize
    content: 确认并修正窗口 resize 时 MTKView 与各面板的 AutoLayout 约束，使宽高随窗口变化
    status: pending
  - id: freeze-font-size
    content: 确认字体大小不与窗口尺寸绑定；若引擎内 UI 有缩放逻辑，改为仅依赖 backingScaleFactor 而非 windowLogicalSize
    status: pending
isProject: false
---

## 目标与验收标准

- **窗口可调整尺寸**：主窗口可通过拖拽边角/边框改变宽高；不再被固定在 960×540。
- **布局随窗口变化**：窗口变化后，`MTKView`/各 UI 面板尺寸随之变化（不出现内容区塌缩或留黑边是另一回事，先保证跟随窗口）。
- **字体大小不随窗口变化**：窗口变大/变小仅影响布局尺寸，文字的 point size 不随窗口 resize 发生缩放（Retina 设备仍按 backingScaleFactor 保持同 point size 的像素密度是允许的）。

## 现状核对（已在代码中找到的关键点）

- 主窗口创建在 `[GameEngine_Ver_1/MainShell/Platforms/macOS/MainShellAppDelegate_macOS.swift](/Users/shaun/Library/Mobile%20Documents/com~apple~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/MainShell/Platforms/macOS/MainShellAppDelegate_macOS.swift)`，目前 `styleMask` **已经包含** `.resizable`。
- macOS 侧展示状态采样在 `[GameEngine_Ver_1/SharedHost/Presentation/Platforms/macOS/MacPresentationBackends.swift](/Users/shaun/Library/Mobile%20Documents/com~apple~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/SharedHost/Presentation/Platforms/macOS/MacPresentationBackends.swift)`，会在 `windowDidResize` 时刷新 display state。
- MainShell 根视图布局在 `[GameEngine_Ver_1/MainShell/Platforms/macOS/MainShellViewController_macOS.swift](/Users/shaun/Library/Mobile%20Documents/com~apple~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/MainShell/Platforms/macOS/MainShellViewController_macOS.swift)`，`MTKView` 已经用约束 pin 到四边，理论上应能随窗口变化。

## 计划（定位 + 修复）

### 1) 复核“无法调整窗口尺寸”的真实原因（从根因入手）

- 在 `MainShellAppDelegate_macOS.applicationDidFinishLaunching` 里加一次性诊断（仅 DEBUG）：打印 `window.styleMask`、`window.minSize/maxSize`、`window.contentMinSize/contentMaxSize`、以及 `window.contentView?.constraintsAffectingLayout(for: .horizontal/.vertical)`，确认是否存在 **固定尺寸约束** 或被某处移除了 `.resizable`。
- 在 `MacPresentationFeedBackend.bind` 里确认 `window.delegate = self` 不会与其它 delegate 争用（当前没有 `windowWillResize` 等方法，但仍要确认切换 Game/Editor 时 delegate 不被错误替换）。

### 2) 让窗口“确定可 resize”并且行为稳定

- 在 `[MainShellAppDelegate_macOS.swift](/Users/shaun/Library/Mobile%20Documents/com~apple~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/MainShell/Platforms/macOS/MainShellAppDelegate_macOS.swift)` 中显式保障：
  - `window.styleMask.insert(.resizable)`（防御式，避免未来改动/系统差异导致丢失）。
  - 设置合理的 `window.contentMinSize`（例如 640×360 或更小），避免用户误以为“不能拖小/不能拖大”。
  - 移除/避免任何会把内容区尺寸强行拉回固定值的逻辑（如果第 1 步发现有重复 `setContentSize`/硬约束，就在根因处清理）。
- 在 `[MainShellViewController_macOS.swift](/Users/shaun/Library/Mobile%20Documents/com~apple~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/MainShell/Platforms/macOS/MainShellViewController_macOS.swift)` 中确认不再依赖 `preferredContentSize` 来“锁死”窗口：
  - 若第 1 步证实 `preferredContentSize` 或某个 required 约束让窗口无法 resize，则改为仅用于首次默认大小（或移除该行），并用 AutoLayout 保证内容不塌缩。

### 3) 窗口 resize 后 UI 面板尺寸变化，但字体保持不变（不随窗口尺寸缩放）

- **AppKit 面板（MotionEditor 的 FBX/Gizmo 面板）**：检查它们是否对字体使用固定 `NSFont.systemFont(ofSize:)`（目前代码就是固定值），并确认其布局约束是相对父视图/安全区而不是固定宽高。
  - 重点文件：
    - `[GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorFbxImportPanelView_macOS.swift](/Users/shaun/Library/Mobile%20Documents/com~apple~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorFbxImportPanelView_macOS.swift)`
    - `[GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorGizmoPanelView_macOS.swift](/Users/shaun/Library/Mobile%20Documents/com~apple~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorGizmoPanelView_macOS.swift)`
- **Metal/ImmediateUI（如果你说的“UI 面板”指的是引擎内 overlay UI）**：确保字体大小只与 `display.scale`（backingScaleFactor）关联，而不是与 `windowLogicalSize` 关联。
  - 重点文件：`[GameEngine_Ver_1/GameApp/Runtime/EngineRuntime.swift](/Users/shaun/Library/Mobile%20Documents/com~apple~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/GameApp/Runtime/EngineRuntime.swift)`
  - 当前逻辑里 `uiFontAtlas.setFontSizePxIfNeeded(16.0 * s)`，其中 `s = display.scale`；窗口 resize 不应改变它。若第 1 步发现 `display.scale` 在 macOS 下被错误更新（例如被当作 UI 缩放因子），则修正 scale 的来源：macOS 必须严格使用 `window.backingScaleFactor`。

### 4) 验证步骤（手动）

- macOS 运行 MainShell：
  - 拖拽窗口边角，确认可以放大/缩小。
  - resize 过程中 `MTKView` 覆盖区域随窗口变化。
  - MotionEditor 的 AppKit 面板宽高随窗口变化（如果它们是 anchored 的），同时文字大小保持不变。
  - 若存在引擎内 overlay UI：确认窗口变大/变小文字没有“整体缩放”，仅布局位置/容器尺寸变化。

## 预期改动文件（最可能涉及）

- `GameEngine_Ver_1/MainShell/Platforms/macOS/MainShellAppDelegate_macOS.swift`
- `GameEngine_Ver_1/MainShell/Platforms/macOS/MainShellViewController_macOS.swift`
- `GameEngine_Ver_1/SharedHost/Presentation/Platforms/macOS/MacPresentationBackends.swift`
- （如涉及引擎内 UI 字体）`GameEngine_Ver_1/GameApp/Runtime/EngineRuntime.swift`

