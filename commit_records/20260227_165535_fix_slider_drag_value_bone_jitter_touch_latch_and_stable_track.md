20260227_165535_fix_slider_drag_value_bone_jitter_touch_latch_and_stable_track

## 问题

拖动 gizmo 浮动面板的 `X/Y/Z` 滑块时：

- 数值在不停抖动（来回跳）
- 骨骼也随之抖动（在两个姿态之间来回切换）

该问题在 **iOS 与 macOS** 都能观察到（iOS 更明显）。

## 根因（如实说明）

这次抖动来自两类“反馈/误判”，会叠加放大：

1. **iOS：触摸事件是稀疏的（event list），不是持续按下态**
   - `InputSnapshot.touches` 是“本帧发生的 touch 事件列表”，并不保证每帧都有事件。
   - 当手指按住滑块但不移动时，很多帧 `touches` 可能为空。
   - 修改前 `ImmediateUI.beginFrame(...)` 只在看到 `.began/.moved` 时认为 `mouseDown=true`，在没有 touch 事件的帧会误判为 `mouseDown=false` → `mouseReleasedEdge=true` → widget `activeId` 被清掉。
   - 下一帧只要手指微动又会重新 press，导致 **press/release 在连续帧内来回翻转**，表现为 slider 数值抖动、骨骼抖动。

2. **macOS/iOS：slider 的 track 几何会随着 value 文本宽度变化而变化**
   - `sliderFloat` 会绘制右侧 `valueText`（如 `9.99`、`10.00`、`-0.01`），其文本宽度会随数值跨越位数/正负号而变化。
   - 修改前 `valueX`（右侧数值起始 X）直接由当前 `valueText` 宽度决定，从而 `trackMaxX` 随帧变化。
   - 指针位置固定时，如果 `trackMaxX/trackW` 在变化，会导致 “pointer.x → t → value” 映射自反馈，数值在边界附近来回跳，进而骨骼抖动。

## 修改前 / 修改后（如实说明）

- **修改前**
  - iOS 按住不动时，`touches` 可能为空，UI 会误判 “松开/按下” 边缘，导致 active 捕获不稳定。
  - `sliderFloat` 的 track 宽度随 value 文本宽度变化，导致映射不稳定。

- **修改后**
  - iOS 增加 **touch-as-mouse latch**：跨帧保持 `mouseDown`，直到收到 `.ended/.cancelled` 才释放。
  - `sliderFloat` 增加 **稳定的 value 区域保留宽度**（用 `lo/hi` 的格式化宽度上界），使 `trackMaxX/trackW` 在拖动过程中保持稳定，消除布局反馈抖动。

## 关键改动（代码）

### 1) iOS：触摸按住不动时保持 down（latch）

```swift
// GameEngine_Ver_1/Rendering/ImmediateUI.swift
// beginFrame(...): touch-as-mouse latch，避免 touches 稀疏导致 press/release 抖动
private var touchMouseDownLatched: Bool = false
private var touchMousePosPx: CGPoint = .zero
private var touchMouseHasPos: Bool = false

func beginFrame(
    windowSizePx: CGSize,
    input: InputSystem.InputSnapshot,
    fontAtlas: CoreTextFontAtlas
) {
    // ...
    var down = input.pressedMouseButtons.contains(.left)
    if !down {
        if !input.touches.isEmpty {
            for t in input.touches {
                touchMousePosPx = t.positionPx
                touchMouseHasPos = true
                switch t.phase {
                case .began, .moved:
                    touchMouseDownLatched = true
                case .ended, .cancelled:
                    touchMouseDownLatched = false
                }
            }
        }

        down = touchMouseDownLatched
        if touchMouseHasPos {
            pointerPosPx = touchMousePosPx
            hasPointerPos = true
        }
    }
    // ...
}
```

### 2) slider：固定右侧 value 区域宽度，稳定 track 几何（避免反馈抖动）

```swift
// GameEngine_Ver_1/Rendering/ImmediateUI.swift
// sliderFloat(...): 为 value 文本预留稳定宽度，避免 trackW 随 valueText 宽度变化而抖动
let valueText = String(format: "%.2f", value)
let valueW = fontAtlas?.measure(text: valueText).width ?? 0

// Reserve a stable value area width so the slider track does not "breathe" as text width changes.
let valueWMin = fontAtlas?.measure(text: String(format: "%.2f", lo)).width ?? 0
let valueWMax = fontAtlas?.measure(text: String(format: "%.2f", hi)).width ?? 0
let reservedValueW = max(valueWMin, valueWMax)

let valueAreaMinX = max(r.minX + padX, r.maxX - padX - reservedValueW)
let labelMaxW = max(0, valueAreaMinX - (r.minX + padX) - 10)

// track 使用稳定的 valueAreaMinX 作为右边界
let trackMaxX = valueAreaMinX - 10
let trackW = max(0, trackMaxX - trackMinX)
```

