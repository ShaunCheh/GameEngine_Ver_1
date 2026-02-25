---
name: ios_menu_touch_click_fix
overview: 修复 iOS 上 ImmediateUI 的“菜单”按钮/菜单项无法点击：将触摸事件在输入层映射为持久的指针位置与左键按下状态，从根因上补齐跨帧的按下/抬起边沿。
todos:
  - id: inspect-click-model
    content: 确认当前 iOS 触摸进入引擎后，`InputSystem.InputSnapshot` 的 `pressedMouseButtons` 在按住期间是否保持为 false（复现根因）
    status: pending
  - id: implement-touch-to-mouse
    content: 在 `GameEngine_Ver_1/Input/InputSystem.swift` 的 `InputIngress.onTouch(...)` 实现“单指触摸 -> setPointerPositionPx + setMouseButton(.left)”的持久映射，并在 2+ 指时抑制点击
    status: pending
  - id: typecheck
    content: 运行 `swiftc -typecheck GameEngine_Ver_1/**/*.swift` 确保类型检查通过
    status: pending
  - id: ios-verify
    content: 在 iOS 上验证：HUD 菜单按钮可点、菜单项可点、按住不动再抬起仍触发、双指手势不误点
    status: pending
isProject: false
---

## 背景与根因

- `ImmediateUI` 的点击判定依赖 `mousePressedEdge`/`mouseReleasedEdge`（跨帧边沿），其来源是 `InputSystem.InputSnapshot.pressedMouseButtons` 与 `prevMouseDown`。
- iOS 当前只把触摸作为“本帧事件列表”写入 `InputSnapshot.touches`，并在每帧 drain 时清空；手指按住不动的帧没有 `touchesMoved` 事件，导致 `ImmediateUI` 在这些帧把 `mouseDown` 误判为 false，最终无法形成正确的 click。

## 实施策略（从根因修复）

- 在输入入口 `InputIngress.onTouch(...)` 处，将“单指触摸”映射成：
  - 持久指针位置：`store.setPointerPositionPx(...)`
  - 持久左键状态：`store.setMouseButton(.left, isDown: ...)`
- 处理多指场景：只在 **恰好 1 根手指按下** 时启用“触摸->左键”，当出现 2+ 手指（用于 pinch/rotate）时强制释放左键，避免手势期间误点 UI。

## 代码落点

- 主要改动文件：`GameEngine_Ver_1/Input/InputSystem.swift`
  - 修改点：`final class InputIngress` 的 `func onTouch(id:locationLogical:phase:)`
  - 新增少量状态：`primaryTouchId` / `activeTouchIds` / `primaryLastPx`（用于跨帧维持按下与可选 delta）

下面是目标形态（示意，待你确认计划后再实际落地）：

```swift
// File: GameEngine_Ver_1/Input/InputSystem.swift
// Function: InputIngress.onTouch(id:locationLogical:phase:)
// 目的：把 iOS 的单指触摸映射成“指针位置 + 左键按下”，使 ImmediateUI 获得跨帧 mousePressedEdge/mouseReleasedEdge。
final class InputIngress: InputIngressPort {
    private var activeTouchIds: Set<Int> = []
    private var primaryTouchId: Int? = nil
    private var primaryLastPx: CGPoint = .zero

    func onTouch(id: Int, locationLogical: CGPoint, phase: InputSystem.TouchPhase) {
        let s = scaleProvider()
        let px = CGPoint(x: locationLogical.x * s, y: locationLogical.y * s)

        // 仍保留原事件通道（给未来手势/触摸系统用）
        store.recordTouch(.init(id: id, positionPx: px, phase: phase))

        switch phase {
        case .began:
            activeTouchIds.insert(id)
            if primaryTouchId == nil { primaryTouchId = id; primaryLastPx = px }
        case .moved:
            // no-op / 或维护 last
            break
        case .ended, .cancelled:
            activeTouchIds.remove(id)
            if primaryTouchId == id { primaryTouchId = nil }
        }

        // 只在单指时映射为“鼠标左键”
        if let primary = primaryTouchId, activeTouchIds.count == 1 {
            if id == primary {
                store.setPointerPositionPx(px)
                // 可选：如果你希望单指拖动也有 pointerDelta，可在这里 recordPointerDeltaPx(px - primaryLastPx)
                primaryLastPx = px
            }
            let isDown = (phase == .began || phase == .moved) || (activeTouchIds.contains(primary))
            store.setMouseButton(.left, isDown: isDown)
        } else {
            store.setMouseButton(.left, isDown: false)
        }

        events.publish(InputSystem.InputDirty())
    }
}
```

## 验证步骤

- 编译检查：`swiftc -typecheck GameEngine_Ver_1/**/*.swift`
- iOS 真机/模拟器交互：
  - 单指轻点顶栏“菜单”按钮：应能打开 `MenuScene`。
  - 单指轻点菜单内按钮：应能触发 `.action` 与 `.toggleBool`。
  - 单指按住不动再抬起：应仍能正常 click（不要求必须产生 move 事件）。
  - 双指 pinch/rotate：不应误触发 UI 点击（左键映射在 2+ 指时被抑制）。

## 风险与回退

- iPadOS 连接鼠标/触控板（未来）：若同时存在真实鼠标事件与触摸事件，可再加规则“若真实鼠标左键处于 down，则忽略触摸->左键映射”。
- 若发现双指手势期间仍有误点：进一步把“触摸->左键”限定为仅当 `activeTouchIds.count == 1` 且 `phase` 来自 primary touch。

