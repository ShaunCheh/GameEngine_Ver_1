20260227_190543_gizmo_panel_anchor_mode_free_floating_top_right

## 需求

面板原本跟随 gizmo 的位置显示，需要新增一个可切换的模式：**自由浮动 / Free Floating**。

要求：

- **默认**使用自由浮动模式
- 自由浮动模式下，面板默认显示在**右上角**（考虑 safe area + 边距）
- 暂时**不做面板拖动移动功能**（需要在代码注释中说明）

## 修改前 / 修改后（如实说明）

- **修改前**
  - gizmo 面板位置只支持“跟随 gizmo”：
    - `buildOverlayUI(...)` 将 gizmo joint center 投影到屏幕得到 `centerPx`
    - `panelRect` 由 `centerPx + offset` 计算，并 clamp 到 viewport
  - 没有可切换的定位模式，无法固定面板在屏幕角落。

- **修改后**
  - 增加 `GizmoPanelAnchorMode { followGizmo, freeFloating }`，并新增成员 `gizmoPanelAnchorMode`，默认 `.freeFloating`。\n
  - 在菜单中增加 `Gizmo 面板定位 / Gizmo Panel Anchor` 的 `selectOne`，可在 `自由浮动` 与 `跟随 Gizmo` 之间切换。\n
  - `buildOverlayUI(...)` 中按模式计算 `panelRect`：\n
    - `followGizmo`：保留原先跟随 gizmo 的投影定位逻辑\n
    - `freeFloating`：固定在右上角（`safeAreaInsets` + `margin`），并额外 clamp 到主 viewport\n
  - 在 `freeFloating` 分支增加注释，明确说明当前不支持拖拽面板改变位置。

## 关键改动（代码）

### 1) Scene：新增面板定位模式与默认值

```swift
// GameEngine_Ver_1/Runtime/Scenes/Nier2BSkeletonViewerScene.swift
// GizmoPanelAnchorMode: 面板定位模式（默认 freeFloating）
enum GizmoPanelAnchorMode: String, Equatable {
    case followGizmo
    case freeFloating
}

// NOTE: In freeFloating mode we intentionally do NOT support dragging the panel yet.
private var gizmoPanelAnchorMode: GizmoPanelAnchorMode = .freeFloating
```

### 2) 菜单：增加“面板定位”切换项

```swift
// GameEngine_Ver_1/Runtime/Scenes/Nier2BSkeletonViewerScene.swift
// debugMenuSections(): Gizmo 面板定位模式切换
.selectOne(
    id: "viewer.nier2b.skeleton.gizmoPanelAnchor",
    title: "Gizmo 面板定位 / Gizmo Panel Anchor",
    options: [
        DebugMenuOption(id: "freeFloating", title: "自由浮动 / Free Floating（右上）"),
        DebugMenuOption(id: "followGizmo", title: "跟随 Gizmo / Follow Gizmo"),
    ],
    get: { self.gizmoPanelAnchorMode.rawValue },
    set: { newValue in
        if let v = GizmoPanelAnchorMode(rawValue: newValue) {
            self.gizmoPanelAnchorMode = v
        }
    }
)
```

### 3) `buildOverlayUI`: 自由浮动右上角（safe area + 边距）

```swift
// GameEngine_Ver_1/Runtime/Scenes/Nier2BSkeletonViewerScene.swift
// buildOverlayUI(...): 根据 gizmoPanelAnchorMode 计算 panelRect
let panel: CGRect? = {
    switch gizmoPanelAnchorMode {
    case .followGizmo:
        // 现有逻辑：跟随 gizmo 的投影位置
        guard let centerPx = projectToScreenPx(frame.center) else { return nil }
        // ... centerPx + offset + clamp ...
        return CGRect(x: panelX, y: panelY, width: panelW, height: panelH)

    case .freeFloating:
        // NOTE: FreeFloating mode currently does NOT support dragging the panel;
        // position is fixed (top-right) for now.
        let safeTopPx = ctx.display.safeAreaInsets.top * s
        let safeRightPx = ctx.display.safeAreaInsets.right * s
        let marginPx = 12 * s
        var x = ctx.windowSizePx.width - safeRightPx - marginPx - panelW
        var y = safeTopPx + marginPx
        // Clamp into the main viewport rect just in case.
        x = min(max(x, vp.minX + 8 * s), vp.maxX - panelW - 8 * s)
        y = min(max(y, vp.minY + 8 * s), vp.maxY - panelH - 8 * s)
        return CGRect(x: x, y: y, width: panelW, height: panelH)
    }
}()
```

