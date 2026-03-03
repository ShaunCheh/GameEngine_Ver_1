---
name: motioneditor-gizmo-half-ring-visibility
overview: 实现 Blender 风格旋转 gizmo：非拖拽时三轴环只显示前半圈；拖拽某轴时只显示该轴整圈并隐藏另外两轴，同时保证 CPU hit-test 与渲染规则一致。
todos:
  - id: render-half-ring-cull
    content: 在 `Renderer.makeSkeletonRotationGizmoRingTriangleVertices` 实现前半圈裁剪；activeAxis 时只画 active 整圈并隐藏其他轴。
    status: pending
  - id: hit-test-sync-cull
    content: 在 `MotionEditorSkeletonGizmoController.gizmoHitTestAxis` 同步前半圈裁剪逻辑（含跨边界段插值裁剪），保证看得见才点得中。
    status: pending
  - id: validate-behavior
    content: 手动验证：未拖拽半圈显示；拖拽仅 active 整圈；hover/press 与可见弧一致。
    status: pending
isProject: false
---

## 目标行为

- **未拖拽（activeAxis == nil）**：红/绿/蓝三轴环都只显示“朝向相机的前半圈”，背半圈不生成/不绘制（Blender 风格减少遮挡）。
- **拖拽中（activeAxis != nil）**：
  - **仅显示 activeAxis 的整圈**（完整 360°）。
  - **隐藏另外两轴的环**。
- **一致性**：CPU 侧 gizmo 命中（hover / press 起拖）只命中“可见的那半圈”，做到“看得见才点得中”。

## 现状对齐（关键代码点）

- Gizmo 环网格生成：`Renderer.makeSkeletonRotationGizmoRingTriangleVertices(...)` 在 [GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift](GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift)（当前用 `addTorus` 生成三轴整圈 torus tube）。
- Gizmo 命中：`MotionEditorSkeletonGizmoController.gizmoHitTestAxis(...)` 在 [GameEngine_Ver_1/MotionEditorApp/Runtime/SkeletonEditing/MotionEditorSkeletonGizmoController.swift](GameEngine_Ver_1/MotionEditorApp/Runtime/SkeletonEditing/MotionEditorSkeletonGizmoController.swift)（当前对整圈 polyline 做 ray-to-segment 最短距离）。
- 运行时状态：`MotionEditorPhase1Runtime` 已通过 `RenderItem.debugGizmoActiveAxis/debugGizmoHotAxis` 驱动渲染高亮。

## 方案 1（CPU 侧统一裁剪）实现要点

### A) 渲染侧：按视角裁剪“前半圈”

在 `makeSkeletonRotationGizmoRingTriangleVertices` 内：

- 计算 `centerViewZ`：`centerView = viewModel * float4(center,1)`。
- 对每个环段（参数 t0->t1）：计算中心线端点 `base0/base1` 的 `viewZ`。
- **前/后判定**：以 `baseViewZ <= centerViewZ` 作为“前半圈”（右手 view space，前方 z 更小/更负时该判定成立；最终以实际渲染验证为准）。
- 段裁剪策略（保证边界干净）：
  - 若两端都在前：保留整段。
  - 若两端都在后：丢弃整段。
  - 若一前一后：用 `viewZ` 线性插值求交点（`z==centerViewZ`）得到 `tClip`，将该段裁成只剩前侧一部分，再生成该“短段”的 torus tube。
- **activeAxis 特例**：
  - `activeAxis != nil` 时：只调用一次 `addTorus` 生成 active 环，且不做半圈裁剪。
  - 另外两轴完全不生成。

### B) 命中侧：按相同规则裁剪可命中段

在 `gizmoHitTestAxis(ray:frame:tubeRadiusModel:)`：

- 当前是对整圈 `segs=64` 的 polyline segments 计算 ray-segment 距离。
- 改为与渲染一致的“前半圈 segments 集合”：
  - 计算 `centerViewZ`（用 `viewMatrix*modelMatrix` 变换到 view）。
  - 对每个 segment (p0->p1) 同样判断前后，必要时对跨边界段做一次线性裁剪（用 viewZ 插值生成 clipped endpoint）。
  - 只对“可见段”做距离评估。

### C) 角度计算是否需要裁剪

- `gizmoAngleAtPointerPx` 用于拖拽过程中角度更新，拖拽时我们显示整圈且不依赖 hover 命中，因此**无需裁剪**。
- hover/press 起拖阶段由 `gizmoHitTestAxis` 约束“只在可见半圈触发”。

## 需要改动的文件

- [GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift](GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift)
  - `makeSkeletonRotationGizmoRingTriangleVertices`：
    - 实现“前半圈裁剪”逻辑
    - activeAxis 特例：仅画 active 环、并画整圈
- [GameEngine_Ver_1/MotionEditorApp/Runtime/SkeletonEditing/MotionEditorSkeletonGizmoController.swift](GameEngine_Ver_1/MotionEditorApp/Runtime/SkeletonEditing/MotionEditorSkeletonGizmoController.swift)
  - `gizmoHitTestAxis(ray:frame:tubeRadiusModel:)`：
    - 同步“前半圈裁剪 + 边界插值裁剪”

## 验收方式

- 未拖拽：三轴环始终各显示半圈（镜头绕行时可见半圈跟随相机更新）。
- 拖拽红环：仅红环显示整圈，绿/蓝环隐藏。
- hover/点击：只能命中可见弧段，看不见的半圈不会高亮/起拖。

## 风险与回滚点

- 若 viewZ 判定方向与实际坐标系相反，只需将判定翻转（`>=` vs `<=`）即可。
- 边界裁剪若出现细小裂缝，可先退化为“跳过跨边界段”（实现简单但边界略锯齿），后续再补插值裁剪。

