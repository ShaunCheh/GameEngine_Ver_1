20260225_101636_immediate_ui_overflow_scroll_scissor_scrollbar

## 时间戳（来自系统 `date` 命令）

```bash
# File: commit_records/20260225_101636_immediate_ui_overflow_scroll_scissor_scrollbar.md
# Command: date +%Y%m%d_%H%M%S
20260225_101636
```

## 问题 / 目标

当 `MenuScene` 的菜单项过多时，文本与控件会**溢出菜单面板范围**。目标是实现类似 H5/CSS `overflow: scroll` 的系统级能力：

- **裁剪（clip）**：内容只能绘制在指定 viewport 内（等价 CSS overflow 的裁剪）。
- **滚动（scroll）**：鼠标滚轮滚动内容（scrollTop）。
- **滚动条（scrollbar）**：track+thumb 显示滚动位置，并支持**拖拽 thumb 改变 scrollY**。
- **系统化 API**：`MenuScene` 不再手算 `bodyTop`，改为 `ImmediateUI` 提供 `beginScrollRegionToPanelBottom(...)`，直接用内部布局状态自动算 viewport。
- **overflow-x 处理**：菜单更适合用 **ellipsis** 解决长文本（避免横向滚动影响操作），并预留 `ScrollAxis` 结构以便未来扩展。

## 修改前（关键现状）

### 1) 没有 UI scissor（RenderUIDrawCmd 里虽然有 scissor 字段，但渲染端未使用）

```swift
// File: GameEngine_Ver_1/Rendering/Renderer.swift
// Function: Renderer.drawFrame(camera:lighting:items:debugLineBatches:extraPasses:ui:)（UI overlay loop）
// 功能（修改前）：逐条 drawIndexedPrimitives，但没有 enc.setScissorRect(...)，导致 UI 无法裁剪。
for cmd in ui.drawList.cmds {
    let indexOffsetBytes = idx.offset + cmd.indexOffset * MemoryLayout<UInt32>.stride
    enc.drawIndexedPrimitives(type: .triangle,
                              indexCount: cmd.indexCount,
                              indexType: .uint32,
                              indexBuffer: idx.buffer,
                              indexBufferOffset: indexOffsetBytes)
}
```

### 2) `ImmediateUI.endFrame()` 只生成一个覆盖全窗口的 draw cmd（没有分段/clip 概念）

```swift
// File: GameEngine_Ver_1/Rendering/ImmediateUI.swift
// Function: ImmediateUI.endFrame()
// 功能（修改前）：全帧只 append 一个 RenderUIDrawCmd（scissorRect=nil），无法为不同区域设置裁剪。
func endFrame() -> RenderUIDrawList {
    // Clear active when mouse released anywhere.
    if mouseReleasedEdge {
        activeId = 0
    }

    if !indices.isEmpty {
        cmds.append(RenderUIDrawCmd(indexOffset: 0, indexCount: indices.count, scissorRectPxTopLeft: nil))
    }
    return RenderUIDrawList(vertices: vertices, indices: indices, cmds: cmds)
}
```

### 3) `MenuScene` 直接渲染全部菜单内容（菜单项多时会越界画出面板）

```swift
// File: GameEngine_Ver_1/Runtime/Scenes/MenuScene.swift
// Function: MenuScene.buildUI(ui:ctx:)
// 功能（修改前）：直接渲染全部菜单内容，没有 scroll region/viewport clip。
DebugMenuRenderer.renderContents(ui: ui, sections: sections, state: &debugMenuState)
ui.endPanel()
```

## 修改后（实现 overflow: scroll）

### 1) Renderer：按 `RenderUIDrawCmd.scissorRectPxTopLeft` 应用 Metal scissor（真正完成“裁剪”）

```swift
// File: GameEngine_Ver_1/Rendering/Renderer.swift
// Function: Renderer.drawFrame(camera:lighting:items:debugLineBatches:extraPasses:ui:)（UI overlay loop）
// 功能（修改后）：每条 UI draw cmd 都设置 scissorRect；nil 则回退到全窗口 scissor。
let fullScissor = MTLScissorRect(
    x: 0,
    y: 0,
    width: max(0, Int(W)),
    height: max(0, Int(H))
)

for cmd in ui.drawList.cmds {
    let scissor: MTLScissorRect = {
        guard let r = cmd.scissorRectPxTopLeft else { return fullScissor }
        let x0 = max(0, min(Int(floor(r.minX)), Int(W)))
        let y0 = max(0, min(Int(floor(r.minY)), Int(H)))
        let x1 = max(0, min(Int(ceil(r.maxX)), Int(W)))
        let y1 = max(0, min(Int(ceil(r.maxY)), Int(H)))
        let w = max(0, x1 - x0)
        let h = max(0, y1 - y0)
        if w == 0 || h == 0 { return MTLScissorRect(x: 0, y: 0, width: 0, height: 0) }
        return MTLScissorRect(x: x0, y: y0, width: w, height: h)
    }()
    enc.setScissorRect(scissor)

    let indexOffsetBytes = idx.offset + cmd.indexOffset * MemoryLayout<UInt32>.stride
    enc.drawIndexedPrimitives(type: .triangle,
                              indexCount: cmd.indexCount,
                              indexType: .uint32,
                              indexBuffer: idx.buffer,
                              indexBufferOffset: indexOffsetBytes)
}
```

