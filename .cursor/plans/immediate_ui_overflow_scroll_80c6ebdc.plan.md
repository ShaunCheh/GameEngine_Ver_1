---
name: immediate_ui_overflow_scroll
overview: "为 ImmediateUI 增加类似 H5/CSS `overflow: scroll` 的滚动容器能力：内容裁剪（scissor clip）+ 滚轮滚动 + 竖向滚动条（track/thumb/拖拽），并提供 `beginScrollRegionToPanelBottom(...)` 便捷 API 以消除 MenuScene 手算布局。"
todos:
  - id: renderer-ui-scissor
    content: 在 Renderer UI overlay 绘制循环中应用 RenderUIDrawCmd.scissorRectPxTopLeft（setScissorRect + clamp）
    status: pending
  - id: immediateui-clip-cmds
    content: 在 ImmediateUI 增加 clip 栈与 drawCmd flush（支持同一 drawList 多 scissor）
    status: pending
  - id: immediateui-scrollregion
    content: 实现 ScrollRegion（scrollY 持久化、滚轮滚动、begin/end），并新增 beginScrollRegionToPanelBottom 便捷 API
    status: pending
  - id: immediateui-scrollbar
    content: 实现竖向滚动条 track/thumb 与 thumb 拖拽更新 scrollY（并预留 scrollbar 宽度避免遮挡内容）
    status: pending
  - id: immediateui-overflowx
    content: 为未来 overflow-x 增加 axis 结构；菜单文本默认用 ellipsis/裁剪避免横向溢出
    status: pending
  - id: menuscene-refactor
    content: MenuScene 用 beginScrollRegionToPanelBottom 包裹 DebugMenuRenderer.renderContents，移除手算 bodyTop
    status: pending
  - id: typecheck
    content: swiftc -typecheck 验证通过（仅允许既有 warning）
    status: pending
isProject: false
---

# ImmediateUI overflow scroll（裁剪+滚动条+便捷API）实施计划

## 目标

- 在 `MenuScene` 菜单项过多时实现 **overflow: scroll**：内容不再溢出面板，支持滚轮滚动，并带可拖拽的竖向滚动条。
- 用更系统的方式消除 `MenuScene` 的 `bodyTop` 手算：在 `ImmediateUI` 内新增 `beginScrollRegionToPanelBottom(...)`，利用内部 `cursor.y/panelRect/contentMaxX` 自动计算可滚动 viewport。
- 为未来 `overflow-x` 做好扩展：ScrollRegion 支持 axis 配置（先把结构搭好），菜单场景默认用 **ellipsis/裁剪** 解决长文本（更符合菜单）。

## 现状要点（将复用/补齐）

- `RenderUIDrawCmd` 已有 `scissorRectPxTopLeft: CGRect?` 字段（在 `[GameEngine_Ver_1/Rendering/RenderUI.swift](GameEngine_Ver_1/Rendering/RenderUI.swift)`），但 `Renderer` 目前绘制 UI 时未调用 `setScissorRect`。
- 输入系统已提供像素级滚轮增量：`InputSystem.InputSnapshot.scrollDelta`（在 `[GameEngine_Ver_1/Input/InputSystem.swift](GameEngine_Ver_1/Input/InputSystem.swift)`）。
- 字体系统已提供测量能力：`CoreTextFontAtlas.measure(text:)`（在 `[GameEngine_Ver_1/Rendering/CoreTextFontAtlas.swift](GameEngine_Ver_1/Rendering/CoreTextFontAtlas.swift)`），可用于 ellipsis。

## 实施步骤（按依赖顺序）

### 1) 渲染端：让 UI scissor 真正生效

- 修改 `[GameEngine_Ver_1/Rendering/Renderer.swift](GameEngine_Ver_1/Rendering/Renderer.swift)` 的 UI overlay 渲染循环：
  - 对每个 `RenderUIDrawCmd`：
    - `cmd.scissorRectPxTopLeft == nil` → 设为全窗口 scissor
    - 否则把 `CGRect` clamp 到窗口像素范围后 `enc.setScissorRect(...)`
  - 目的：为所有后续 clip/scroll 提供 GPU 级裁剪（等价 CSS overflow clip）。

### 2) ImmediateUI：加入 clip 栈 + drawCmd flush（支持同一 drawList 多 scissor）

- 修改 `[GameEngine_Ver_1/Rendering/ImmediateUI.swift](GameEngine_Ver_1/Rendering/ImmediateUI.swift)`：
  - 新增 UI 帧内状态：
    - `cmdStartIndex`（当前 command 起点）
    - `currentScissorRect`（当前 scissor）
    - `clipStack: [CGRect]`
  - 新增 `flushDrawCmdIfNeeded()`：当 scissor 变化/结束帧时，把 `[cmdStartIndex ..< indices.count]` 变成一个 `RenderUIDrawCmd(scissorRectPxTopLeft: currentScissorRect)`。
  - 新增 `pushClipRect(_:) / popClipRect()`：维护 clip 栈并在变化时 flush。

