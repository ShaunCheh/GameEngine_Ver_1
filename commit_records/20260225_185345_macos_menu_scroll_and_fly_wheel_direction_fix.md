20260225_185345_macos_menu_scroll_and_fly_wheel_direction_fix

## 时间戳（来自系统 `date` 命令）

```bash
# File: commit_records/20260225_185345_macos_menu_scroll_and_fly_wheel_direction_fix.md
# Command: date +%Y%m%d_%H%M%S
20260225_185345
```

## 变更范围（本记录覆盖两次修改）

1) macOS：菜单页面（`ImmediateUI.beginScrollRegion`）的**上下滚动方向**与滚轮方向一致  
2) macOS：Fly 模式下“滚轮驱动的镜头升降/平移”（实质是 Orbit grab-pan 使用 scrollDelta）的方向与滚轮方向一致

> 说明：当前引擎里 `scrollDelta` 同时被 UI（菜单滚动）与 Orbit grab-pan（滚轮平移）复用，因此需要把“符号调校”的职责放在明确的层级，避免双重取反。

---

## 1) 菜单滚动方向修正（macOS）

### 问题

- macOS 上菜单页内容区滚动时，滚轮向上/向下与列表滚动方向相反。

### 根因

- 平台入口（`macOSViewController.scrollWheel(with:)`）对 `scrollingDeltaY` 做过一次取反后传入 `onScrollLogical(...)`
- `InputIngress.onScrollLogical(_:)` 又对 `y` 做了第二次取反（“双重取反”），导致 `ImmediateUI` 使用 `st.offsetPx.y += scrollDeltaPx.y` 时方向颠倒

### 修改前 / 修改后（关键代码）

#### 修改前

```swift
// File: GameEngine_Ver_1/Input/InputSystem.swift
// Type: InputIngress
// Function: onScrollLogical(_:)
// 功能（修改前）：在输入系统入口再次把 y 取反，叠加平台侧取反后形成双重取反。
func onScrollLogical(_ d: CGPoint) {
    // Unify scroll delta to pixels, y down-positive (matches pointerDeltaPx convention).
    let s = scaleProvider()
    store.recordScrollDelta(.init(x: d.x * s, y: -d.y * s))
    events.publish(InputSystem.InputDirty())
}
```

#### 修改后

```swift
// File: GameEngine_Ver_1/Input/InputSystem.swift
// Type: InputIngress
// Function: onScrollLogical(_:)
// 功能（修改后）：只做像素缩放，不再二次取反；符号由平台入口统一调校，UI 滚动方向恢复正常。
func onScrollLogical(_ d: CGPoint) {
    // Convert logical scroll delta to pixels (y is down-positive, matching pointerDeltaPx convention).
    //
    // Note:
    // - Platform backends are responsible for providing deltas in the engine's logical coordinate system.
    // - For macOS, we tune `scrollWheel(with:)` signs at the platform entry for desired UX.
    let s = scaleProvider()
    store.recordScrollDelta(.init(x: d.x * s, y: d.y * s))
    events.publish(InputSystem.InputDirty())
}
```

---

## 2) Fly 模式下滚轮“镜头升降”方向修正（macOS）

### 问题

- 在 Fly 模式下，滚轮驱动的镜头升降/平移方向与滚轮方向相反。

### 根因

- 修正菜单滚动后，`scrollDelta` 的符号语义与之前不同；而 Orbit grab-pan 复用了同一份 `scrollDelta`，导致滚轮平移方向相对预期翻转。
- 由于 Orbit grab-pan 追求“direct-manipulation”手感（滚轮/双指滚动推动画面），因此需要在 **Orbit grab-pan 消费端**明确做一次反向映射，而不是让 UI 与相机共享同一套符号假设。

### 修改前 / 修改后（关键代码）

#### 修改前

```swift
// File: GameEngine_Ver_1/Systems/OrbitCameraControllerSystem.swift
// Type: OrbitCameraControllerSystem
// Function: step(rig:lens:inputState:input:viewportRectPxTopLeft:config:)
// 功能（修改前）：scrollDelta 直接加到 anchor 点上作为 curr，导致在菜单修正后相机平移/升降方向翻转。
if input.scrollDelta != .zero {
    let anchorPx: CGPoint = {
        if input.hasPointerPositionPx { return input.pointerPositionPx }
        return .init(x: viewportRectPxTopLeft.midX, y: viewportRectPxTopLeft.midY)
    }()
    let prev = anchorPx
    let curr = CGPoint(x: anchorPx.x + input.scrollDelta.x,
                       y: anchorPx.y + input.scrollDelta.y)
    applyGrabPan(rig: &rig, lens: lens, prevPx: prev, currPx: curr, viewportRectPxTopLeft: viewportRectPxTopLeft)
}
```

#### 修改后

```swift
// File: GameEngine_Ver_1/Systems/OrbitCameraControllerSystem.swift
// Type: OrbitCameraControllerSystem
// Function: step(rig:lens:inputState:input:viewportRectPxTopLeft:config:)
// 功能（修改后）：在 scroll->grab-pan 的消费端显式取反，保证相机平移/升降方向与滚轮 UX 一致。
if input.scrollDelta != .zero {
    let anchorPx: CGPoint = {
        if input.hasPointerPositionPx { return input.pointerPositionPx }
        return .init(x: viewportRectPxTopLeft.midX, y: viewportRectPxTopLeft.midY)
    }()
    let prev = anchorPx
    // Scroll delta uses UI convention; grab-pan wants direct-manipulation feel.
    // Invert here so camera pan direction stays consistent with expected wheel UX.
    let curr = CGPoint(x: anchorPx.x - input.scrollDelta.x,
                       y: anchorPx.y - input.scrollDelta.y)
    applyGrabPan(rig: &rig, lens: lens, prevPx: prev, currPx: curr, viewportRectPxTopLeft: viewportRectPxTopLeft)
}
```