### 2) ImmediateUI：引入 clip 栈 + draw cmd 分段（scissor 变化时 flush），为 scroll region 提供底座

```swift
// File: GameEngine_Ver_1/Rendering/ImmediateUI.swift
// Function: ImmediateUI.endFrame() / flushDrawCmdIfNeeded()
// 功能（修改后）：不再“一帧一个 cmd”，而是按当前 scissorRect 分段生成 cmds。
func endFrame() -> RenderUIDrawList {
    // Clear active when mouse released anywhere.
    if mouseReleasedEdge {
        activeId = 0
        activeScrollbarThumbId = 0
    }

    flushDrawCmdIfNeeded()
    return RenderUIDrawList(vertices: vertices, indices: indices, cmds: cmds)
}

private func flushDrawCmdIfNeeded() {
    let count = indices.count - cmdStartIndex
    guard count > 0 else { return }
    cmds.append(RenderUIDrawCmd(indexOffset: cmdStartIndex,
                                indexCount: count,
                                scissorRectPxTopLeft: currentScissorRect))
    cmdStartIndex = indices.count
}
```

```swift
// File: GameEngine_Ver_1/Rendering/ImmediateUI.swift
// Function: pushClipRect(_:) / popClipRect()
// 功能（修改后）：维护 clip 栈（intersection），并在 scissor 变化时 flush cmd。
private func pushClipRect(_ r: CGRect) {
    let next: CGRect = {
        if let prev = clipStack.last {
            return sanitizeClipRect(prev.intersection(r))
        }
        return sanitizeClipRect(r)
    }()
    clipStack.append(next)
    setScissorRectPxTopLeft(next)
}

private func popClipRect() {
    guard !clipStack.isEmpty else { return }
    clipStack.removeLast()
    if let prev = clipStack.last {
        setScissorRectPxTopLeft(prev)
    } else {
        setScissorRectPxTopLeft(nil)
    }
}
```

### 3) ImmediateUI：ScrollRegion（滚轮滚动 + 滚动条拖拽）+ 系统化便捷 API

```swift
// File: GameEngine_Ver_1/Rendering/ImmediateUI.swift
// Function: beginScrollRegionToPanelBottom(_:axis:)
// 功能：不在调用方（MenuScene）手算 viewport；直接用当前布局 cursor + panelRect 自动计算“到面板底部”的滚动区域。
func beginScrollRegionToPanelBottom(_ label: String, axis: ScrollAxis = [.y]) {
    let contentBottom = panelRect.maxY - style.padding
    let w = max(0, contentMaxX - cursor.x)
    let h = max(0, contentBottom - cursor.y)
    let vp = CGRect(x: cursor.x, y: cursor.y, width: w, height: h)
    beginScrollRegion(label, viewportPx: vp, axis: axis)
}
```

```swift
// File: GameEngine_Ver_1/Rendering/ImmediateUI.swift
// Function: beginScrollRegion(_:viewportPx:axis:)
// 功能：
// - pointer 位于 viewport 内时消费 input.scrollDelta（scrollTop 语义）
// - pushClipRect(viewport) 触发裁剪
// - 预留 scrollbarWidth，避免内容与滚动条重叠
// - 支持拖拽 thumb（基于“上一帧 contentHeight”实现即时响应）
func beginScrollRegion(_ label: String, viewportPx: CGRect, axis: ScrollAxis = [.y]) {
    let (_, idSeed) = splitLabel(label)
    let stateId = makeId(idSeed)
    pushId(idSeed)

    let enabled = (viewportPx.size.width > 1 && viewportPx.size.height > 1)
    let sbW = axis.contains(.y) ? max(0, style.scrollbarWidth) : 0
    let viewportContent = CGRect(x: viewportPx.minX,
                                 y: viewportPx.minY,
                                 width: max(0, viewportPx.width - sbW),
                                 height: viewportPx.height)

    var st = scrollStates[stateId] ?? ScrollState()
    if enabled, hasPointerPos, viewportPx.contains(pointerPosPx) {
        if axis.contains(.x) { st.offsetPx.x += scrollDeltaPx.x }
        if axis.contains(.y) { st.offsetPx.y += scrollDeltaPx.y }
    }

    // ... clamp + thumb drag ...

    if enabled {
        pushClipRect(viewportPx)
        cursor = CGPoint(x: viewportContent.minX - st.offsetPx.x,
                         y: viewportContent.minY - st.offsetPx.y)
        contentMaxX = viewportContent.maxX - st.offsetPx.x
    }

    // ... push ScrollRegionCtx ...
}
```

