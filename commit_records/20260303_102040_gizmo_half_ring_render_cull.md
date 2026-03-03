# 20260303_102040_gizmo_half_ring_render_cull

## 背景 / 目标

参考 Blender 的旋转 gizmo 表现，希望达到：

- **非拖拽**：红/绿/蓝三轴环各自只显示面向相机的“前半圈”，减少遮挡。
- **拖拽中**：仅显示正在拖拽的轴（`activeAxis`）的**整圈**，并隐藏另外两轴。

本次修改只覆盖 **渲染端（mesh 生成）**：让 `Renderer` 生成 torus tube 时完成“半圈裁剪/仅 active 整圈”。

> 注：CPU hit-test 同步裁剪（保证看得见才命中）将作为后续紧跟的修改。

---

## 修改点

### 文件与函数

- **文件**：`GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift`
- **函数**：`private static func makeSkeletonRotationGizmoRingTriangleVertices(...)`

### Before（总是三轴整圈）

```swift
// Renderer.makeSkeletonRotationGizmoRingTriangleVertices(...)
// Rotation around local X: ring in YZ plane.
addTorus(color: colX, u: y, v: z)
// Rotation around local Y: ring in XZ plane.
addTorus(color: colY, u: x, v: z)
// Rotation around local Z: ring in XY plane.
addTorus(color: colZ, u: x, v: y)
```

### After（Blender 风格：半圈裁剪 + active 整圈且隐藏其他轴）

核心思路：

- 用 `viewModel` 将环中心 `center` 变换到 view space，得到 `centerViewZ`。
- 对每个 ring segment（`base0 -> base1`），计算两端点的 viewZ：
  - 若都在“前半圈”：保留
  - 若都在“后半圈”：丢弃
  - 若跨越边界：用 viewZ 线性插值裁剪到 `z == centerViewZ` 的交点，保留前侧部分
- 若 `activeAxis != nil`：只生成 activeAxis 的整圈；不生成其他轴

---

## 完整差异（git diff 摘录）

```diff
diff --git a/GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift b/GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift
index 3ea1298..04277f1 100644
--- a/GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift
+++ b/GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift
@@ -2556,8 +2556,44 @@
+        // Blender-style visibility:
+        // - When NOT dragging: show only the camera-facing half ring (reduces occlusion).
+        // - When dragging (activeAxis != nil): show only the active axis as a full ring, hide others.
+        let centerViewZ: Float = { ... }()
+        func clipSegmentToFrontHalf(p0:p1:) -> (SIMD3<Float>, SIMD3<Float>)? { ... }
@@
-        func addTorus(color: SIMD3<Float>, u: SIMD3<Float>, v: SIMD3<Float>) {
+        func addTorus(color: SIMD3<Float>, u: SIMD3<Float>, v: SIMD3<Float>, halfRingOnly: Bool) {
@@
+                if halfRingOnly {
+                    // clip base0->base1 to front half, then build tube quads
+                    ...
+                    continue
+                }
@@
-        addTorus(color: colX, u: y, v: z)
-        addTorus(color: colY, u: x, v: z)
-        addTorus(color: colZ, u: x, v: y)
+        if let a = activeAxis {
+            switch a {
+            case .x: addTorus(..., halfRingOnly: false)
+            case .y: addTorus(..., halfRingOnly: false)
+            case .z: addTorus(..., halfRingOnly: false)
+            }
+        } else {
+            addTorus(..., halfRingOnly: true) // X/Y/Z all half
+        }
```

