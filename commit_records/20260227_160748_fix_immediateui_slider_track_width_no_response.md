20260227_160748_fix_immediateui_slider_track_width_no_response

## 问题

无论 macOS 还是 iOS，在点击 gizmo 后出现的浮动面板里，X/Y/Z 三个滑块**拖动（左右/上下）都没有反应**，数值不变化，骨骼也不旋转。

## 根因分析（如实说明）

问题不在 Scene 的旋转应用逻辑，而在 `ImmediateUI.sliderFloat(...)` 的**布局计算**：

- `sliderFloat` 的交互更新分支有条件：
  - `if isActive, hasPointerPos, trackW > 1 { ... }`
- 但修改前 `trackW` 常常被算成 **0**（或 ≤ 1），导致上述分支永远不执行 → value 不更新 → 看起来“怎么拖都没反应”。

具体原因是**把 `labelMaxW`（允许的最大宽度）误当成了 label 实际占用宽度**，从而把 track 起点推到了 value 文本附近，导致 track 宽度被压没。

## 修改前 / 修改后（如实说明）

- **修改前**
  - `labelMaxW` 参与计算 `trackMinX`：`trackMinX = r.minX + padX + labelMaxW + 10`
  - 当 `labelMaxW` 接近 `valueX` 时，`trackMinX` ≈ `valueX + 10`，而 `trackMaxX = valueX - 10`
  - 结果 `trackW = trackMaxX - trackMinX <= 0`，交互分支永远不触发

- **修改后**
  - 先把 label 文本做 ellipsize（与绘制一致），再用 `fontAtlas.measure` 得到**实际绘制宽度** `labelWUsed`
  - 改用 `labelWUsed` 计算 `trackMinX`，保证 track 有有效宽度（`trackW > 1`）\n

## 关键改动（代码）

```swift
// GameEngine_Ver_1/Rendering/ImmediateUI.swift
// sliderFloat(...): 修复 track 宽度为 0 导致无响应
let labelMaxW = max(0, valueX - (r.minX + padX) - 10)

// 修改前：误用 labelMaxW（最大允许宽度）作为 label 实际占用宽度
// let trackMinX = r.minX + padX + labelMaxW + 10

// 修改后：用实际绘制文本（含 ellipsize）的测量宽度
let labelText = ellipsizeIfNeeded(display, maxWidthPx: labelMaxW)
let labelWUsed = fontAtlas?.measure(text: labelText).width ?? 0
drawText(labelText,
         topLeftPx: CGPoint(x: r.minX + padX, y: textY),
         color: style.text)

let trackMinX = r.minX + padX + labelWUsed + 10
let trackMaxX = valueX - 10
let trackW = max(0, trackMaxX - trackMinX)

// 交互更新分支：trackW 恢复有效宽度后，左右拖动即可更新 value
if isActive, hasPointerPos, trackW > 1 {
    // map pointer.x -> value
}
```

