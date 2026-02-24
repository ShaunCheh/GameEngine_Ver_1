20260224_150814_top_left_menu_button_option_unlock_cursor

## Summary

- **Goal**:
  - 在左上角常驻显示一个按钮，点击后**打开/关闭与 ESC 同一套菜单**（复用 `EngineRuntime.isMenuVisible`）。
  - 在第三人称/飞行等 **locked-center** 模式下，**按住 Option 键释放鼠标光标**，从而可以移动光标并点击左上角按钮；释放 Option 后恢复锁定中心。
- **Result**:
  - `ImmediateUI` 新增 `buttonAt(...)`（绝对坐标按钮，不影响布局 cursor）。
  - `EngineRuntime.tickRenderFrame()` 新增：
    - `optionDown`（keyCode 58/61）检测
    - 左上角 HUD 按钮（“菜单/关闭”）
    - 指针捕获策略：`optionDown` 时强制 `.free`
    - `optionDown` 时对 `sceneInput.pointerDeltaPx` 清零，避免移动光标时相机继续 mouse-look
    - `menuVisibleBeforeUI`：避免“本帧通过 UI 关闭菜单”导致输入穿透到游戏控制

## Change

### 1) Immediate-mode UI：新增绝对坐标按钮 `buttonAt(...)`

- **File**: `GameEngine_Ver_1/Rendering/ImmediateUI.swift`
- **Function**: `ImmediateUI.buttonAt(_ label: String, rectPx: CGRect) -> Bool`

#### Before

- `ImmediateUI` 只有布局式按钮 `button(...)`，它依赖内部 `cursor/contentMaxX`（用于 panel 内竖向布局），不适合 HUD 左上角这种**固定像素位置**的控件：

```text
// 旧状态：只有 layout button
// - rect = (cursor.x, cursor.y, w, style.widgetHeight)
// - 会推进 cursor.y，影响后续布局
@discardableResult
func button(_ label: String, widthPx: CGFloat? = nil) -> Bool
```

#### After

- 新增 `buttonAt(...)`：不改变布局 cursor，直接用传入的 `rectPx` 做 hit-test + 绘制，适合 HUD：

```181:213:GameEngine_Ver_1/Rendering/ImmediateUI.swift
    /// Absolute-position button (does NOT affect layout cursor).
    ///
    /// Use this for HUD-style fixed controls (e.g. top-left menu button).
    @discardableResult
    func buttonAt(_ label: String, rectPx r: CGRect) -> Bool {
        let id = makeId(label)
        let h = r.height

        let hovered = hasPointerPos && r.contains(pointerPosPx)
        if hovered { hotId = id }

        if hovered && mousePressedEdge {
            activeId = id
        }

        var clicked = false
        if activeId == id && mouseReleasedEdge {
            clicked = hovered
            activeId = 0
        }

        let bg: SIMD4<Float> = {
            if activeId == id { return style.widgetBgActive }
            if hovered { return style.widgetBgHover }
            return style.widgetBg
        }()
        fillRect(r, bg)
        strokeRect(r, style.widgetBorder, thickness: 1)
        drawText(label,
                 topLeftPx: CGPoint(x: r.minX + 10, y: r.minY + (h - fontLineHeightPx()) * 0.5),
                 color: style.text)
        return clicked
    }
```

### 2) Runtime：左上角按钮打开/关闭同一套菜单（与 ESC 同步）

- **File**: `GameEngine_Ver_1/Runtime/EngineRuntime.swift`
- **Function**: `EngineRuntime.tickRenderFrame()`

#### Before

- 菜单仅能通过键盘 `ESC`（macOS keyCode=53）切换；UI 构建仅包含居中 panel，没有 HUD 按钮入口。

#### After

- 在每帧 UI 构建中追加一个左上角 HUD 按钮（`菜单/关闭`），点击后 toggle `isMenuVisible`，并调用 `demoScene.onMenuVisibilityChanged(...)`（与 ESC 触发路径保持一致）：\n+
```164:177:GameEngine_Ver_1/Runtime/EngineRuntime.swift
        // Top-left menu button (HUD). Click to toggle the same menu as ESC.
        do {
            let safeLeftPx = display.safeAreaInsets.left * s
            let safeTopPx = display.safeAreaInsets.top * s
            let marginPx = 12 * s
            let w = 96 * s
            let h = ui.style.widgetHeight
            let r = CGRect(x: safeLeftPx + marginPx, y: safeTopPx + marginPx, width: w, height: h)
            let label = isMenuVisible ? "关闭" : "菜单"
            if ui.buttonAt(label, rectPx: r) {
                isMenuVisible.toggle()
                demoScene.onMenuVisibilityChanged(isVisible: isMenuVisible, rawPressedKeys: rawInput.pressedKeys)
            }
        }
```

