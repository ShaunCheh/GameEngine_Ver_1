20260227_182331_panel_slider_xyz_label_color_match_gizmo_ring

## 需求

在 gizmo 浮动面板上，`X/Y/Z` 三条滑动条左侧的 `X/Y/Z` 字样颜色，需要与 3D gizmo 上对应的环颜色保持一致：

- X：红色
- Y：绿色
- Z：蓝色（当前 gizmo Z 环的 base color 是偏青蓝）

## 修改前 / 修改后（如实说明）

- **修改前**
  - `ImmediateUI.sliderFloat(...)` 的 label 文本颜色固定使用 `style.text`（统一白色/浅色）。
  - `Nier2BSkeletonViewerScene.buildOverlayUI(...)` 调用 slider 时无法指定 label 的颜色。
  - 结果：面板上的 `X/Y/Z` 字样颜色与 gizmo 环颜色不一致，缺少轴色一致性提示。

- **修改后**
  - `ImmediateUI.sliderFloat(...)` 增加可选参数 `labelColor`，用于控制左侧 label 文本颜色。
  - `Nier2BSkeletonViewerScene.buildOverlayUI(...)` 给 X/Y/Z 三条 slider 分别传入与 gizmo 环一致的颜色：
    - X：`SIMD4<Float>(1, 0, 0, 1)`
    - Y：`SIMD4<Float>(0, 1, 0, 1)`
    - Z：`SIMD4<Float>(0, 0.5, 1, 1)`（与 gizmo Z 环 base color 对齐）

## 关键改动（代码）

### 1) `ImmediateUI`: `sliderFloat` 支持自定义 label 颜色

```swift
// GameEngine_Ver_1/Rendering/ImmediateUI.swift
// sliderFloat(...): 新增 labelColor 参数，控制左侧 label 文本颜色
func sliderFloat(
    _ label: String,
    value: inout Float,
    min minValue: Float,
    max maxValue: Float,
    step: Float? = nil,
    widthPx: CGFloat? = nil,
    labelColor: SIMD4<Float>? = nil
) -> SliderResult {
    // ...
    drawText(labelText,
             topLeftPx: CGPoint(x: r.minX + padX, y: textY),
             color: labelColor ?? style.text)
    // ...
}
```

### 2) Scene: X/Y/Z slider 传入与 gizmo 环一致的轴色

```swift
// GameEngine_Ver_1/Runtime/Scenes/Nier2BSkeletonViewerScene.swift
// buildOverlayUI(...): 为三条 slider 指定 labelColor（轴色与 gizmo 环一致）
let rx = ui.sliderFloat(
    "X (deg)##viewer.gizmoPanel.x",
    value: &x,
    min: -180,
    max: 180,
    step: 0.25,
    widthPx: panelW - ui.style.padding * 2,
    labelColor: SIMD4<Float>(1, 0, 0, 1)
)

let ry = ui.sliderFloat(
    "Y (deg)##viewer.gizmoPanel.y",
    value: &y,
    min: -180,
    max: 180,
    step: 0.25,
    widthPx: panelW - ui.style.padding * 2,
    labelColor: SIMD4<Float>(0, 1, 0, 1)
)

let rz = ui.sliderFloat(
    "Z (deg)##viewer.gizmoPanel.z",
    value: &z,
    min: -180,
    max: 180,
    step: 0.25,
    widthPx: panelW - ui.style.padding * 2,
    labelColor: SIMD4<Float>(0, 0.5, 1, 1)
)
```

