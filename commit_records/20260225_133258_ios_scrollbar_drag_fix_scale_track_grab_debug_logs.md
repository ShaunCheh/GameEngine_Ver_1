20260225_133258_ios_scrollbar_drag_fix_scale_track_grab_debug_logs

## 时间戳（来自系统 `date` 命令）

```bash
# File: commit_records/20260225_133258_ios_scrollbar_drag_fix_scale_track_grab_debug_logs.md
# Command: date +%Y%m%d_%H%M%S
20260225_133258
```

## 问题

- iOS 上菜单内容区单指拖拽滚动已可用
- 但滚动条 thumb 拖拽仍不可用（很难/无法命中 thumb）

## 根因

### 1) 滚动条宽度没有按 iOS scale 放大，导致轨道过窄、手指难以命中

`ImmediateUI.Style.scrollbarWidth` 默认是 12（像素单位）。

在 iOS `display.scale = 3` 时如果不做缩放，相当于只有 4pt 宽，手指几乎无法精确按到 thumb。
从日志侧表现为：能看到 `dragStep`（内容区拖拽生效），但完全看不到 `thumbGrab/thumbDrag`（从未命中 thumb）。

### 2) 滚动条交互仅允许点中 thumb（不允许按轨道抓取），触摸体验不友好

原先只有 `thumb.contains(pointerPosPx)` 才会进入 grab。
触摸场景下应该允许**按轨道任意位置**抓取（常见交互：按下即把 thumb 跳到附近并开始拖）。

---

## 修改前 / 修改后（关键代码）

### A) `EngineRuntime`：将滚动条样式参数按 scale 统一缩放（iOS 适配）

#### 修改前

```swift
// File: GameEngine_Ver_1/Runtime/EngineRuntime.swift
// Type: EngineRuntime
// Function: tickRenderFrame()
// 功能（修改前）：仅缩放 padding/widgetHeight 等；scrollbarWidth/padding/minThumbHeight 没有随 scale 缩放。
let s = max(1.0, display.scale)
ui.style.padding = 14 * s
ui.style.itemSpacing = 10 * s
ui.style.panelTitleHeight = 28 * s
ui.style.widgetHeight = 30 * s
ui.style.checkboxSize = 18 * s
```

#### 修改后

```swift
// File: GameEngine_Ver_1/Runtime/EngineRuntime.swift
// Type: EngineRuntime
// Function: tickRenderFrame()
// 功能（修改后）：滚动条宽度/内边距/最小 thumb 高度随 scale 缩放，保证 iOS 触摸可命中。
let s = max(1.0, display.scale)
ui.style.padding = 14 * s
ui.style.itemSpacing = 10 * s
ui.style.panelTitleHeight = 28 * s
ui.style.widgetHeight = 30 * s
ui.style.checkboxSize = 18 * s
ui.style.scrollbarWidth = 12 * s
ui.style.scrollbarPadding = 2 * s
ui.style.scrollbarMinThumbHeight = 24 * s
```

---

### B) `ImmediateUI.beginScrollRegion(...)`：允许按轨道抓取 thumb（touch-friendly）

#### 修改前

```swift
// File: GameEngine_Ver_1/Rendering/ImmediateUI.swift
// Type: ImmediateUI
// Function: beginScrollRegion(_:viewportPx:axis:wheelCaptureRectPx:)
// 功能（修改前）：只有点中 thumb 才能抓取；点到轨道空白处不会开始拖拽。
let hoveredThumb = hasPointerPos && thumb.contains(pointerPosPx)
if hoveredThumb && mousePressedEdge {
    activeId = thumbIdY
    activeScrollbarThumbId = thumbIdY
    activeScrollbarThumbGrabOffsetYPx = pointerPosPx.y - thumb.minY
}
```

#### 修改后

```swift
// File: GameEngine_Ver_1/Rendering/ImmediateUI.swift
// Type: ImmediateUI
// Function: beginScrollRegion(_:viewportPx:axis:wheelCaptureRectPx:)
// 功能（修改后）：允许按轨道任意位置抓取 thumb；若按在 thumb 外，则以“thumb 中心”作为 grab offset，产生自然跳转。
let hoveredThumb = hasPointerPos && thumb.contains(pointerPosPx)
let hoveredTrack = hasPointerPos && track.contains(pointerPosPx)

if (hoveredThumb || hoveredTrack) && mousePressedEdge {
    activeId = thumbIdY
    activeScrollbarThumbId = thumbIdY
    if hoveredThumb {
        activeScrollbarThumbGrabOffsetYPx = pointerPosPx.y - thumb.minY
    } else {
        activeScrollbarThumbGrabOffsetYPx = thumb.height * 0.5
    }
}
```

---

### C) DEBUG 定向日志：用最少输出验证 hit-test 与 offset 更新链路

```swift
// File: GameEngine_Ver_1/Rendering/ImmediateUI.swift
// Type: ImmediateUI
// Function: beginScrollRegion(...) / endScrollRegion()
// 功能：仅在交互发生时打印少量日志（限制帧数），用于定位 iOS 上滚动条是否命中、offset 是否更新/被 clamp。
#if DEBUG
private var debugScrollLogRemaining: Int = 0
#endif
```

输出关键点包括：
- `thumbGrab/thumbDrag`：是否命中轨道/thumb、是否在拖拽更新 offset
- `dragActivated/dragStep`：内容区拖拽是否进入滚动模式并更新 offset
- `end`：最终 contentHeight/maxScrollY/offsetY（验证是否被 clamp 回去）

---

## 变更文件

- 修改：`GameEngine_Ver_1/Runtime/EngineRuntime.swift`
- 修改：`GameEngine_Ver_1/Rendering/ImmediateUI.swift`

## 验证

```bash
# File: (workspace)
# Command: swiftc -typecheck GameEngine_Ver_1/**/*.swift
# Result: success (warnings only)
```

## iOS 手动测试要点

- 滚动条区域按住拖拽（不必精准点 thumb）：应出现 `[UI.Scroll] thumbGrab` / `thumbDrag`，并且 offsetY 变化
- 内容区单指拖拽：应出现 `dragActivated/dragStep`，并滚动内容

