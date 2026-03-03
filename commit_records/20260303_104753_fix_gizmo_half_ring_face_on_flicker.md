# 20260303_104753_fix_gizmo_half_ring_face_on_flicker

## 背景 / 现象

在实现 Blender 风格的“半圈旋转 gizmo”（只显示面向相机的半圈）后，出现了一个问题：

- 拖动镜头时，**蓝色环（Z 轴环）会断断续续/闪烁**（如用户截图红框所示）。

该问题的本质是：当某个环的平面几乎 **正对相机（face-on）** 时，环上点的 view-space Z 与中心点 Z 几乎相等，使用 `viewZ` 来做前/后半圈分割会因浮点抖动导致 segment 在 front/back 间反复翻转，于是裁剪后出现极短段被跳过，从视觉上表现为断续。

---

## 修复策略（方案B，更根因）

继续保持“半圈显示”语义，但在 face-on 场景下避免使用不适定的 `viewZ` 分割：

- **默认**：用 `viewZ` 分半（前半圈：`pView.z <= centerViewZ`）。
- **face-on（abs(normalView.z) 接近 1）**：改用 **viewX 分半**（前半圈：`pView.x <= centerViewX`），从而获得稳定的分割平面，消除断续。
- **一致性**：渲染端与 CPU 命中端采用同一套 face-on 判定与分半轴选择，保证“看得见才命中”。\n

face-on 判定采用阈值：

- `faceOnThreshold = 0.95`
- `faceOn = abs(normalView.z) >= faceOnThreshold`

---

## 修改点

### 1) 渲染端：face-on 时切换为 viewX 分半

- **文件**：`GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift`
- **函数**：`makeSkeletonRotationGizmoRingTriangleVertices(...)`

#### Before（半圈裁剪只用 viewZ）

```swift
// 使用 viewZ 与 centerViewZ 做半圈裁剪
// clipped = clipSegmentToFrontHalf(p0: base0, p1: base1)
```

#### After（face-on 检测 + viewX/viewZ 二选一）

```swift
// 计算 normalView，若 face-on 则 useViewXSplit=true，否则 false（走 viewZ）
let faceOnThreshold: Float = 0.95
let faceOn = abs(normalView.z) >= faceOnThreshold
let useViewXSplit = faceOn

// 裁剪函数改为接受 useViewX 参数，按 viewX 或 viewZ 插值裁剪
clipSegmentToFrontHalf(p0: base0, p1: base1, useViewX: useViewXSplit)
```

---

### 2) CPU 命中端：同步同样的 face-on 与分半轴规则

- **文件**：`GameEngine_Ver_1/MotionEditorApp/Runtime/SkeletonEditing/MotionEditorSkeletonGizmoController.swift`
- **函数**：`gizmoHitTestAxis(ray:frame:tubeRadiusModel:...)`

改动要点：

- 将 `viewModel = viewMatrix * modelMatrix` 传入内部命中函数
- 为每个 axis ring（X/Y/Z）计算 `normalModel = normalize(cross(u, v))` → `normalView`
- `abs(normalView.z) >= 0.95` 时采用 viewX 半圈裁剪；否则用 viewZ
- 仅对裁剪后的可见 segments 做 ray-to-segment 距离评估

这样避免出现：渲染端显示稳定半圈，但 CPU 命中仍按 viewZ 抖动导致 hover/起拖不稳定。

---

## 完整差异（git diff 摘录）

```diff
diff --git a/GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift b/GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift
@@
-// 仅 viewZ 分半
-clipSegmentToFrontHalf(p0: base0, p1: base1)
+// face-on 时改用 viewX 分半，否则 viewZ
+let faceOnThreshold: Float = 0.95
+let faceOn = abs(normalView.z) >= faceOnThreshold
+let useViewXSplit = faceOn
+clipSegmentToFrontHalf(p0: base0, p1: base1, useViewX: useViewXSplit)
```

```diff
diff --git a/GameEngine_Ver_1/MotionEditorApp/Runtime/SkeletonEditing/MotionEditorSkeletonGizmoController.swift b/GameEngine_Ver_1/MotionEditorApp/Runtime/SkeletonEditing/MotionEditorSkeletonGizmoController.swift
@@
-private func gizmoHitTestAxis(ray:..., frame:..., tubeRadiusModel: Float) -> GizmoAxis?
+private func gizmoHitTestAxis(ray:..., frame:..., tubeRadiusModel: Float, viewModel: simd_float4x4) -> GizmoAxis?
@@
+let faceOnThreshold: Float = 0.95
+// normalView.z 判定 face-on，useViewXSplit 决定按 viewX / viewZ 裁半圈
+guard let clipped = clipSegmentToFrontHalf(p0:q0, p1:q1, useViewX: useViewXSplit) else { continue }
```

