---
name: imgui_like_menu_overlay
overview: 在 Metal 渲染里实现一个“ImGui 风格”的 immediate-mode UI 模块：按 ESC 显示/隐藏菜单；菜单打开时 UI 捕获输入、禁用游戏控制但继续仿真；并且支持中文/Unicode 文本渲染（CoreText 动态字形贴图）。
todos:
  - id: render-ui-structs
    content: 新增 RenderUI 数据结构（顶点/索引/命令）并确定坐标约定
    status: completed
  - id: immediate-ui-core
    content: 实现 ImmediateUI Context + 基础控件（panel/button/checkbox）+ 产出 RenderUIDrawList
    status: completed
  - id: coretext-font-atlas
    content: 实现 CoreText 字形提取 + 动态 atlas（r8Unorm）+ Metal texture 更新
    status: completed
  - id: renderer-ui-pass
    content: Renderer 增加 UI pipeline（blend）+ 动态 buffer + overlay pass 绘制 drawList
    status: completed
  - id: engine-runtime-routing
    content: EngineRuntime 加 ESC toggle + 输入过滤（menu 开时禁用控制但继续仿真）+ 指针捕获策略
    status: completed
  - id: scene-menu-hooks
    content: Nier2BScene 提供 buildMenu + onMenuVisibilityChanged，同步 prevPressedKeys 并接入 axes/skeleton 开关
    status: completed
isProject: false
---

# ImGui-like Immediate UI（ESC 菜单 + Unicode 文本）

## 目标与约束

- **目标**：在当前 Metal 渲染之上加一层 immediate-mode UI（类似 ImGui），按 **ESC** 切换显示；菜单显示时 **UI 捕获鼠标/键盘输入**，角色/物理/动画继续跑，但**不响应控制输入**。
- **文本**：第一版需要 **中文/Unicode**（CoreText 动态字形 + 贴图 atlas）。
- **平台**：先保证 macOS（ESC=keyCode 53）体验正确；iOS 侧保留兼容（至少能渲染 UI + 触摸当指针）。

## 现状插入点（关键代码）

- `EngineRuntime.tickRenderFrame()` 目前直接把 `input.current` 喂给 scene，然后根据 `demoScene.wantsPointerLockedToCenter` 请求指针捕获，再调用 `Renderer.drawFrame(...)`：

```92:109:GameEngine_Ver_1/Runtime/EngineRuntime.swift
func tickRenderFrame() {
    events.drain()
    presentation.flushControlCommands()
    input.commitFrame()
    let mainViewportRectPx: CGRect = viewports.layout.viewports.first?.rectPxTopLeft ?? .zero
    demoScene.update(input: input.current, viewportRectPxTopLeft: mainViewportRectPx)

    // Pointer capture (FPS-style): lock cursor to window center in Fly mode (macOS).
    let captureMode: PresentationSystem.PointerCaptureMode = demoScene.wantsPointerLockedToCenter ? .lockedCenter : .free
    presentation.enqueuePointerCapture(captureMode)
    presentation.flushControlCommands() // apply immediately in the same frame

    let frame = RenderFrame(camera: demoScene.renderCamera,
                            lighting: demoScene.renderLighting,
                            items: demoScene.renderItems,
                            debugLineBatches: demoScene.renderDebugLineBatches)
    renderer.drawFrame(frame: frame)
}
```

- `Renderer.drawFrame(...)` 在同一个 encoder 里画完 3D/lines 后就 `endEncoding()`；**UI pass 应插在 endEncoding 之前**（并设置全屏 viewport + alpha blending）：

```720:752:GameEngine_Ver_1/Rendering/Renderer.swift
        }

        enc.endEncoding()
        cmd.present(drawable)
        cmd.commit()
    }
```

## 方案概览（ImGui 核心思路）