```swift
// File: GameEngine_Ver_1/Rendering/ImmediateUI.swift
// Function: endScrollRegion()
// 功能：
// - 计算 contentHeight
// - clamp scrollY 到 [0, maxScroll]
// - 绘制 scrollbar（track+thumb）
// - popClipRect 并恢复外层 cursor，把 ScrollRegion 当成固定高度 layout block
func endScrollRegion() {
    guard let ctx = scrollRegionStack.popLast() else { return }
    defer { popId() }

    // ... compute contentH, clamp offset ...

    if ctx.axis.contains(.y), style.scrollbarWidth > 0 {
        drawScrollbarY(viewportPx: ctx.viewportPx,
                       contentHeightPx: st.contentHeightPx,
                       scrollYPx: st.offsetPx.y,
                       thumbIdY: ctx.thumbIdY)
    }

    popClipRect()
    cursor = ctx.prevCursor
    cursor.y = ctx.viewportPx.maxY + style.itemSpacing
    contentMaxX = ctx.prevContentMaxX
}
```

### 4) 滚动条绘制（track + thumb）与 thumb 位置计算

```swift
// File: GameEngine_Ver_1/Rendering/ImmediateUI.swift
// Function: scrollbarThumbRectY(trackPx:contentHeightPx:scrollYPx:)
// 功能：根据 viewport 与 contentHeight 推导 thumb 高度与位置。
private func scrollbarThumbRectY(trackPx: CGRect, contentHeightPx: CGFloat, scrollYPx: CGFloat) -> CGRect {
    let inner = trackPx.insetBy(dx: style.scrollbarPadding, dy: style.scrollbarPadding)
    let vpH = inner.height
    let cH = max(0.0, contentHeightPx)
    let maxScroll = max(0.0, cH - vpH)

    let thumbH: CGFloat = {
        if cH <= 1e-3 { return vpH }
        let raw = (vpH * vpH) / cH
        return min(vpH, max(style.scrollbarMinThumbHeight, raw))
    }()

    let travel = max(1e-3, vpH - thumbH)
    let t = (maxScroll > 1e-3) ? min(max(scrollYPx / maxScroll, 0), 1) : 0
    let y = inner.minY + travel * t
    return CGRect(x: inner.minX, y: y, width: inner.width, height: thumbH)
}
```

### 5) overflow-x 的菜单落地策略：文本 ellipsis（避免横向滚动影响操作）

```swift
// File: GameEngine_Ver_1/Rendering/ImmediateUI.swift
// Function: ellipsizeIfNeeded(_:maxWidthPx:)
// 功能：用 CoreTextFontAtlas.measure(text:) 做二分截断 + 省略号，保证文本不越界。
private func ellipsizeIfNeeded(_ text: String, maxWidthPx: CGFloat) -> String {
    guard let fa = fontAtlas else { return text }
    if maxWidthPx <= 0 { return "" }
    if fa.measure(text: text).width <= maxWidthPx { return text }

    let ellipsis = "…"
    if fa.measure(text: ellipsis).width > maxWidthPx { return "" }

    let chars = Array(text)
    var lo = 0
    var hi = chars.count
    while lo < hi {
        let mid = (lo + hi + 1) / 2
        let candidate = String(chars.prefix(mid)) + ellipsis
        if fa.measure(text: candidate).width <= maxWidthPx { lo = mid } else { hi = mid - 1 }
    }
    if lo <= 0 { return ellipsis }
    return String(chars.prefix(lo)) + ellipsis
}
```

### 6) MenuScene：用 `beginScrollRegionToPanelBottom` 包裹菜单内容（无需手算 bodyTop）

```swift
// File: GameEngine_Ver_1/Runtime/Scenes/MenuScene.swift
// Function: MenuScene.buildUI(ui:ctx:)
// 功能（修改后）：菜单内容区域启用 ScrollRegion（滚轮/滚动条），内容不再溢出面板。
ui.beginScrollRegionToPanelBottom("菜单内容滚动##menu.scroll.body", axis: [.y])
DebugMenuRenderer.renderContents(ui: ui, sections: sections, state: &debugMenuState)
ui.endScrollRegion()
```

## 变更文件

- `GameEngine_Ver_1/Rendering/Renderer.swift`
- `GameEngine_Ver_1/Rendering/ImmediateUI.swift`
- `GameEngine_Ver_1/Runtime/Scenes/MenuScene.swift`

## 验证

```bash
# File: (workspace)
# Command: swiftc -typecheck GameEngine_Ver_1/**/*.swift
# Result: success (warnings only)
```

