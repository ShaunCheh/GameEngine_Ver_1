---
name: ios_menu_touch_drag_scroll
overview: 在 iOS 上为菜单滚动区增加“单指滑动拖拽滚动（drag-to-scroll）”能力：在 `ImmediateUI` 的 `ScrollRegion` 内实现触摸拖拽捕获、阈值区分 tap/drag、拖拽时取消点击，并保持现有滚动条拖拽与（macOS）滚轮逻辑不变。
todos:
  - id: add-drag-state
    content: 在 `GameEngine_Ver_1/Rendering/ImmediateUI.swift` 增加 scroll drag 捕获状态字段，并在 `endFrame()` 释放时清理
    status: pending
  - id: scrollregion-drag-logic
    content: 在 `beginScrollRegion(...)` 中加入 iOS/visionOS 的内容区单指拖拽滚动逻辑：捕获、阈值、激活后取消点击、更新 scrollY、clamp
    status: pending
  - id: nested-precedence
    content: 确保嵌套 scroll region 时“更内层”区域在同一帧 press 中可覆盖捕获（若当前项目暂无嵌套，也至少不阻断未来扩展）
    status: pending
  - id: typecheck
    content: 运行 `swiftc -typecheck GameEngine_Ver_1/**/*.swift`
    status: pending
  - id: ios-regression
    content: 在 iOS 上回归：滑动滚动、点击按钮、从按钮上拖拽滚动不误点、scrollbar thumb 仍可拖、双指手势不误触
    status: pending
isProject: false
---

# iOS 单指滑动滚动（方案A）实施计划

## 背景与目标

- 当前菜单滚动依赖 `ImmediateUI` 的 `beginScrollRegion(...)`：滚轮滚动（`scrollDeltaPx`）与滚动条 thumb 拖拽。
- iOS 没有鼠标滚轮，用户希望**单指在内容区滑动**即可滚动（H5 列表的 drag-to-scroll 体验）。

目标行为（明确语义）：

- **Tap（轻点）**：点击按钮/Toggle 正常触发。
- **Drag（拖拽）**：当手指移动超过阈值后进入滚动模式，滚动内容；并且**取消本次点击**（松手不触发按钮）。
- **优先级**：拖拽滚动条 thumb 优先于内容区拖拽；多指手势（pinch/rotate）期间不触发滚动与点击。
- **平台隔离**：只在 iOS/visionOS 启用，不改变 macOS 鼠标行为。

## 方案A：在 `ImmediateUI` 的 ScrollRegion 内实现 drag-to-scroll

### 为什么放在 UI 层而不是 Input 层

- ScrollRegion 最清楚自己的 scrollable viewport、content viewport（包含/排除 scrollbar 的区域）与当前 maxScroll。
- 能自然处理“从按钮上开始拖拽滚动”的场景：通过阈值判断 + 取消 `activeId` 来避免误点击。

## 代码落点与关键逻辑

### 1) 添加跨帧的拖拽捕获状态（全局一份，绑定到某个 scroll region 的 stateId）

文件：`GameEngine_Ver_1/Rendering/ImmediateUI.swift`

- 新增字段（示意）：
  - `activeScrollDragStateId`：当前捕获的 scroll region
  - `scrollDragLastPointerPosPx`：上一帧指针位置
  - `scrollDragAccumAbsPx`：累计移动量（用于阈值）
  - `scrollDragActivated`：是否已进入“滚动模式”
- 在 `endFrame()` 的 `mouseReleasedEdge` 时清理这些状态（保证不会卡住）。

### 2) 在 `beginScrollRegion(...)` 内加入 iOS-only 的内容区拖拽滚动

文件：`GameEngine_Ver_1/Rendering/ImmediateUI.swift`

插入位置（建议）：

- 先处理 wheel（滚轮）更新 offset
- 再处理 scrollbar thumb 拖拽
- **再处理内容区拖拽滚动**（iOS/visionOS）
- 最后对 `st.offsetPx.y` clamp 到 `[0, maxScrollPrev]`

行为细节：

- **捕获开始**：在 `mousePressedEdge` 且 `pointerPos` 落在 `viewportContent`（排除 scrollbar 宽度）时，设置 `activeScrollDragStateId = stateId` 并记录起点。
  - 为支持潜在“嵌套滚动区”，同一帧内允许后调用的 scroll region 覆盖捕获（使更内层区域优先）。
- **阈值**：移动累计超过 `max(6px, widgetHeight*0.2)` 才进入滚动模式。
- **取消点击**：一旦进入滚动模式，立刻 `activeId = 0`，避免松手时按钮触发 click。
- **滚动更新**：进入滚动模式后，使用 `dy = currentY - lastY`，并 `st.offsetPx.y -= dy`。
- **抑制条件**：
  - 若 `maxScrollPrev <= 0`（内容未溢出）不启用拖拽滚动。
  - 若正在拖拽 scrollbar thumb（`activeScrollbarThumbId != 0`）不启用内容拖拽。

### 3) 与现有逻辑的兼容点

- `ImmediateUI` 的按钮点击判定依赖 `activeId` + release edge。
  - 通过阈值触发后清零 `activeId`，可保证“拖拽滚动不会误点”。
- iOS 需要稳定的 `mouseDown`/pointer state：触摸应在输入层映射为 `pressedMouseButtons(.left)` 与 `pointerPositionPx` 的持久状态（你之前已经做过该修复）。

## 验证步骤

- 静态：`swiftc -typecheck GameEngine_Ver_1/**/*.swift`
- iOS 手工回归：
  - 单指滑动菜单内容区：列表滚动
  - 单指轻点菜单项：能触发 action/toggle
  - 从按钮上开始拖拽：滚动发生、松手不触发按钮
  - 拖拽 scrollbar thumb：仍可滚动
  - 双指 pinch/rotate：不触发滚动/点击

## 风险与后续增强（非本次必做）

- **惯性/减速**（momentum scroll）：可在拖拽结束时记录速度，做指数衰减；需要额外的时间步（dt）输入，属于增强项。
- **回弹/overscroll**：同上，属于增强项。