- **Immediate-mode**：每帧调用 `ui.beginFrame(...)` → 业务代码（scene）用 `ui.window/btn/checkbox/...` 描述 UI → `ui.endFrame()` 产出 `RenderUIDrawList`。
- **UI 状态**：`hotId/activeId`、鼠标/键盘边缘触发（由 UIContext 自己对比上一帧的 pressed set 计算）、布局栈、窗口拖拽（可后续）。
- **渲染**：1 个 UI pipeline（三角形），**alpha blending**；字体 atlas 用 `r8Unorm`（alpha）即可。
- **Unicode 文本**：用 **CoreText** 做 shaping（`CTLine`/`CTRun`），按需把 glyph 栅格化到 atlas；渲染时按 glyph quad 采样 atlas。

```mermaid
flowchart TD
  platformEvents[macOS/iOS Events] --> inputSystem[InputSystem.InputSnapshot]
  inputSystem --> uiBegin[ImmediateUI.beginFrame]
  uiBegin --> uiBuild[Scene.buildMenu(ui)]
  uiBuild --> uiEnd[ImmediateUI.endFrame -> RenderUIDrawList]
  inputSystem -->|filtered_when_menu_open| sceneUpdate[Scene.update(sim_only)]
  sceneUpdate --> renderFrame[RenderFrame(3D + debugLines + uiDrawList)]
  renderFrame --> renderer[Renderer.drawFrame: 3D_pass --> UI_overlay_pass]
```



## 具体改动点

### 1) 新增 UI 渲染数据结构

- 新增 `[GameEngine_Ver_1/Rendering/RenderUI.swift](GameEngine_Ver_1/Rendering/RenderUI.swift)`
  - `struct RenderUIVertex { posPx: SIMD2<Float>; uv: SIMD2<Float>; color: SIMD4<Float> }`
  - `struct RenderUIDrawCmd { scissorPxTopLeft: CGRect?; indexOffset: Int; indexCount: Int }`
  - `struct RenderUIDrawList { vertices: [RenderUIVertex]; indices: [UInt16/UInt32]; cmds: [RenderUIDrawCmd] }`

### 2) Immediate UI（ImGui-like）核心

- 新增 `[GameEngine_Ver_1/UI/ImmediateUI.swift](GameEngine_Ver_1/UI/ImmediateUI.swift)`
  - `UIContext`: 维护 `hotId/activeId`、上一帧 pressed 集合、当前帧输入（pointerPos、mouseDown、scroll 等）
  - `UILayout`: 简单的垂直布局（cursor + lineHeight + padding）
  - 基础绘制 API：`drawRectFilled`、`drawRectOutline`、`drawText`
  - 基础控件：`beginMenuPanel(title:)` / `endPanel()`、`button(label:)`、`checkbox(label:inout Bool)`

### 3) CoreText Unicode 字体 atlas

- 新增 `[GameEngine_Ver_1/UI/CoreTextFontAtlas.swift](GameEngine_Ver_1/UI/CoreTextFontAtlas.swift)`
  - `FontAtlas`: 
    - 持有 `CGContext`（灰度 alpha buffer）、`MTLTexture`（`.r8Unorm`）、shelf packing 状态、dirtyRect
    - `ensureGlyphs(for text, baseFont)`：用 `CTLineCreateWithAttributedString` → 遍历 `CTRun`，拿到 run 内实际 `CTFont`（含 fallback）+ glyphIds
    - `rasterizeGlyph(ctFont,glyph)`：`CTFontGetBoundingRectsForGlyphs/CTFontGetAdvancesForGlyphs`，把 glyph 画进 atlas buffer（留 padding 防止采样串色）
    - 每帧如果 dirty：`texture.replace(region:..., withBytes:..., bytesPerRow:...)`
  - 输出 glyph metrics：atlas UV、bbox、advance；供 `ImmediateUI.drawText` 生成 quads。

### 4) Renderer：增加 UI overlay pass

