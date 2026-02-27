20260227_171711_gizmo_panel_slider_hover_highlight

## 需求

在 gizmo 的浮动面板上：

- 鼠标/指针 **hover 到哪条轴（环）的滑动条**，对应的 **gizmo 轴（环）就要高亮**
- 当前状态是：只有拖动滑动条（active）时才高亮，hover 不高亮

## 修改前 / 修改后（如实说明）

- **修改前**
  - `ImmediateUI.sliderFloat(...)` 虽然内部能判断 `hovered`（指针是否在控件矩形内），但 `SliderResult` 只返回 `changed/started/ended/active`，Scene 拿不到 hovered 信息。
  - `Nier2BSkeletonViewerScene.buildOverlayUI(...)` 只在 slider `started` 时调用 `startPanelDrag(axis:)`，进而调用 `writeGizmoAxisHighlight(hot:nil, active: axis)`；因此只有拖动时才高亮。

- **修改后**
  - `ImmediateUI.SliderResult` 增加 `hovered` 字段，并由 `sliderFloat(...)` 返回该状态。
  - `Nier2BSkeletonViewerScene.buildOverlayUI(...)` 每帧根据三条 slider 的 `active/hovered` 更新高亮：
    - `active` 优先（拖动中高亮 active 轴）
    - 否则 `hovered` 高亮对应 hot 轴
    - 指针在面板内但不在任何 slider 上时，清空高亮
  - 同步更新 `gizmoHotAxis`，避免 hover 退出后高亮残留。

## 关键改动（代码）

### 1) `ImmediateUI`: slider 返回 hovered 状态

```swift
// GameEngine_Ver_1/Rendering/ImmediateUI.swift
// SliderResult: 增加 hovered 字段用于 Scene 侧 hover 高亮
struct SliderResult: Equatable {
    var changed: Bool
    var started: Bool
    var ended: Bool
    var active: Bool
    var hovered: Bool
}
```

```swift
// GameEngine_Ver_1/Rendering/ImmediateUI.swift
// sliderFloat(...): 计算 hovered 并通过 SliderResult 返回
let hovered = hasPointerPos && r.contains(pointerPosPx)
if hovered { hotId = id }

// ...
return SliderResult(changed: changed, started: started, ended: ended, active: isActive, hovered: hovered)
```

### 2) Scene: 按 slider hovered/active 每帧更新 gizmo 高亮

```swift
// GameEngine_Ver_1/Runtime/Scenes/Nier2BSkeletonViewerScene.swift
// buildOverlayUI(...): panel hover highlight（active > hovered > clear when inside panel）
let panelActiveAxis: GizmoAxis? = {
    if rx.active { return .x }
    if ry.active { return .y }
    if rz.active { return .z }
    return nil
}()
let panelHotAxis: GizmoAxis? = {
    if rx.hovered { return .x }
    if ry.hovered { return .y }
    if rz.hovered { return .z }
    return nil
}()

if let a = panelActiveAxis {
    gizmoHotAxis = nil
    writeGizmoAxisHighlight(hot: nil, active: a)
} else if let h = panelHotAxis {
    gizmoHotAxis = h
    writeGizmoAxisHighlight(hot: h, active: nil)
} else if ctx.rawInput.hasPointerPositionPx, panel.contains(ctx.rawInput.pointerPositionPx) {
    gizmoHotAxis = nil
    writeGizmoAxisHighlight(hot: nil, active: nil)
}
```

