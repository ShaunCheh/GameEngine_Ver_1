---
name: motioneditor-local-gizmo-backhalf-style
overview: 在 Local 朝向模式下，把“背半环”改为可见但弱化（虚线+变暗），降低“gizmo 朝向随镜头转”的错觉；并让 CPU hit-test 支持背半环但保持前半环优先。
todos:
  - id: renderer-backhalf-style
    content: 在 `Renderer.makeSkeletonRotationGizmoRingTriangleVertices` 增加 facingMode 参数，并在 Local+idle 时绘制背半环（变暗+虚线），faceOn/activeAxis 规则保持不变。
    status: completed
  - id: update-renderer-callers
    content: 更新 `Renderer.swift` 两处调用点，把 `item.debugSkeletonGizmoFacingMode` 传入新参数。
    status: completed
  - id: hittest-backhalf-front-priority
    content: 在 `MotionEditorSkeletonGizmoController.gizmoHitTestAxis` 中：Local 模式允许背半环命中但前半环优先，并与渲染虚线一致（背半环跳段）。
    status: completed
  - id: sanity-lints
    content: 对修改文件跑一次 `ReadLints`，确保无编译级问题。
    status: completed
isProject: false
---

# MotionEditor Local 模式背半环可见（方案B）

## 背景与原因定位

- 当前 gizmo 环在非拖拽状态使用“前半环可见”策略：按 `viewModel` 的 view-space Z（相机相关）裁剪半环。
- 即便 `facingMode == .local` 时 gizmo 的基底来自骨骼局部坐标系，**半环裁剪仍会随镜头改变**，视觉上像“朝向在动”。

## 目标行为（按你的确认）

- **仅 Local 模式**启用方案B：前半环保持“实线/正常亮度”，背半环显示为“虚线+变暗”。
- **Screen 模式**保持原行为（仍只显示前半环）。
- **CPU hit-test**：允许命中背半环，但若前/背都满足阈值，**前半环优先**；并尽量与渲染虚线一致（背半环的“空段”不应可点中）。

## 需要修改的关键位置

### 1) 渲染：Local 模式绘制背半环（虚线+变暗）

文件：`GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift`

- 函数：`makeSkeletonRotationGizmoRingTriangleVertices(...)`
- 目前逻辑（关键点）：
  - 非拖拽：`addTorus(... halfRingOnly: true)`，通过 `clipSegmentToFrontHalf` 直接丢弃背半环。

改造要点：

- 在函数签名中显式传入当前 gizmo facing（或布尔开关），例如新增参数：
  - `gizmoFacingMode: RenderGizmoFacingMode`
- 当 `activeAxis == nil` 且 `gizmoFacingMode == .local` 时：
  - 不再“只渲染前半环”，而是对每个 ring segment 做三类处理：
    - **前半环段**：按现有方式生成 triangles（正常颜色）
    - **背半环段**：生成 triangles，但颜色乘以 `backDimFactor`（如 0.35），并做“虚线”
      - 虚线实现建议：对背半环 segment 按 `i` 做步进跳过（例如 `if (i % 2 == 0) { draw } else { skip }`），这样无需 alpha/shader 改动
    - **跨越前/背的段**：在交点处一分为二分别用前/背样式生成
- `faceOn` 情况保持现有策略：**整圈正常显示**（避免 face-on 抖动/闪烁回归）。
- 拖拽（`activeAxis != nil`）保持现有规则：只画 active axis 的整圈，其他轴隐藏（不引入背半环样式）。

涉及调用点（需要同步更新参数）：

- `Renderer.swift` 主 pass 调用 `makeSkeletonRotationGizmoRingTriangleVertices` 的两处：
  - 约 `L1531`（main pass）
  - 约 `L1826`（overlay pass）
  - 在这里把 `item.debugSkeletonGizmoFacingMode` 传入。

### 2) 命中：Local 模式允许背半环命中（前半环优先）

文件：`GameEngine_Ver_1/MotionEditorApp/Runtime/SkeletonEditing/MotionEditorSkeletonGizmoController.swift`

- 函数：`gizmoHitTestAxis(...)` 内 `scoreForRing(...)`
- 目前逻辑：`!faceOn` 时只对“前半环”做 `clipSegmentToFrontHalf`，背半环直接不参与。

改造要点：

- 当 `facingMode == .local` 且 `activeAxis == nil`（或直接不依赖 activeAxis，因为 hit-test 本就由 runtime 控制）：
  - 在 `!faceOn` 分支中同时计算：
    - `bestFrontDist2`
    - `bestBackDist2`（背半环按同样的分割标准 viewZ > centerViewZ）
  - 虚线一致性：背半环计算时同样跳过部分 segment（与渲染 `dashStride` 一致），避免点中“空段”。
  - 返回时采用“前半环优先”策略：
    - 若 `bestFrontDist2 < hitRadius2`，直接用前半环
    - 否则若 `bestBackDist2 < hitRadius2`，用背半环
- `facingMode == .screen` 保持原逻辑（仍只算前半环）。
- `faceOn` 继续算全环（与渲染一致）。

## 验证点（手动观察）

- Local 模式：转动相机时环的轴方向不变；只会看到“前实后虚”的分界随镜头变化（这是预期提示），不再像环整体在转。
- Screen 模式：保持之前的半环显示。
- 点击测试：
  - 点击前半环应更容易命中；
  - 点击背半环可命中，但仅在前半环未命中的情况下触发（前优先）。

## 影响面评估

- 不改 shader/vertex 格式（用“颜色变暗 + segment 跳过”实现虚线），风险低。
- 需要确保渲染与 hit-test 使用同一套 dash 参数（建议在两处以常量保持一致，或在 controller 内复用参数值）。

