---
name: Gizmo annulus->torus tube
overview: 把旋转 gizmo 的三轴环从平面 annulus（三角形环带）改为 3D torus tube（圆管环），并按“近似屏幕恒定粗细”的策略计算 tubeRadius（model space），同时同步更新 CPU hit-test band 以匹配新的几何粗细。
todos:
  - id: renderer-torus
    content: "Renderer: annulus 改为 torus tube（含屏幕恒定粗细 tubeRadius 推导），更新两处调用点"
    status: pending
  - id: cpu-hit-test-band
    content: "MotionEditor: gizmoHitTestAxis band 按 tubeRadiusModel 对齐（同一套投影估算）"
    status: pending
  - id: lint-check
    content: ReadLints + 目视回归（轴粗细一致、hover/drag 命中）
    status: pending
isProject: false
---

## 目标

- 将 `Renderer` 中旋转 gizmo 的环几何从 **annulus（平面环带）**改为 **torus tube（3D 圆管环）**，避免在当前视角下出现“某一轴环看起来很粗、另外两轴很细”的观感。
- 粗细策略：按你的选择，做 **近似屏幕恒定粗细**（通过投影估算 pixelsPerModel，在 MODEL space 推回 tubeRadius）。
- 网格精度：按你的选择，默认 **ringSegments=64，tubeSides=12**。
- 同步更新 MotionEditor 的 CPU 环命中 band，使交互命中范围与新 tube 形状一致。

## 现状关键代码

- 现有 annulus 实现：
  - `[GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift](GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift)`
  - 函数：`makeSkeletonRotationGizmoRingTriangleVertices(...)`（当前 `addRing` 生成 annulus segment，使用 `ringHalfWidth`）
- MotionEditor 环命中（CPU）：
  - `[GameEngine_Ver_1/MotionEditorApp/Runtime/SkeletonEditing/MotionEditorSkeletonGizmoController.swift](GameEngine_Ver_1/MotionEditorApp/Runtime/SkeletonEditing/MotionEditorSkeletonGizmoController.swift)`
  - 函数：`gizmoHitTestAxis(...)` 内 `band = max(0.01, frame.radius * 0.18)`（需要与新 tube 粗细对齐）

## 设计要点

### 1) torus tube 顶点生成（MODEL space）

对每个环（X/Y/Z）在其环平面基底 `u,v` 上生成 torus：

- `rDir(t) = normalize(u*cos(t) + v*sin(t))`
- `normal = normalize(cross(u,v))`（环平面法线）
- `pos(t,s) = center + rDir(t)*radius + (rDir(t)*cos(s) + normal*sin(s)) * tubeRadius`

并按 `ringSegments` 与 `tubeSides` 组成 quad -> 2 triangles。

### 2) 近似屏幕恒定粗细（tubeRadius 计算）

由于 tubeRadius 需要在 MODEL space，且不同视角/距离下要保持像素粗细稳定：

- 在 `Renderer.drawRectPass` 已知 `viewModel`、`proj`、viewport 宽高。
- 在 gizmo 生成函数里：
  - 取 gizmo `center`，分别投影 `center` 与 `center + rightModel*1` 到屏幕像素，得到 `pixelsPerModel`。
  - `tubeRadiusModel = desiredHalfWidthPx / max(1e-6, pixelsPerModel)`。
  - 对 tubeRadiusModel 做 clamp（避免极远极近时过细/过粗）。

> `rightModel` 可以用 `invViewModel.columns.0.xyz`（与现有 screen-facing basis 的做法一致）。

### 3) CPU hit-test band 对齐

- 把 `MotionEditorSkeletonGizmoController.gizmoHitTestAxis` 的 `band` 从“按半径比例”改为“按 tubeRadiusModel 推导”。
- 复用同一套 `pixelsPerModel` 估算（同样使用 `lens/viewMatrix/modelMatrix/vpRect` 投影），从而在 iOS/macOS 上命中范围和渲染粗细一致。

## 实施步骤

1. **Renderer：新增 torus tube 生成函数并替换 annulus**
  - 修改 `[GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift](GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift)`：
    - 将 `makeSkeletonRotationGizmoRingTriangleVertices` 改为生成 torus tube（或新建 `makeSkeletonRotationGizmoTorusTriangleVertices` 并替换调用）。
    - 调整函数签名以接收 `viewModel`、`proj`、viewport 像素宽高（用于 tubeRadius 计算）。
    - 在两处调用点（主 pass 与 overlay solids pass）补充传参。
2. **MotionEditor：CPU 环命中 band 与 tube 粗细对齐**
  - 修改 `[GameEngine_Ver_1/MotionEditorApp/Runtime/SkeletonEditing/MotionEditorSkeletonGizmoController.swift](GameEngine_Ver_1/MotionEditorApp/Runtime/SkeletonEditing/MotionEditorSkeletonGizmoController.swift)`：
    - 为 `gizmoHitTestAxis` 计算 tubeRadiusModel（同样用投影估算 pixelsPerModel）。
    - 用 `band = max(minBand, tubeRadiusModel * k)`（k≈1.2~1.8）替代 `radius*0.18`。
3. **验证与回归**
  - 观察三轴环在常见视角下的观感：红/绿/蓝不再出现明显“一个粗两个细”。
  - iOS + macOS：hover/drag 命中范围与可见 tube 粗细一致。
  - 跑一次 `ReadLints` 覆盖改动文件。

## 受影响文件

- `GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift`
- `GameEngine_Ver_1/MotionEditorApp/Runtime/SkeletonEditing/MotionEditorSkeletonGizmoController.swift`

