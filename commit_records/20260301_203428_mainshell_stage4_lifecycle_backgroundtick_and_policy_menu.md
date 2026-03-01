20260301_203428_mainshell_stage4_lifecycle_backgroundtick_and_policy_menu

本记录用于总结两类修改：
- **阶段 4 实施**：补齐 pause/backgroundContinue/terminate 的生命周期机制（含后台 tick 定时器、平台前后台事件对接、渲染硬闸门）。
- **悬浮按钮增强**：切换时的 `leavingPolicy` 从固定 `.pause` 升级为可选（长按/右键弹出：pause/backgroundContinue/terminate；轻点仍走上次选择的策略）。

时间戳来源（系统命令）：

```bash
# Command: date +%Y%m%d_%H%M%S
20260301_203428
```

---

## 一、阶段 4：生命周期机制（pause / backgroundContinue / terminate）

### 修改前（概念）
- `AppCoordinator.switchMode(...)` 仅把 slot 状态标记为 `.paused/.backgroundRunning/.terminated`，但：
  - 没有真正的 `backgroundTick` 执行循环。
  - 平台生命周期事件（iOS `willResignActive/didBecomeActive`、macOS window key/resign）没有统一对接到 coordinator。
  - 终止时没有显式 teardown hook。

### 修改后（如实记录）
文件：`GameEngine_Ver_1/MainShell/AppCoordinator.swift`

#### 1) 扩展 `ShellRuntime` 生命周期接口
新增两个方法：
- `backgroundTick(now:deadline:)`：后台继续时执行的非渲染工作 tick（默认 no-op）
- `shutdown()`：终止时的可选 teardown hook（默认 no-op）

```swift
// File: GameEngine_Ver_1/MainShell/AppCoordinator.swift
// Protocol: ShellRuntime
// Purpose: 支持后台继续（background tick）与终止（shutdown）生命周期
protocol ShellRuntime: AnyObject {
    func tickRenderFrame()
    func refreshPresentationSample()
    func onFocusLost()
    func backgroundTick(now: TimeInterval, deadline: TimeInterval)
    func shutdown()
}
```

#### 2) 渲染硬闸门：应用/窗口不活跃时停止 render tick
新增 `appIsForegroundActive` 状态，并在 `engineLoopDraw(in:)` 中进行 gate：

```swift
// File: GameEngine_Ver_1/MainShell/AppCoordinator.swift
// Function: engineLoopDraw(in:)
// Purpose: 当 app/window 不活跃时，禁止推进 tickRenderFrame（避免后台渲染提交）
func engineLoopDraw(in view: MTKView) {
    guard appIsForegroundActive else { return }
    guard activeSlot.state == .foregroundActive else { return }
    activeSlot.runtime?.tickRenderFrame()
}
```

#### 3) 平台事件对接到 coordinator（统一入口）
新增两个方法：\n
- `onAppWillResignActive()`：置 `appIsForegroundActive=false`，并 forward `onFocusLost()`\n
- `onAppDidBecomeActive()`：置 `appIsForegroundActive=true`，刷新 presentation sample\n

```swift
// File: GameEngine_Ver_1/MainShell/AppCoordinator.swift
// Function: onAppWillResignActive/onAppDidBecomeActive
// Purpose: 平台前后台/失焦事件统一入口
func onAppWillResignActive() {
    appIsForegroundActive = false
    activeSlot.runtime?.onFocusLost()
}

func onAppDidBecomeActive() {
    appIsForegroundActive = true
    activeSlot.runtime?.refreshPresentationSample()
}
```

对应平台侧对接：
- iOS：`MainShellViewController_iOS` 把通知回调从 `refreshPresentationSample/onFocusLost` 改为调用上述两个入口。
- macOS：`MainShellViewController_macOS` 监听 `NSWindow.didBecomeKey` / `didResignKey` 并调用上述两个入口。

#### 4) 后台继续：backgroundRunning slots 的定时 tick
当任一 slot 处于 `.backgroundRunning` 且 runtime 不为空时，启动 `DispatchSourceTimer`（10Hz）执行后台 tick：

