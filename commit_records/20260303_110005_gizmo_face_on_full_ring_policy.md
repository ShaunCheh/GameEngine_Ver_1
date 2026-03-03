# 20260303_110005_gizmo_face_on_full_ring_policy

## 背景 / 目标

当前 MotionEditor 的旋转 gizmo 采用 Blender 风格的“半圈显示”以减少遮挡：

- **非拖拽**：三轴环只显示面向相机的半圈。
- **拖拽**：仅显示 active 轴整圈，隐藏其他轴。

此前为解决“蓝色环 face-on 时断断续续”的问题，我们在 face-on 场景下把半圈分割从 `viewZ` 改为 `viewX`（仍然显示半圈）。  
现在需要调整策略：**与镜头平行（face-on）的环直接显示整圈**，不再显示半环。

> 这对应“方案2”：非拖拽时默认半圈，但 face-on 时该轴显示整圈；拖拽策略不变。

---

## 修改点概览

### 1) 渲染端：face-on 时该轴不裁剪，生成整圈

- **文件**：`GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift`
- **函数**：`makeSkeletonRotationGizmoRingTriangleVertices(...)`

#### Before

- face-on 时使用 **viewX 半圈分割**（避免 viewZ 数值抖动），仍然只显示半环：

```swift
// faceOn -> useViewXSplit = true
clipSegmentToFrontHalf(p0: base0, p1: base1, useViewX: useViewXSplit)
```

#### After

- face-on 时直接显示 **整圈**（不做半圈裁剪）：

```swift
let faceOn = abs(normalView.z) >= faceOnThreshold
let effectiveHalfRingOnly = halfRingOnly && !faceOn

if effectiveHalfRingOnly {
    // 仅非 face-on 场景才执行 viewZ 半圈裁剪
    guard let clipped = clipSegmentToFrontHalf(p0: base0, p1: base1) else { continue }
    ...
} else {
    // face-on 或本就整圈：生成整圈
    ...
}
```

同时 `clipSegmentToFrontHalf` 简化为仅 viewZ 版本（去掉 `useViewX` 参数）。

---

### 2) CPU hit-test：face-on 时命中整圈，非 face-on 才命中半圈

- **文件**：`GameEngine_Ver_1/MotionEditorApp/Runtime/SkeletonEditing/MotionEditorSkeletonGizmoController.swift`
- **函数**：`gizmoHitTestAxis(ray:frame:tubeRadiusModel:viewModel:)`

#### Before

- face-on 时仍然裁剪半圈，只是从 viewZ 改为 viewX 裁剪：

```swift
let useViewXSplit = abs(normalView.z) >= faceOnThreshold
guard let clipped = clipSegmentToFrontHalf(p0: q0, p1: q1, useViewX: useViewXSplit) else { continue }
```

#### After

- face-on 时直接评估整圈 segments；非 face-on 才做 viewZ 半圈裁剪：

```swift
let faceOn = abs(normalView.z) >= faceOnThreshold
if !faceOn {
    guard let clipped = clipSegmentToFrontHalf(p0: p0, p1: p1) else { continue }
    // 仅评估可见半圈
} else {
    // 评估整圈
}
```

同样将 `clipSegmentToFrontHalf` 简化为仅 viewZ 版本，保证命中规则与渲染一致（看得见才可命中；face-on 整圈可命中整圈）。

---

## 完整差异（git diff 摘录）

```diff
diff --git a/GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift b/GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift
@@
-// face-on: use viewX half split; otherwise use viewZ split.
-let centerViewX = centerView4.x
-func clipSegmentToFrontHalf(..., useViewX: Bool) -> ...
+// face-on: show FULL ring; otherwise half-ring by viewZ.
+let centerViewZ: Float = { ... }()
+func clipSegmentToFrontHalf(p0:p1:) -> ...
@@
-let useViewXSplit = faceOn
-if halfRingOnly { clipSegmentToFrontHalf(... useViewX: useViewXSplit) }
+let effectiveHalfRingOnly = halfRingOnly && !faceOn
+if effectiveHalfRingOnly { clipSegmentToFrontHalf(p0:p1:) }
```

```diff
diff --git a/GameEngine_Ver_1/MotionEditorApp/Runtime/SkeletonEditing/MotionEditorSkeletonGizmoController.swift b/GameEngine_Ver_1/MotionEditorApp/Runtime/SkeletonEditing/MotionEditorSkeletonGizmoController.swift
@@
-let centerViewX = centerView4.x
-func clipSegmentToFrontHalf(..., useViewX: Bool) -> ...
+func clipSegmentToFrontHalf(p0:p1:) -> ...
@@
-let useViewXSplit = abs(normalView.z) >= faceOnThreshold
-guard let clipped = clipSegmentToFrontHalf(... useViewX: useViewXSplit) else { continue }
+let faceOn = abs(normalView.z) >= faceOnThreshold
+if !faceOn { clipSegmentToFrontHalf(p0:p1:) } else { /* full ring */ }
```

---

## 验收点（手动）

- **非拖拽**：\n
  - 一般视角：仍然是半圈。\n
  - 环面 face-on：该轴显示整圈，不再出现断续，也不再只显示半圈。\n
- **拖拽中**：仅 active 轴整圈，其他轴隐藏（不受 face-on 影响）。\n
- **交互一致性**：半圈时只命中可见半圈；face-on 整圈时可命中整圈。\n

