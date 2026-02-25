20260225_120347_ios_menu_touch_to_mouse_click_fix

## 时间戳（来自系统 `date` 命令）

```bash
# File: commit_records/20260225_120347_ios_menu_touch_to_mouse_click_fix.md
# Command: date +%Y%m%d_%H%M%S
20260225_120347
```

## 问题描述

iOS 上顶栏的 **“菜单”按钮无法点击**（菜单内的按钮/Toggle 同样会受影响）。

## 根因（为什么“点不了”）

`ImmediateUI` 的 click 判定是典型“鼠标语义”：

- 依赖跨帧的 `mouseDown / mousePressedEdge / mouseReleasedEdge`
- 依赖稳定的 `hasPointerPositionPx + pointerPositionPx`（用于 `rect.contains(pointerPosPx)`）

而 iOS 的触摸输入在引擎内当前只作为“**本帧触摸事件列表**”进入 `InputSnapshot.touches`，并且每帧 drain 后会被清空。手指**按住不动**时往往不会产生 `.moved` 事件，导致下一帧 `touches` 为空，`ImmediateUI` 会把 `mouseDown` 误判为 false，从而无法形成正确的“按下/抬起边沿”去完成一次 click。

## 修改前（触摸仅作为事件，不产生跨帧按下状态）

```swift
// File: GameEngine_Ver_1/Input/InputSystem.swift
// Type: InputIngress
// Function: onTouch(id:locationLogical:phase:)
// 功能（修改前）：仅记录触摸事件（touch list），不将触摸映射为 pointerPosition / 鼠标左键按下状态。
func onTouch(id: Int, locationLogical: CGPoint, phase: InputSystem.TouchPhase) {
    let s = scaleProvider()
    let px = CGPoint(x: locationLogical.x * s, y: locationLogical.y * s)

#if DEBUG
    // Purpose: 触摸日志（用于验证触摸事件已进入引擎输入系统，并且缩放逻辑正确）
    if phase != .moved {
        print("[InputIngress] touch phase=\(phase) id=\(id) logical=\(locationLogical) scale=\(s) px=\(px)")
    }
#endif

    store.recordTouch(.init(id: id, positionPx: px, phase: phase))
    events.publish(InputSystem.InputDirty())
}
```

## 修改后（单指触摸 -> “指针位置 + 左键按下”的持久状态，多指抑制）

目标：把 iOS 单指触摸升级成 `ImmediateUI` 可用的“鼠标语义”，让按钮能稳定产生 click；同时避免两指 pinch/rotate 之类手势期间误触 UI。

```swift
// File: GameEngine_Ver_1/Input/InputSystem.swift
// Type: InputIngress
// Function: onTouch(id:locationLogical:phase:)
// 功能（修改后）：
// - 单指：触摸映射为 pointerPositionPx（state）+ pressedMouseButtons(.left)（state）
// - 多指：抑制映射并取消潜在 click，避免手势期间误触 UI
private var activeTouchIds: Set<Int> = []
private var primaryTouchId: Int? = nil
private var touchToMouseSuppressed: Bool = false

func onTouch(id: Int, locationLogical: CGPoint, phase: InputSystem.TouchPhase) {
    let s = scaleProvider()
    let px = CGPoint(x: locationLogical.x * s, y: locationLogical.y * s)

    store.recordTouch(.init(id: id, positionPx: px, phase: phase))

    switch phase {
    case .began:
        activeTouchIds.insert(id)
        if activeTouchIds.count == 1 {
            primaryTouchId = id
            touchToMouseSuppressed = false
            store.setPointerPositionPx(px)
            store.setMouseButton(.left, isDown: true)
        } else {
            touchToMouseSuppressed = true
            primaryTouchId = nil
            store.setMouseButton(.left, isDown: false)
            store.setPointerPositionPx(CGPoint(x: -1, y: -1))
        }

    case .moved:
        if !touchToMouseSuppressed, primaryTouchId == id, activeTouchIds.count == 1 {
            store.setPointerPositionPx(px)
        }

    case .ended, .cancelled:
        activeTouchIds.remove(id)
        let wasPrimary = (primaryTouchId == id)
        if wasPrimary {
            primaryTouchId = nil
        }

        if !touchToMouseSuppressed, wasPrimary {
            store.setPointerPositionPx(px)
            store.setMouseButton(.left, isDown: false)
        }

        if activeTouchIds.isEmpty {
            touchToMouseSuppressed = false
            primaryTouchId = nil
            store.setMouseButton(.left, isDown: false)
        }
    }

    events.publish(InputSystem.InputDirty())
}
```

## 变更文件

- 修改：`GameEngine_Ver_1/Input/InputSystem.swift`

## 验证

```bash
# File: (workspace)
# Command: swiftc -typecheck GameEngine_Ver_1/**/*.swift
# Result: success (warnings only)
```

## 手动测试要点（iOS）

- 单指轻点 HUD 左上角“菜单”：应可打开菜单
- 单指轻点菜单内按钮与 Toggle：应可触发
- 单指按住不动再抬起：应仍可 click（不依赖 `.moved` 事件）
- 双指 pinch/rotate：不应误触发 UI 点击（两指都抬起后再单指点击）

