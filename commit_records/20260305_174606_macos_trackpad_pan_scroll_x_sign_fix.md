# 20260305_174606_macos_trackpad_pan_scroll_x_sign_fix

## 背景 / 现象

- macOS 触控板双指左右滑动（scroll wheel / precise scrolling）时：
  - **画面左右移动方向颠倒**
  - **上下移动方向正常**

## 根因分析（为什么只左右反、上下不反）

该问题来自 **平台入口层（macOS）与 Orbit Grab-Pan 两处同时对符号做了处理，但 X/Y 处理不一致**。

- **macOS 入口层**：只对 `Y` 做了取反（`y: -event.scrollingDeltaY`），`X` 未取反。
- **Orbit Grab-Pan**：对 `scrollDelta.x / scrollDelta.y` 使用同一套“direct manipulation”映射（`curr = anchor - scrollDelta`），等价于把 X/Y 都反了一次。

因此最终效果是：

- **Y**：入口层反一次 + Orbit 再反一次 ⇒ **抵消** ⇒ 感觉“上下正常”
- **X**：入口层不反 + Orbit 反一次 ⇒ **只反一次** ⇒ 感觉“左右颠倒”

## 修改方案（只改根因，不动 Orbit 数学）

在 macOS 输入入口 `scrollWheel(with:)` 内让 **X 与 Y 采用一致的符号策略**：把 `event.scrollingDeltaX` 也取反。

### 修改前

```swift
// Path: GameEngine_Ver_1/Legacy/Platforms/macOS/macOSViewController.swift
// Type: macOSMTKContentView
// Function: scrollWheel(with:)
// Purpose: 将 NSEvent 的 scroll delta 转换为引擎逻辑坐标，供 Orbit grab-pan 使用

// Invert macOS scroll deltas for direct-manipulation grab-pan feel.
// Note: horizontal/vertical can feel different on trackpad; tune signs here.
ingress?.onScrollLogical(.init(x: event.scrollingDeltaX, y: -event.scrollingDeltaY))
```

### 修改后

```swift
// Path: GameEngine_Ver_1/Legacy/Platforms/macOS/macOSViewController.swift
// Type: macOSMTKContentView
// Function: scrollWheel(with:)
// Purpose: 统一 X/Y 的符号约定，避免与 Orbit 侧再次“反向映射”叠加后导致左右颠倒

// Invert macOS scroll deltas for direct-manipulation grab-pan feel.
// Note: horizontal/vertical can feel different on trackpad; tune signs here.
ingress?.onScrollLogical(.init(x: -event.scrollingDeltaX, y: -event.scrollingDeltaY))
```

## 影响范围

- 仅影响 **macOS** 平台的 `scrollWheel` → `onScrollLogical` → Orbit grab-pan 的平移方向。
- 不修改 `OrbitCameraControllerSystem` 的数学/手感（避免引入跨平台行为变化）。

## 验收方式

在 macOS 上用触控板双指滚动测试 Orbit 平移：

- **向右滑**：画面应向右平移（不再反向）
- **向左滑**：画面应向左平移
- **向上/向下滑**：保持原先“上下正常”的行为不变

