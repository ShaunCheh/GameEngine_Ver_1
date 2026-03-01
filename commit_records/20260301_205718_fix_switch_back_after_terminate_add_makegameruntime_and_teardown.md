20260301_205718_fix_switch_back_after_terminate_add_makegameruntime_and_teardown

本记录用于总结一次切换问题的修复：

- 现象：当 leavingPolicy 选择 `.terminate`，从 Game 切到 Editor 后，再点击按钮切回 Game **没有反应**。
- 修复：为 Game slot 增加 runtime factory（`makeGameRuntime`），并在 `.terminate` 时做 shell 侧 teardown（解绑 backends、释放 runtime 引用），使 Game 可被重新创建并恢复渲染/输入。

时间戳来源（系统命令）：

```bash
# Command: date +%Y%m%d_%H%M%S
20260301_205718
```

---

## 一、问题原因（结合修改前后代码）

### 修改前：只实现了 Editor factory，没有实现 Game factory
`AppCoordinator` 在切换时的逻辑是：
- leavingPolicy `.terminate`：把离开的 slot `runtime = nil`。
- 进入目标 mode：如果 `enteringSlot.runtime == nil`，则调用对应的 factory 创建。\n

但是在 MainShell 的实现里，只有：
- `coordinator.makeEditorRuntime = { ... }`\n
而 **没有**：\n
- `coordinator.makeGameRuntime = { ... }`\n

因此当从 Game 离开且选择 `.terminate` 时：
- Game slot 的 runtime 被置空
- 之后切回 Game，coordinator 无法通过 factory 重新创建 runtime
- 结果就是“看起来没有反应”（实际是没法再推进 tick/render）

---

## 二、修复内容（如实记录）

### 1) iOS：补齐 Game factory + `.terminate` teardown + ensureGameRuntime()
文件：`GameEngine_Ver_1/MainShell/Platforms/iOS/MainShellViewController_iOS.swift`

#### 1.1 新增 `ensureGameRuntime()`：Game 被 terminate 后可重建

```swift
// File: GameEngine_Ver_1/MainShell/Platforms/iOS/MainShellViewController_iOS.swift
// Class: MainShellViewController_iOS
// Function: ensureGameRuntime()
// Purpose: 若 gameRuntime=nil（例如离开时 terminate），则重新创建 EngineRuntime（Game）
private func ensureGameRuntime() -> EngineRuntime? {
    if let existing = gameRuntime { return existing }
    let rt = EngineRuntime(
        mtkView: mtkView,
        viewportPolicy: .singleFullScreen(.fitNoCrop),
        game: Nier2BGameInstance(),
        makePresentationFeed: { /* sets gameFeedBackend */ },
        makePresentationControl: { /* sets gameControlBackend */ }
    )
    gameRuntime = rt
    return rt
}
```

#### 1.2 补齐 `coordinator.makeGameRuntime`

```swift
// File: GameEngine_Ver_1/MainShell/Platforms/iOS/MainShellViewController_iOS.swift
// Function: viewDidLoad()
// Purpose: 给 coordinator 提供 Game runtime 的重建 factory
coordinator.makeGameRuntime = { [weak self] in
    guard let self else { return nil }
    return self.ensureGameRuntime()
}
```

#### 1.3 `.terminate` 时 shell 侧 teardown（解绑 backends + 释放强引用）

```swift
// File: GameEngine_Ver_1/MainShell/Platforms/iOS/MainShellViewController_iOS.swift
// Function: toggleMode(leavingPolicy:)
// Purpose: leavingPolicy==.terminate 时，释放 leaving mode 的 runtime/backends 引用（避免切回失败/资源泄漏）
if leavingPolicy == .terminate {
    switch leavingMode {
    case .game: terminateGameRuntime()
    case .editor: terminateEditorRuntime()
    }
}
```

---

### 2) macOS：同样补齐 Game factory + teardown + ensureGameRuntime()
文件：`GameEngine_Ver_1/MainShell/Platforms/macOS/MainShellViewController_macOS.swift`

核心改动与 iOS 同构：
- `ensureGameRuntime()`：Game runtime 可重建\n
- `coordinator.makeGameRuntime = { ensureGameRuntime() }`\n
- leavingPolicy `.terminate` 时调用 `terminateGameRuntime()/terminateEditorRuntime()` 解绑 backends 并清空引用\n

```swift
// File: GameEngine_Ver_1/MainShell/Platforms/macOS/MainShellViewController_macOS.swift
// Function: ensureGameRuntime()
// Purpose: Game runtime 被 terminate 后可重新创建并恢复输入/渲染
private func ensureGameRuntime() -> EngineRuntime? { /* ... */ }
```

---

## 三、修复后的预期行为
- 当 leavingPolicy 选择 `.terminate` 从 Game 切到 Editor 后：\n
  - Game runtime 与其 feed/control backend 会被解绑并释放。\n
- 再从 Editor 切回 Game 时：\n
  - coordinator 会通过 `makeGameRuntime` 调用 `ensureGameRuntime()` 重新创建 Game runtime\n
  - `mtkView.ingress` 与平台 backends 重新绑定，Game 恢复渲染与输入\n

