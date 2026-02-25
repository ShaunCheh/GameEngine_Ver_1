20260225_125628_ios_menu_touch_drag_scroll_immediateui_scrollregion

## 时间戳（来自系统 `date` 命令）

```bash
# File: commit_records/20260225_125628_ios_menu_touch_drag_scroll_immediateui_scrollregion.md
# Command: date +%Y%m%d_%H%M%S
20260225_125628
```

## 需求

iOS 上菜单内容区的滚动目前只能通过拖拽滚动条 thumb 实现；需要支持 **单指在内容区滑动/拖拽滚动**，且不影响“轻点点击按钮/Toggle”的交互。

## 修改前：为什么只能拖拽滚动条

在 `ImmediateUI.beginScrollRegion(...)` 中，滚动位置 `st.offsetPx.y` 只会被两类输入更新：

- **滚轮**：`scrollDeltaPx`（iOS 上通常没有 wheel）
- **滚动条 thumb 拖拽**：`activeScrollbarThumbId` + `thumb` hit-test

因此在 iOS 上你只能靠拖拽滚动条来滚动内容区。

```swift
// File: GameEngine_Ver_1/Rendering/ImmediateUI.swift
// Type: ImmediateUI
// Function: beginScrollRegion(_:viewportPx:axis:wheelCaptureRectPx:)
// 功能（修改前）：仅支持滚轮 scrollDelta 与滚动条 thumb 拖拽更新 scrollY；不支持内容区单指拖拽滚动。
func beginScrollRegion(_ label: String, viewportPx: CGRect, axis: ScrollAxis = [.y], wheelCaptureRectPx: CGRect? = nil) {
    // ...
    var st = scrollStates[stateId] ?? ScrollState()
    if enabled, hasPointerPos, wheelRect.contains(pointerPosPx) {
        if axis.contains(.x) { st.offsetPx.x += scrollDeltaPx.x }
        if axis.contains(.y) { st.offsetPx.y += scrollDeltaPx.y }
    }

    // Apply scrollbar thumb dragging using last frame's content height for responsiveness.
    let contentHPrev = max(0, st.contentHeightPx)
    let maxScrollPrev = max(0, contentHPrev - vp.height)

    // Clamp wheel-updated offset using last-known max scroll.
    if axis.contains(.y) {
        st.offsetPx.y = min(max(st.offsetPx.y, 0), maxScrollPrev)
    } else {
        st.offsetPx.y = 0
    }

    let thumbIdY = makeId("scrollbar.y.thumb")
    if enabled, axis.contains(.y), sbW > 0 {
        // ... hoveredThumb hit-test ...
        // ... mousePressedEdge -> activeScrollbarThumbId ...
        // ... mouseDown -> update st.offsetPx.y ...
    }

    scrollStates[stateId] = st
    // ...
}
```

## 修改后：ScrollRegion 增加 iOS 单指拖拽滚动（方案A）

### 设计要点

- **只在 iOS/visionOS 生效**：避免影响 macOS 鼠标体验
- **阈值区分 Tap vs Drag**：移动累计超过阈值才进入滚动模式
- **进入滚动后取消点击**：通过 `activeId = 0`，避免松手误触发按钮 click
- **滚动条 thumb 优先级更高**：拖拽 thumb 时不启用内容区拖拽滚动
- **跨帧捕获**：拖拽滚动需要跨帧保存捕获状态（捕获哪个 scroll region + 上一次指针位置）

### 1) 新增跨帧拖拽捕获状态，并在释放时清理

```swift
// File: GameEngine_Ver_1/Rendering/ImmediateUI.swift
// Type: ImmediateUI
// Function: endFrame()
// 功能（修改后）：增加 iOS 内容区拖拽滚动的跨帧状态，并在 mouseReleasedEdge 时清理，避免状态卡死。
private var activeScrollDragStateId: UInt64 = 0
private var scrollDragLastPointerPosPx: CGPoint = .zero
private var scrollDragAccumAbsPx: CGFloat = 0
private var scrollDragActivated: Bool = false

func endFrame() -> RenderUIDrawList {
    if mouseReleasedEdge {
        activeId = 0
        activeScrollbarThumbId = 0
        activeScrollDragStateId = 0
        scrollDragActivated = false
        scrollDragAccumAbsPx = 0
    }
    // ...
}
```

### 2) 在 `beginScrollRegion(...)` 中实现内容区单指拖拽滚动

```swift
// File: GameEngine_Ver_1/Rendering/ImmediateUI.swift
// Type: ImmediateUI
// Function: beginScrollRegion(_:viewportPx:axis:wheelCaptureRectPx:)
// 功能（修改后）：在 iOS/visionOS 上支持单指在内容区拖拽滚动；超过阈值后进入滚动模式并取消按钮点击。
#if os(iOS) || os(visionOS)
if enabled, maxScrollPrev > 0, axis.contains(.y), activeScrollbarThumbId == 0 {
    let dragCaptureRect = viewportContent
    let dragThresholdPx = max(6.0, style.widgetHeight * 0.2)

    if activeScrollDragStateId == 0,
       mousePressedEdge,
       hasPointerPos,
       dragCaptureRect.contains(pointerPosPx),
       activeId != thumbIdY
    {
        activeScrollDragStateId = stateId
        scrollDragLastPointerPosPx = pointerPosPx
        scrollDragAccumAbsPx = 0
        scrollDragActivated = false
    }

    if activeScrollDragStateId == stateId,
       mouseDown,
       hasPointerPos,
       activeId != thumbIdY
    {
        let dy = pointerPosPx.y - scrollDragLastPointerPosPx.y
        scrollDragLastPointerPosPx = pointerPosPx

        if !scrollDragActivated {
            scrollDragAccumAbsPx += abs(dy)
            if scrollDragAccumAbsPx >= dragThresholdPx {
                scrollDragActivated = true
                activeId = 0 // Cancel click.
            }
        }

        if scrollDragActivated, dy != 0 {
            // Finger up (dy<0) => scroll down (offset increases).
            st.offsetPx.y -= dy
        }
    }

    if activeScrollDragStateId == stateId, mouseReleasedEdge {
        activeScrollDragStateId = 0
        scrollDragActivated = false
        scrollDragAccumAbsPx = 0
    }
}
#endif

// Clamp after thumb/drag updates.
if axis.contains(.y) {
    st.offsetPx.y = min(max(st.offsetPx.y, 0), maxScrollPrev)
} else {
    st.offsetPx.y = 0
}
```

## 变更文件

- 修改：`GameEngine_Ver_1/Rendering/ImmediateUI.swift`

## 验证

```bash
# File: (workspace)
# Command: swiftc -typecheck GameEngine_Ver_1/**/*.swift
# Result: success (warnings only)
```

## 手动测试要点（iOS）

- 单指在菜单内容区上下滑动：应滚动
- 单指轻点菜单项/Toggle：应触发
- 从按钮上开始拖拽：应滚动，松手不应触发按钮
- 拖拽滚动条 thumb：仍可滚动，且优先级高于内容区拖拽

