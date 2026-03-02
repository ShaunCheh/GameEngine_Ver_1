# 20260302_211715_fix_gizmo_torus_hit_test

## 背景 / 问题

在将旋转 gizmo 的环从 **annulus（平面圆环）**改为 **torus tube（3D 管状圆环）**之后，出现命中不稳定的现象：  
鼠标看似停在红色环上，但 **不高亮、不选中**；按下拖动时仍然触发 **Orbit Camera** 而不是旋转红色环。

推测原因是：CPU hit-test 仍使用“**在环平面上做半径差**”的近似方式，而 torus tube 的几何是有厚度的 3D 管体，该近似在透视/遮挡/落点位于 tube 前后表面时更容易漏判。

## 修改目标

- **让 CPU 命中逻辑与 torus tube 的实际几何更一致**：通过计算“指针射线到环中心线（circle centerline）的最短距离”进行命中判断。
- 命中成功后，能稳定驱动：
  - hover 高亮（`ringHotAxis`）
  - press + drag 进入 gizmo ring drag（而不是 orbit camera）

## 修改点（Before / After）

### 1) CPU 命中：从“平面投影半径差”改为“射线到中心线最短距离”

- **文件**：`GameEngine_Ver_1/MotionEditorApp/Runtime/SkeletonEditing/MotionEditorSkeletonGizmoController.swift`
- **函数**：`private func gizmoHitTestAxis(ray:frame:tubeRadiusModel:)`

#### Before（平面近似：投影到环平面 + 半径差）

```diff
// 旧逻辑要点：
// - 取 ray 上一个“靠近中心”的点 hit
// - 投影到 ring plane 得到 vPlane
// - rHit = |vPlane|
// - 判断 |rHit - frame.radius| <= band 即命中
//
// 该方式对 torus tube（3D 管体）更容易漏判：
// - 鼠标落在 tube 的前/后表面时，rHit 与中心线半径差可能变大
// - 透视下“看起来在环上”不代表投影半径差足够小
```

#### After（更贴近 torus：射线到环中心线最短距离）

```diff
// 新逻辑要点：
// - 将 ring centerline（圆）用 polyline（64 段）近似成线段集合
// - 对每条线段，计算 ray(t>=0) 与 segment(u∈[0,1]) 的最近点距离
// - 取最小距离作为该轴 ring 的命中分数
// - 用 tubeRadiusModel 推导 hitRadius（命中容差），做阈值判定
```

#### 精确代码差异（来自当前工作区 `git diff`）

