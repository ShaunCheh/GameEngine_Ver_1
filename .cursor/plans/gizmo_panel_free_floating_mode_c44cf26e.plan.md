---
name: gizmo_panel_free_floating_mode
overview: 为 gizmo 浮动面板增加可切换的“自由浮动 / Free Floating”模式：默认自由浮动，面板固定显示在右上角（考虑 safe area + 边距）；暂不实现拖拽移动功能，并在代码注释中说明。
todos:
  - id: add-anchor-mode
    content: 在 `Nier2BSkeletonViewerScene` 新增 `GizmoPanelAnchorMode` 与 `gizmoPanelAnchorMode`（默认 freeFloating）。
    status: pending
  - id: add-menu-toggle
    content: 在 `debugMenuSections()` 添加面板定位模式的 `selectOne` 菜单项。
    status: pending
  - id: panel-layout-freefloating
    content: 在 `buildOverlayUI` 中实现 freeFloating 右上角（safe area + 边距）布局，并加注释说明暂不支持拖拽移动。
    status: pending
  - id: verify-interaction-gating
    content: 确认 pointerInPanel gating、高亮与 slider 拖拽在两种锚定模式下行为一致。
    status: pending
isProject: false
---

## 目标

- 增加面板锚定模式：
  - `followGizmo`：现有行为（面板跟随 gizmo 投影点）
  - `freeFloating`：面板固定在屏幕右上角（考虑 `safeAreaInsets` + 边距）
- **默认模式**：`freeFloating`
- **暂不实现**：面板拖拽移动（需在代码注释里明确说明）

## 涉及文件

- [GameEngine_Ver_1/Runtime/Scenes/Nier2BSkeletonViewerScene.swift](GameEngine_Ver_1/Runtime/Scenes/Nier2BSkeletonViewerScene.swift)

## 设计与实现要点

### 1) 新增模式枚举与状态

- 在 `Nier2BSkeletonViewerScene` 内新增：
  - `enum GizmoPanelAnchorMode: String { case followGizmo, freeFloating }`
  - `private var gizmoPanelAnchorMode: GizmoPanelAnchorMode = .freeFloating`

### 2) 菜单切换入口

- 在 `debugMenuSections()` 的 gizmo 相关 section 中新增一个 `selectOne`：
  - 标题：`"Gizmo 面板定位 / Gizmo Panel Anchor"`
  - 选项：`followGizmo` / `freeFloating`
  - `set` 时更新 `gizmoPanelAnchorMode`

### 3) `buildOverlayUI(...)`：根据模式计算面板 `rectPx`

- 复用现有计算 `panelW/panelH` 的逻辑。
- **followGizmo**：保留现有逻辑：
  - 投影 `frame.center` 到 `centerPx`
  - `panelX/Y = centerPx + offset` 并 clamp 到 viewport
- **freeFloating**：新增右上角锚点逻辑：
  - 以 `ctx.display.safeAreaInsets`（乘以 `display.scale`）为安全区
  - `panelX = windowSizePx.width - safeRight - margin - panelW`
  - `panelY = safeTop + margin`
  - 将该 `panelRect` 赋给 `gizmoPanelRectPxTopLeft`
- 注释说明：
  - `// NOTE: FreeFloating mode currently does NOT support dragging the panel; position is fixed (top-right).`

### 4) 交互兼容性

- 保持现有 `gizmoPanelRectPxTopLeft` gating：macOS 下指针在面板上时不触发 gizmo 环 hover/press。
- 高亮与拖拽逻辑不依赖面板是否跟随 gizmo，只依赖面板内 slider 的 `hovered/active` 与 `gizmoPanelRectPxTopLeft`。

## 验证点

- 默认进入场景：面板在右上（避开刘海/状态栏安全区），不随 gizmo 移动。
- 菜单切换到 follow：面板回到跟随 gizmo。
- iOS/macOS：面板固定模式下仍可拖动 slider、gizmo 高亮仍正常。

