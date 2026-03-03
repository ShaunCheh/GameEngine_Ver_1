20260303_130655_fix_gizmo_half_ring_front_facing_sign

## 目标

修复 gizmo 环“前半环/背半环”的判定方向：让高亮的那一半是**冲着 camera（更靠近 camera）**的半边，而不是“顺着 camera 指向（更远离 camera）”的半边。

该修复必须同时覆盖：

- **渲染侧**：半环裁剪（以及 Local 模式下“背半环虚线+变暗”的前/背分类）
- **命中侧**：CPU hit-test 的前/背分类与 `clipSegmentToFrontHalf(...)` 逻辑

## 背景：RH view space 的 z 符号约定

项目的相机约定（`lookAtRH` / `perspectiveRH_ZO`）明确写了：

- 在 **view space** 中，**镜头前方的物体 z 为负**。
- “更靠近 camera”意味着 **z 更大（更接近 0）**。

因此，“camera-facing/near half”的正确判定应为：

\[
z \\ge centerViewZ
\]

而不是 `z <= centerViewZ`。

## 修改前（错误行为）

### 1) 渲染侧：把 `z <= centerViewZ` 视为“前半环”

文件：`GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift`  
函数：`makeSkeletonRotationGizmoRingTriangleVertices(...)` -> `clipSegmentToFrontHalf(...)`

```swift
// 功能：判断某点是否属于“前半环”
// 旧实现：把 z 更小（更负、更远）当成前半环，导致高亮半边“顺着 camera 指向”。
let f0 = z0 <= centerViewZ
let f1 = z1 <= centerViewZ
```

同样的问题也存在于 Local 模式 full ring 路径对 segment 的前/背分类（用于背半环虚线/变暗样式）：

```swift
let front0 = z0 <= centerViewZ
let front1 = z1 <= centerViewZ
```

### 2) 命中侧：同样用 `z <= centerViewZ` 做前半环裁剪与前/背分类

文件：`GameEngine_Ver_1/MotionEditorApp/Runtime/SkeletonEditing/MotionEditorSkeletonGizmoController.swift`  
函数：`gizmoHitTestAxis(...)` -> `clipSegmentToFrontHalf(...)` / Local 模式前背分类

```swift
let f0 = z0 <= centerViewZ
let f1 = z1 <= centerViewZ
// ...
let front0 = z0 <= centerViewZ
let front1 = z1 <= centerViewZ
```

## 修改后（正确行为）

### 1) 渲染侧：用 `z >= centerViewZ` 判定“更靠近 camera 的半边”

文件：`GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift`  
函数：`makeSkeletonRotationGizmoRingTriangleVertices(...)` -> `clipSegmentToFrontHalf(...)`

```diff
// 功能：在 RH view space 中，“更靠近 camera”意味着 z 更大（更接近 0）
-let f0 = z0 <= centerViewZ
-let f1 = z1 <= centerViewZ
+let f0 = z0 >= centerViewZ
+let f1 = z1 >= centerViewZ
```

并同步修正 Local 模式 full ring 路径的前/背分类（背半环虚线/变暗样式用）：

```diff
-let front0 = z0 <= centerViewZ
-let front1 = z1 <= centerViewZ
+let front0 = z0 >= centerViewZ
+let front1 = z1 >= centerViewZ
```

### 2) 命中侧：同样翻转到 `z >= centerViewZ`（保证与渲染一致）

文件：`GameEngine_Ver_1/MotionEditorApp/Runtime/SkeletonEditing/MotionEditorSkeletonGizmoController.swift`  
函数：`gizmoHitTestAxis(...)`

```diff
-let f0 = z0 <= centerViewZ
-let f1 = z1 <= centerViewZ
+let f0 = z0 >= centerViewZ
+let f1 = z1 >= centerViewZ
```

Local 模式前/背分类同步：

```diff
-let front0 = z0 <= centerViewZ
-let front1 = z1 <= centerViewZ
+let front0 = z0 >= centerViewZ
+let front1 = z1 >= centerViewZ
```

## 结果

- 高亮（前实线）半边将对应 **更靠近 camera** 的那一半（“冲着 camera”）。
- 渲染与 CPU hit-test 对“前/背”判定完全一致，避免出现“看见的是前半环但点中逻辑在背半环”等不一致问题。

