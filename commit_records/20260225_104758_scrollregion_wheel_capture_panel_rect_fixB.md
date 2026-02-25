20260225_104758_scrollregion_wheel_capture_panel_rect_fixB

## 时间戳（来自系统 `date` 命令）

```bash
# File: commit_records/20260225_104758_scrollregion_wheel_capture_panel_rect_fixB.md
# Command: date +%Y%m%d_%H%M%S
20260225_104758
```

## 问题

滚动区域（ScrollRegion）在视觉上有滚动条，但在以下情况下滚轮看起来“没反应”：

- 鼠标停在菜单面板的**标题栏 / 关闭按钮 / 状态行**上方滚轮时，内容不滚动。

根因是：ScrollRegion 的滚轮消费命中区域仅限于 **body viewport**，而不是整个菜单面板。

## 修改前（滚轮命中仅限 viewport）

```swift
// File: GameEngine_Ver_1/Rendering/ImmediateUI.swift
// Function: beginScrollRegion(_:viewportPx:axis:)
// 功能（修改前）：只有鼠标位于 viewport 内时才消费 scrollDelta（滚轮滚动），导致停在面板 header 区域滚轮无效。
func beginScrollRegion(_ label: String, viewportPx: CGRect, axis: ScrollAxis = [.y]) {
    // ...
    if enabled, hasPointerPos, vp.contains(pointerPosPx) {
        if axis.contains(.x) { st.offsetPx.x += scrollDeltaPx.x }
        if axis.contains(.y) { st.offsetPx.y += scrollDeltaPx.y }
    }
    // ...
}
```

```swift
// File: GameEngine_Ver_1/Rendering/ImmediateUI.swift
// Function: beginScrollRegionToPanelBottom(_:axis:)
// 功能（修改前）：仅计算 viewport 并调用 beginScrollRegion(...)，没有扩大滚轮捕获区域。
func beginScrollRegionToPanelBottom(_ label: String, axis: ScrollAxis = [.y]) {
    // ...
    beginScrollRegion(label, viewportPx: vp, axis: axis)
}
```

## 修改后（修法B：滚轮捕获扩大到 panelRect）

### 1) `beginScrollRegion` 增加可选参数 `wheelCaptureRectPx`

```swift
// File: GameEngine_Ver_1/Rendering/ImmediateUI.swift
// Function: beginScrollRegion(_:viewportPx:axis:wheelCaptureRectPx:)
// 功能（修改后）：滚轮消费的命中区域由 wheelCaptureRect 决定（默认=viewport），使调用方可把滚轮捕获扩大到面板范围。
func beginScrollRegion(
    _ label: String,
    viewportPx: CGRect,
    axis: ScrollAxis = [.y],
    wheelCaptureRectPx: CGRect? = nil
) {
    // ...
    let wheelRect: CGRect = {
        guard var r = wheelCaptureRectPx else { return vp }
        // sanitize：非法/非有限值回退到 vp
        if !r.origin.x.isFinite || !r.origin.y.isFinite || !r.size.width.isFinite || !r.size.height.isFinite {
            return vp
        }
        if r.size.width < 0 { r.size.width = 0 }
        if r.size.height < 0 { r.size.height = 0 }
        return r
    }()

    if enabled, hasPointerPos, wheelRect.contains(pointerPosPx) {
        if axis.contains(.x) { st.offsetPx.x += scrollDeltaPx.x }
        if axis.contains(.y) { st.offsetPx.y += scrollDeltaPx.y }
    }
    // ...
}
```

### 2) `beginScrollRegionToPanelBottom` 默认用 `panelRect` 作为 wheelCaptureRect

```swift
// File: GameEngine_Ver_1/Rendering/ImmediateUI.swift
// Function: beginScrollRegionToPanelBottom(_:axis:)
// 功能（修改后）：默认把 wheelCaptureRect 扩大到 panelRect，使鼠标在菜单面板内任意位置滚轮都能滚动 body 列表。
func beginScrollRegionToPanelBottom(_ label: String, axis: ScrollAxis = [.y]) {
    let contentBottom = panelRect.maxY - style.padding
    let w = max(0, contentMaxX - cursor.x)
    let h = max(0, contentBottom - cursor.y)
    let vp = CGRect(x: cursor.x, y: cursor.y, width: w, height: h)
    let capture = (panelRect.width > 1 && panelRect.height > 1) ? panelRect : nil
    beginScrollRegion(label, viewportPx: vp, axis: axis, wheelCaptureRectPx: capture)
}
```

## 影响文件

- `GameEngine_Ver_1/Rendering/ImmediateUI.swift`

## 验证

```bash
# File: (workspace)
# Command: swiftc -typecheck GameEngine_Ver_1/**/*.swift
# Result: success (warnings only)
```