- 修改 `[GameEngine_Ver_1/Rendering/Renderer.swift](GameEngine_Ver_1/Rendering/Renderer.swift)`
  - 新增 UI pipeline：`pipelineUI`（blend enabled）
  - 新增 UI vertex/index 动态 ring buffer（复用现有 dynamic streaming 思路）
  - 在 `drawFrame` 的最后、`enc.endEncoding()` 前：
    - `enc.setViewport(fullWindowViewport)`
    - `enc.setCullMode(.none)`（避免 y-flip 导致的绕序问题）
    - `enc.setDepthStencilState(depthStateOverlayLines or new depthStateUI(compare:.always, write:false))`
    - bind UI buffers + font atlas texture + sampler
    - 对每个 `RenderUIDrawCmd`（可选 scissor）执行 `drawIndexedPrimitives(.triangle, ...)`

### 5) Shaders：UI 专用 shader + alpha blending

- 修改 `[GameEngine_Ver_1/Rendering/Shaders.metal](GameEngine_Ver_1/Rendering/Shaders.metal)`
  - 增加：
    - `vertex_ui`：把 `posPx`（top-left, y-down）映射到 NDC，需 uniform `viewportSizePx`
    - `fragment_ui`：采样 `atlas.r` 作为 alpha，输出 `float4(color.rgb, color.a * alpha)`

### 6) EngineRuntime：ESC 菜单、输入路由、指针捕获策略

- 修改 `[GameEngine_Ver_1/Runtime/EngineRuntime.swift](GameEngine_Ver_1/Runtime/EngineRuntime.swift)`
  - 持有 `ui: ImmediateUI.Context`、`fontAtlas`、`isMenuVisible`、`prevPressedKeys`
  - 每帧流程调整：
    - `input.commitFrame()` 后先用 **raw input** 检测 ESC 边缘 → toggle `isMenuVisible`
    - `ui.beginFrame(input: raw, display: presentation.state, atlas: fontAtlas)`
    - 若 `isMenuVisible`：调用 `demoScene.buildMenu(ui: &ui)` 产出 `uiDrawList`
    - **输入过滤**：若菜单可见，构造 `filteredInput`（清空 pressedKeys/pressedMouseButtons/指针 delta/scroll/手势/触摸），喂给 `demoScene.update`，保证“继续仿真但不控制”
    - **指针捕获**：菜单可见时强制 `.free`（确保 `MacPresentationControlBackend` 会 unhide cursor）；否则沿用 `demoScene.wantsPointerLockedToCenter`
    - 渲染：把 `uiDrawList` 带入 `RenderFrame`（需要扩展 `RenderFrame`），让 Renderer 在最后画 UI overlay

### 7) Scene：提供菜单构建函数 + 输入同步（避免松开菜单瞬间触发边缘按键）

- 修改 `[GameEngine_Ver_1/Runtime/Nier2BScene.swift](GameEngine_Ver_1/Runtime/Nier2BScene.swift)`
  - 新增 `func buildMenu(ui: inout ImmediateUI)`：
    - 示例：显示中文标题；checkbox 控制 `world.renderables[characterEntity]?.debugDrawAxes / debugDrawSkeleton`
  - 新增 `func onMenuVisibilityChanged(isVisible: Bool, rawPressedKeys: Set<Int>)`：在从 visible->hidden 时，把 `prevPressedKeys` 同步到 `rawPressedKeys`（避免“菜单期间按住某键，关闭后被当成 edge”）。

## 验证点（手动）

- macOS：按 `ESC` 打开/关闭菜单；打开时鼠标应可见且不锁定中心。
- 菜单打开时：角色仍在走/物理仍在动，但 WASD/鼠标不再驱动相机/角色。
- 菜单文字：能显示中文（至少标题/若干选项）。
- 勾选项可即时影响渲染（如 axes/skeleton 开关）。

## 风险与降级策略

- **CoreText fallback 字体**：同一行可能出现多个 `CTFont` run；glyph key 必须包含“实际 CTFont”维度。
- **scissor 坐标系**：Metal scissor 可能是 bottom-left；首版可先不做复杂裁剪（单面板），后续再加 clip 并通过可视化测试校准 y 变换。