### 3) ImmediateUI：ScrollRegion 核心（垂直滚动）+ 便捷 API

- 在 `ImmediateUI` 增加 ScrollRegion：
  - 状态持久化（按 regionId）：
    - `scrollX/scrollY`（先实现 scrollY，scrollX 作为未来扩展字段）
    - `lastContentHeight/lastContentWidth`（用于：拖拽滚动条时“本帧即生效” + scrollbar 可见性判定稳定）
  - API：
    - `beginScrollRegion(_ label: String, viewportPx: CGRect, axis: ScrollAxis = [.y])`
    - `endScrollRegion()`
    - **新增便捷 API**：`beginScrollRegionToPanelBottom(_ label: String, axis: ScrollAxis = [.y])`
      - 计算 viewport：
        - `x = cursor.x`
        - `y = cursor.y`
        - `w = contentMaxX - cursor.x`
        - `h = (panelRect.maxY - style.padding) - cursor.y`
      - 内部调用 `beginScrollRegion(...)`
  - 行为：
    - 仅当 pointer 位于 viewport 内时消费 `scrollDelta.y` 更新 `scrollY`（CSS scrollTop 语义）。
    - region 内部：`pushClipRect(viewport)` + `cursor.y = viewport.minY - scrollY`。
    - `endScrollRegion()`：计算 contentHeight，clamp `scrollY`，恢复外层 cursor，并把 scroll region 当成一个固定高度 layout block。

### 4) ImmediateUI：竖向滚动条（track+thumb）与拖拽交互

- 在 `endScrollRegion()`（仍处于 clip 内，便于裁剪绘制）绘制并处理交互：
  - 计算 `maxScroll = max(0, contentHeight - viewportHeight)`。
  - 计算 thumb 尺寸/位置：
    - `thumbH = clamp(viewportH * viewportH / contentH, minThumbH, viewportH)`
    - `thumbY = viewportY + (scrollY/maxScroll) * (viewportH - thumbH)`
  - 交互：
    - hovered + mousePressedEdge → `activeId = thumbId` 并记录 grabOffsetY
    - active + mouseDown → 根据 pointerY 更新 thumbY → 更新 scrollY
  - 为避免内容与 scrollbar 重叠：ScrollRegion 内部 `contentMaxX` 预留 `scrollbarWidth`。

### 5) overflow-x（未来扩展与菜单落地策略）

- 在 ScrollRegion 结构上加入 `ScrollAxis`（OptionSet）：`.x/.y/.both`，并把 scrollX/state 字段预留到位（本次默认只在菜单用 `.y`）。
- 菜单文字溢出优先用 **ellipsis/裁剪**（更符合菜单）：
  - 在 `ImmediateUI.button/checkbox` 绘制文本前，使用 `CoreTextFontAtlas.measure(text:)` 对可用宽度进行 ellipsis。
  - 默认策略：`...` 或 `…`（固定后缀），避免横向滚动条干扰菜单操作。

### 6) MenuScene：去掉手算 bodyTop，改用便捷 API

- 修改 `[GameEngine_Ver_1/Runtime/Scenes/MenuScene.swift](GameEngine_Ver_1/Runtime/Scenes/MenuScene.swift)`：
  - `ui.beginMenuPanel(...)` 后，先绘制固定项（Close/状态行等）。
  - 直接调用 `ui.beginScrollRegionToPanelBottom("...##...", axis: [.y])` 包裹 `DebugMenuRenderer.renderContents(...)`。
  - `ui.endScrollRegion()`，最后 `ui.endPanel()`。

### 7) 验证

- 运行 `swiftc -typecheck GameEngine_Ver_1/**/*.swift` 确保编译通过。
- 手动验证要点（运行后观察）：
  - 菜单项超过面板高度时不再溢出；滚轮可滚动；滚动条 thumb 可拖动；关闭菜单后再次打开不崩溃。

## 影响文件

- `[GameEngine_Ver_1/Rendering/Renderer.swift](GameEngine_Ver_1/Rendering/Renderer.swift)`
- `[GameEngine_Ver_1/Rendering/ImmediateUI.swift](GameEngine_Ver_1/Rendering/ImmediateUI.swift)`
- `[GameEngine_Ver_1/Runtime/Scenes/MenuScene.swift](GameEngine_Ver_1/Runtime/Scenes/MenuScene.swift)`
- （可能用到测量）`[GameEngine_Ver_1/Rendering/CoreTextFontAtlas.swift](GameEngine_Ver_1/Rendering/CoreTextFontAtlas.swift)`