```diff
diff --git a/GameEngine_Ver_1/MotionEditorApp/Runtime/SkeletonEditing/MotionEditorSkeletonGizmoController.swift b/GameEngine_Ver_1/MotionEditorApp/Runtime/SkeletonEditing/MotionEditorSkeletonGizmoController.swift
index 66d86a9..32df6f0 100644
--- a/GameEngine_Ver_1/MotionEditorApp/Runtime/SkeletonEditing/MotionEditorSkeletonGizmoController.swift
+++ b/GameEngine_Ver_1/MotionEditorApp/Runtime/SkeletonEditing/MotionEditorSkeletonGizmoController.swift
@@ -359,31 +359,77 @@ final class MotionEditorSkeletonGizmoController {
     }
 
     private func gizmoHitTestAxis(ray: (ro: SIMD3<Float>, rd: SIMD3<Float>), frame: GizmoFrame, tubeRadiusModel: Float) -> GizmoAxis? {
+        // For torus tube, a robust hit-test is the minimal distance between the pointer ray and the ring centerline.
+        // We approximate the circle as a polyline and compute closest distance to each segment.
         let ro = ray.ro
         let rd = ray.rd
 
-        // Match torus tube visual thickness approximately.
-        let band: Float = max(0.01, tubeRadiusModel * 1.6)
-
-        func test(axis: GizmoAxis, normal: SIMD3<Float>) -> Float? {
-            // Stable hit: closest point on ray to center, projected into ring plane.
-            let t = max(0, simd_dot(rd, (frame.center - ro)))
-            let hit = ro + rd * t
-            let v = hit - frame.center
-            let vPlane = v - normal * simd_dot(normal, v)
-            let rHit = simd_length(vPlane)
-            let diff = abs(rHit - frame.radius)
-            if diff <= band { return diff }
-            return nil
+        let tubeR = max(0.006, tubeRadiusModel)
+        let hitRadius = max(0.012, tubeR * 1.25)
+        let hitRadius2 = hitRadius * hitRadius
+
+        let segs = 64
+        let twoPi = Float.pi * 2
+
+        @inline(__always)
+        func clamp01(_ x: Float) -> Float { max(0, min(1, x)) }
+
+        /// Returns minimal distance^2 between ray (t>=0) and segment (u in [0,1]) and the corresponding t,u.
+        @inline(__always)
+        func closestRaySegment(ro: SIMD3<Float>, rd: SIMD3<Float>, a: SIMD3<Float>, b: SIMD3<Float>) -> (t: Float, u: Float, dist2: Float) {
+            let d2 = b - a
+            let e = simd_dot(d2, d2)
+            if e < 1e-12 {
+                let w = a - ro
+                let t = max(0, simd_dot(rd, w))
+                let p = ro + rd * t
+                let diff = p - a
+                return (t, 0, simd_dot(diff, diff))
+            }
+
+            var u = clamp01(simd_dot(d2, (ro - a)) / e)
+            var t: Float = 0
+            for _ in 0..<2 {
+                let q = a + d2 * u
+                t = max(0, simd_dot(rd, (q - ro)))
+                let p = ro + rd * t
+                u = clamp01(simd_dot(d2, (p - a)) / e)
+            }
+
+            let q = a + d2 * u
+            let p = ro + rd * t
+            let diff = p - q
+            return (t, u, simd_dot(diff, diff))
+        }
+
+        @inline(__always)
+        func scoreForRing(u: SIMD3<Float>, v: SIMD3<Float>) -> Float {
+            var best: Float = .greatestFiniteMagnitude
+            for i in 0..<segs {
+                let t0 = (Float(i) / Float(segs)) * twoPi
+                let t1 = (Float(i + 1) / Float(segs)) * twoPi
+                let c0 = cosf(t0), s0 = sinf(t0)
+                let c1 = cosf(t1), s1 = sinf(t1)
+                let p0 = frame.center + (u * (c0 * frame.radius) + v * (s0 * frame.radius))
+                let p1 = frame.center + (u * (c1 * frame.radius) + v * (s1 * frame.radius))
+                let c = closestRaySegment(ro: ro, rd: rd, a: p0, b: p1)
+                if c.dist2 < best { best = c.dist2 }
+            }
+            return best
         }
 
-        var best: (axis: GizmoAxis, score: Float)? = nil
-        if let s = test(axis: .x, normal: frame.x) { best = (axis: .x, score: s) }
-        if let s = test(axis: .y, normal: frame.y) {
-            if best == nil || s < best!.score { best = (axis: .y, score: s) }
+        // X ring: YZ plane; Y ring: XZ plane; Z ring: XY plane.
+        let d2x = scoreForRing(u: frame.y, v: frame.z)
+        let d2y = scoreForRing(u: frame.x, v: frame.z)
+        let d2z = scoreForRing(u: frame.x, v: frame.y)
+
+        var best: (axis: GizmoAxis, d2: Float)? = nil
+        if d2x < hitRadius2 { best = (axis: .x, d2: d2x) }
+        if d2y < hitRadius2 {
+            if best == nil || d2y < best!.d2 { best = (axis: .y, d2: d2y) }
         }
-        if let s = test(axis: .z, normal: frame.z) {
-            if best == nil || s < best!.score { best = (axis: .z, score: s) }
+        if d2z < hitRadius2 {
+            if best == nil || d2z < best!.d2 { best = (axis: .z, d2: d2z) }
         }
         return best?.axis
     }
 
```

## 备注

- 本次修改仅调整 **CPU 命中**，不改动渲染（torus tube mesh）本身。
- 命中阈值由 `tubeRadiusModel` 推导（`hitRadius`），后续如果需要更“宽松/更严格”，可以优先调 `hitRadius` 的系数（当前为 `tubeR * 1.25`）。

