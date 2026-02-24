---
name: top_left_menu_button_option_unlock
overview: 在现有 ImmediateUI + Metal UI overlay 的基础上，增加一个左上角常驻按钮用于打开/关闭 ESC 菜单；并实现“按住 Option 键时释放鼠标光标（解除 locked-center 捕获）”，同时屏蔽鼠标 look 输入以便可正常移动/点击光标。
todos:
  - id: immediateui-buttonAt
    content: 在 `ImmediateUI` 增加 `buttonAt(label:rectPx:)`（绝对坐标按钮）
    status: pending
  - id: engine-topLeft-button
    content: 在 `EngineRuntime.tickRenderFrame()` 中绘制左上角按钮，点击 toggle `isMenuVisible` 并调用 `demoScene.onMenuVisibilityChanged(...)`
    status: pending
  - id: engine-option-unlock
    content: 在 `EngineRuntime.tickRenderFrame()` 中加入 Option(58/61) 检测：强制 `PointerCaptureMode.free`，并对 sceneInput 清零 `pointerDeltaPx` 以屏蔽 look
    status: pending
  - id: manual-verify
    content: 手动验证：第三人称/飞行模式下按住 Option 可自由移动光标并点击左上角按钮打开/关闭菜单；松开 Option 恢复锁定
    status: pending
isProject: false
---

# 左上角菜单按钮 + Option 按住释放光标

## 目标

- **左上角按钮**：在屏幕左上角绘制一个 UI 按钮，点击后打开/关闭当前由 **ESC** 控制的菜单（复用同一个 `isMenuVisible` 状态）。
- **Option 释放光标**：在第三人称/飞行等 locked-center 模式下，**按住 Option（L/R Option: keyCode 58/61）时强制释放指针捕获**（光标可见、可移动），松开后自动恢复原捕获策略。
- **交互一致性**：Option 按住释放光标时，应 **屏蔽 mouse look**（否则移动光标会继续转相机），但保留 WASD 等键盘输入（不改变“仿真继续”原则）。

## 现状关键点（代码定位）

- **Option 键已进入 `InputSystem.pressedKeys`**：macOS 的 modifier 通过 `flagsChanged` 上报 `onKey`（L/R Option 为 58/61）。

```75:109:GameEngine_Ver_1/Platforms/macOS/macOSViewController.swift
override func flagsChanged(with event: NSEvent) {
    let code = event.keyCode
    // ...
    ingress?.onKey(Int(code), isDown: true/false)
}

private func isModifierDown(keyCode: UInt16, flags: NSEvent.ModifierFlags) -> Bool {
    // ...
    case 58, 61: // L/R Option
        return flags.contains(.option)
}
```

- **指针捕获目前在 `EngineRuntime.tickRenderFrame()` 决定**，菜单打开时强制 `.free`：

```105:186:GameEngine_Ver_1/Runtime/EngineRuntime.swift
// Pointer capture (FPS-style): lock cursor to window center in Fly mode (macOS).
let captureMode: PresentationSystem.PointerCaptureMode =
    (isMenuVisible || !demoScene.wantsPointerLockedToCenter) ? .free : .lockedCenter
presentation.enqueuePointerCapture(captureMode)
```

- **第三人称/飞行 mouse look 直接吃 `pointerDeltaPx`**：

```743:794:GameEngine_Ver_1/Runtime/Nier2BScene.swift
private func updateFly(input: InputSystem.InputSnapshot, dt: Float) {
    let dx = Float(input.pointerDeltaPx.x)
    let dy = Float(input.pointerDeltaPx.y)
    if dx != 0 || dy != 0 {
        flyCamera.lookNoRollWorldUp(...)
    }
}

private func updateThirdPerson(input: InputSystem.InputSnapshot, dt: Float) {
    let dx = Float(input.pointerDeltaPx.x)
    let dy = Float(input.pointerDeltaPx.y)
    if dx != 0 || dy != 0 {
        thirdRig.applyMouseLook(dxPx: dx, dyPx: dy)
    }
}
```

## 实施方案

### 1) `ImmediateUI` 增加“绝对坐标按钮”API（用于左上角按钮）

- **文件**：`GameEngine_Ver_1/Rendering/ImmediateUI.swift`
- **改动**：新增 `buttonAt(label:rectPx:) -> Bool`
  - 复用现有 `button(...)` 的 hovered/active/clicked 逻辑与绘制风格，但不依赖 `cursor/contentMaxX` 的布局系统。
  - 为避免与 panel 内按钮 label 冲突，调用处会 `pushId("topLeft")/popId()`（或在 `buttonAt` 内提供可选 idScope）。

### 2) `EngineRuntime`：绘制左上角按钮，点击切换菜单

- **文件**：`GameEngine_Ver_1/Runtime/EngineRuntime.swift`
- **位置**：`ui.beginFrame(...)` 之后、`if isMenuVisible { ... }` 之前
- **逻辑**：
  - 计算按钮 rect：`x = (safeLeftPx + marginPx)`，`y = (safeTopPx + marginPx)`，宽高按 `display.scale` 缩放。
  - `if ui.buttonAt(label, rectPx: ...) { isMenuVisible.toggle(); demoScene.onMenuVisibilityChanged(...) }`
  - label：菜单关闭时 `"菜单"`，打开时 `"关闭"`（或 `"☰"/"×"`，但优先用文字避免字体缺字）。

### 3) `EngineRuntime`：Option 按住释放光标（强制 pointerCapture=.free）

- **文件**：`GameEngine_Ver_1/Runtime/EngineRuntime.swift`
- **逻辑**：
  - 计算 `optionDown = rawInput.pressedKeys.contains(58) || rawInput.pressedKeys.contains(61)`
  - 更新 captureMode：
    - `.free` if `isMenuVisible || optionDown || !demoScene.wantsPointerLockedToCenter`
    - else `.lockedCenter`
  - **同时屏蔽 look 输入**：在喂给 `demoScene.update` 的 `sceneInput` 上，将 `pointerDeltaPx = .zero` 当 `optionDown` 为 true（菜单捕获仍保持当前逻辑）。

### 4) 手动验证点

- **第三人称/飞行（默认锁鼠标中心）**：
  - 不按 Option：鼠标锁定、光标隐藏（现状不变）。
  - 按住 Option：立即释放锁定、光标出现且可移动；移动鼠标不会转相机（pointerDelta 被屏蔽）。
  - 松开 Option：自动恢复锁定中心。
- **左上角按钮**：按住 Option 释放光标后，点击左上角按钮应打开菜单；再点击应关闭菜单（与 ESC 行为一致）。
- **菜单打开时**：仍保持现有输入过滤与 `.free` 捕获策略。

