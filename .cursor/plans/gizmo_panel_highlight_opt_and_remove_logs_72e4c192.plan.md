---
name: gizmo_panel_highlight_opt_and_remove_logs
overview: 进一步优化面板 hover 高亮：消除“nil↔hot”来回覆盖的写入抖动，并移除刚刚为了定位加入的调试日志（Scene + Renderer）。
todos:
  - id: unify-highlight-authority
    content: 在 `Nier2BSkeletonViewerScene` 统一高亮写入点：面板只产出意图，`update` 在 pointerInPanel 分支写入，避免 nil↔hot 覆盖。
    status: pending
  - id: remove-highlight-debug-logs
    content: 移除刚刚添加的 highlight 调试日志与相关 debug 状态字段（Scene + Renderer）。
    status: pending
isProject: false
---

## 目标

- **优化**：面板 hover/active 高亮不再被 `update()` 的 ring hover 状态机清空覆盖，避免每帧出现 `worldWrite hot=nil` 与 `worldWrite hot=z` 的来回写入。
- **清理**：移除刚刚添加的调试日志与相关 debug 状态字段（不影响现有其他调试开关）。

## 根因复盘（基于现有代码）

- 当前帧内存在多处写 `debugGizmoHotAxis/debugGizmoActiveAxis`：
  - `buildOverlayUI(...)`（面板 slider hover/active）会调用 `writeGizmoAxisHighlight(...)`
  - `update(...)`（macOS ring hover 状态机）在 `pointerInPanel == true` 时会落入 `else if gizmoHotAxis != nil` 分支写 `hot=nil`
  - 之后又有 `panelApply` 再写回 `hot=z`
- 于是出现你日志里看到的 `nil -> hot` 反复覆盖。

## 改动方案（一次权威写入）

### 1) Scene：把面板高亮从“UI build 阶段直接写 world”改为“只产出意图，update 统一写”

- 文件：[GameEngine_Ver_1/Runtime/Scenes/Nier2BSkeletonViewerScene.swift](GameEngine_Ver_1/Runtime/Scenes/Nier2BSkeletonViewerScene.swift)
- 调整点：
  - `buildOverlayUI(...)` 中：
    - 继续计算 `panelHotAxis/panelActiveAxis`
    - 继续写入 `gizmoPanelHotAxis/gizmoPanelActiveAxis`
    - **移除**面板路径里对 `writeGizmoAxisHighlight(...)` 的调用（包括 hover 与 `startPanelDrag` 的那次立即写入）
  - `update(...)` 中：
    - 当 `pointerInPanel == true`：
      - **不再执行**原 ring hover 状态机的 “clear hotAxis” 分支（避免写 `nil`）
      - 直接用 `gizmoPanelActiveAxis/gizmoPanelHotAxis` 写 `writeGizmoAxisHighlight(...)`（active 优先，其次 hot；都无则清空）
    - 当 `pointerInPanel == false`：沿用现有 ring hover/active 逻辑。

### 2) 移除刚刚添加的调试日志

- 文件：[GameEngine_Ver_1/Runtime/Scenes/Nier2BSkeletonViewerScene.swift](GameEngine_Ver_1/Runtime/Scenes/Nier2BSkeletonViewerScene.swift)
  - 删除 `debugGizmoHighlightLogRemaining/debugLastWorldGizmoHotAxis/debugLastWorldGizmoActiveAxis`
  - 删除 `writeGizmoAxisHighlight` 内新增的 `print`
  - 删除 `buildOverlayUI` 内新增的 `panelUI` `print`
  - 删除 `update` 内新增的 `panelApply` `print`
- 文件：[GameEngine_Ver_1/Rendering/Renderer.swift](GameEngine_Ver_1/Rendering/Renderer.swift)
  - 回滚刚刚改过的 gizmo debug print 内容（恢复到不输出 hot/active 的版本）

## 验证点

- macOS：hover 面板 slider 时，`SceneStackGameInstance` 的 HUD gizmo 行应稳定显示 `hot=z`（或 x/y），不再出现每帧 `nil↔hot` 交替。
- 渲染：gizmo 环颜色应稳定高亮，不依赖任何 debug print。
- iOS：不影响 touch 拖动（active 仍可高亮）。