```swift
// File: GameEngine_Ver_1/MainShell/AppCoordinator.swift
// Function: runBackgroundTicks()
// Purpose: 仅调用 backgroundTick（硬闸门：不允许 tickRenderFrame）
private func runBackgroundTicks() {
    let now = Date().timeIntervalSince1970
    let deadline = now + 0.08

    // Hard gate: never call `tickRenderFrame()` here.
    if gameSlot.state == .backgroundRunning, let rt = gameSlot.runtime {
        rt.backgroundTick(now: now, deadline: deadline)
    }
    if editorSlot.state == .backgroundRunning, let rt = editorSlot.runtime {
        rt.backgroundTick(now: now, deadline: deadline)
    }
}
```

#### 5) terminate：调用 shutdown + 释放 runtime
在 `switchMode(... leavingPolicy: .terminate)` 时：

```swift
// File: GameEngine_Ver_1/MainShell/AppCoordinator.swift
// Function: switchMode(to:leavingPolicy:)
// Purpose: 终止时执行 shutdown，并把 runtime 置空
case .terminate:
    leavingSlot.state = .terminated
    leavingSlot.runtime?.shutdown()
    leavingSlot.runtime = nil
```

---

## 二、悬浮按钮增强：leavingPolicy 可选（长按/右键弹出菜单）

### 修改前（概念）
- 悬浮按钮只做“轻点切换”，并固定使用 `.pause` 作为 leavingPolicy。

### 修改后（如实记录）

#### iOS：长按弹出 UIContextMenu（iOS 13+）
文件：`GameEngine_Ver_1/MainShell/Platforms/iOS/MainShellViewController_iOS.swift`

实现要点：
- 新增 `selectedLeavingPolicy`：轻点切换时使用该策略。
- 为 `modeButton` 添加 `UIContextMenuInteraction`：
  - 菜单项：Pause / Background continue / Terminate
  - 选择后会：更新 `selectedLeavingPolicy` + 立即执行切换

```swift
// File: GameEngine_Ver_1/MainShell/Platforms/iOS/MainShellViewController_iOS.swift
// Function: onToggleMode()
// Purpose: 轻点切换走上次选择策略（selectedLeavingPolicy）
@objc private func onToggleMode() {
    toggleMode(leavingPolicy: selectedLeavingPolicy)
}

// File: GameEngine_Ver_1/MainShell/Platforms/iOS/MainShellViewController_iOS.swift
// Function: contextMenuInteraction(_:configurationForMenuAtLocation:)
// Purpose: 长按弹出菜单，选择 leavingPolicy 并立即切换
func contextMenuInteraction(_ interaction: UIContextMenuInteraction,
                            configurationForMenuAtLocation location: CGPoint) -> UIContextMenuConfiguration? {
    return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { _ in
        UIMenu(title: "...", children: [
            UIAction(title: "Pause") { _ in /* selectedLeavingPolicy=.pause; toggle */ },
            UIAction(title: "Background continue") { _ in /* ... */ },
            UIAction(title: "Terminate") { _ in /* ... */ },
        ])
    }
}
```

#### macOS：长按（press）或右键弹出 NSMenu
文件：`GameEngine_Ver_1/MainShell/Platforms/macOS/MainShellViewController_macOS.swift`

实现要点：
- 新增 `selectedLeavingPolicy`：左键轻点切换走该策略。
- 给 `modeButton` 添加：
  - `NSPressGestureRecognizer`（press-and-hold）
  - `NSClickGestureRecognizer`（右键）
- 弹出 `NSMenu`：三项（pause/backgroundContinue/terminate），选择后更新策略并立即切换。

```swift
// File: GameEngine_Ver_1/MainShell/Platforms/macOS/MainShellViewController_macOS.swift
// Function: onModeButtonPressOrRightClick(_:)
// Purpose: 长按/右键弹出菜单，选择 leavingPolicy 并立即切换
@objc private func onModeButtonPressOrRightClick(_ g: NSGestureRecognizer) {
    let menu = NSMenu(title: "SwitchMenu")
    // add items tagged by policy -> onSelectLeavingPolicyAndSwitch(_:)
    menu.popUp(positioning: nil, at: g.location(in: view), in: view)
}
```

---

## 三、备注（当前行为）
- 轻点：快速切换（走 `selectedLeavingPolicy`，默认 pause）。
- 长按/右键：弹出菜单并立即切换，同时把策略记为后续轻点默认值。
- backgroundContinue 的实际工作内容目前为默认 no-op（`ShellRuntime.backgroundTick` 默认实现为空）；后续可在 Editor 侧把导入/烘焙/保存等挂进去。