### 3) macOS：按住 Option 释放鼠标光标（解除 locked-center 捕获）

- **File**: `GameEngine_Ver_1/Runtime/EngineRuntime.swift`
- **Function**: `EngineRuntime.tickRenderFrame()`

#### Context（Option keyCode 来源）

- macOS modifier key 通过 `flagsChanged` 进入引擎输入系统；Option 对应 keyCode **58/61**（L/R Option）：\n+
```75:106:GameEngine_Ver_1/Platforms/macOS/macOSViewController.swift
    /// 修饰键（shift/ctrl/opt/cmd/caps/fn）通常走这里，不走 keyDown/keyUp。
    override func flagsChanged(with event: NSEvent) {
        let code = event.keyCode
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let isDown = isModifierDown(keyCode: code, flags: flags)
        // ...
        ingress?.onKey(Int(code), isDown: true/false)
    }

    private func isModifierDown(keyCode: UInt16, flags: NSEvent.ModifierFlags) -> Bool {
        switch keyCode {
        // ...
        case 58, 61: // L/R Option
            return flags.contains(.option)
        default:
            return false
        }
    }
```

#### Before

- 指针捕获仅由 `isMenuVisible` 与 `demoScene.wantsPointerLockedToCenter` 决定；没有“临时释放光标”的 modifier：\n+
```text
let captureMode: PresentationSystem.PointerCaptureMode =
    (isMenuVisible || !demoScene.wantsPointerLockedToCenter) ? .free : .lockedCenter
```

#### After

1) **检测 Option 是否按下**（58/61）：\n+
```112:117:GameEngine_Ver_1/Runtime/EngineRuntime.swift
#if os(macOS)
        // Mouse unlock modifier (hold Option to release cursor).
        let optionDown = rawInput.pressedKeys.contains(58) || rawInput.pressedKeys.contains(61) // L/R Option
#else
        let optionDown = false
#endif
```

2) **Option 按住时：屏蔽 mouse-look**（对 `sceneInput.pointerDeltaPx` 清零）。\n+   这样光标释放后移动鼠标不会继续驱动 `updateFly/updateThirdPerson` 的 look：\n+
```184:198:GameEngine_Ver_1/Runtime/EngineRuntime.swift
        // If menu is visible, UI captures input (simulation still runs, controls are disabled).
        var sceneInput = rawInput
        if menuVisibleBeforeUI || isMenuVisible {
            sceneInput.pointerDeltaPx = .zero
            // ... (clear keys/buttons/etc)
        } else if optionDown {
            // When cursor is released (Option held), prevent mouse movement from driving camera look.
            sceneInput.pointerDeltaPx = .zero
        }
```

3) **Option 按住时：强制释放 pointer capture**（设置为 `.free`）：\n+
```201:203:GameEngine_Ver_1/Runtime/EngineRuntime.swift
        // Pointer capture (FPS-style): lock cursor to window center in Fly mode (macOS).
        let captureMode: PresentationSystem.PointerCaptureMode =
            (isMenuVisible || optionDown || !demoScene.wantsPointerLockedToCenter) ? .free : .lockedCenter
```

### 4) 防输入穿透：`menuVisibleBeforeUI`

- **File**: `GameEngine_Ver_1/Runtime/EngineRuntime.swift`
- **Function**: `EngineRuntime.tickRenderFrame()`

#### Problem

- 左上角按钮/面板按钮可能在本帧把 `isMenuVisible` 从 true 切到 false。\n+  如果只检查“当前值”，会出现“本帧关闭菜单后，控制输入被重新放行”的穿透风险。

#### Fix

- 在 UI 构建前缓存 `menuVisibleBeforeUI`，输入过滤用 `menuVisibleBeforeUI || isMenuVisible`：\n+
```128:129:GameEngine_Ver_1/Runtime/EngineRuntime.swift
        let menuVisibleBeforeUI = isMenuVisible
```

```184:188:GameEngine_Ver_1/Runtime/EngineRuntime.swift
        var sceneInput = rawInput
        if menuVisibleBeforeUI || isMenuVisible {
            sceneInput.pointerDeltaPx = .zero
            // ...
        }
```

## Notes

- **交互方式**：
  - 锁鼠标中心（第三人称/飞行）时：按住 **Option** → 光标出现且可移动 → 点击左上角“菜单”打开菜单。\n+  - 松开 Option：自动恢复 `.lockedCenter`（如果 `demoScene.wantsPointerLockedToCenter == true` 且菜单未打开）。\n+- **文本**：左上角按钮使用中文“菜单/关闭”，依赖现有 CoreText 字体 atlas（无需额外改动）。\n+
