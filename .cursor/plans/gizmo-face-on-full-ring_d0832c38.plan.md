---
name: gizmo-face-on-full-ring
overview: 按方案2调整旋转 gizmo：非拖拽时三轴默认半圈，但当某轴环面与镜头近似平行/face-on 时该轴显示整圈；拖拽时仅显示 active 轴整圈并隐藏其他轴。同时同步 CPU hit-test 的可见性规则，保证看得见才命中。
todos:
  - id: update-renderer-face-on-full-ring
    content: Renderer：移除 viewX 分半，face-on 时该轴整圈；非 face-on 才 viewZ 半圈裁剪。
    status: pending
  - id: update-hit-test-face-on-full-ring
    content: Controller：移除 viewX 分半命中，face-on 命中整圈；非 face-on 才 viewZ 半圈裁剪命中。
    status: pending
  - id: lint-and-record
    content: ReadLints 检查并写 commit_records 记录。
    status: pending
isProject: false
---

## 目标行为（方案2）

- **非拖拽（activeAxis == nil）**：
  - 默认：三轴都显示“前半圈”（Blender 风格）。
  - 例外：若某个轴环平面 **face-on**（与镜头平行/正对相机），该轴环改为 **显示整圈**（避免断续，也符合你的新策略）。
- **拖拽中（activeAxis != nil）**：
  - 仅显示 **activeAxis 的整圈**。
  - 其他两轴完全隐藏（保持你当前交互策略）。
- **一致性**：CPU 侧 gizmo hover/press 命中规则与渲染一致：
  - 半圈时只命中可见半圈
  - face-on 整圈时可命中整圈

## 当前代码现状（需要回滚/调整的点）

- 目前为修复断续引入了 face-on 时改用 **viewX 分半**（渲染端与 `gizmoHitTestAxis` 均如此）。
- 你现在要的策略是：face-on 不再半圈，而是 **整圈**。因此需要：
  - 删除/停用 viewX 分半逻辑
  - 将 face-on 分支改为“halfRingOnly=false”

## 改动点

### 1) 渲染端：face-on 时该轴整圈

修改 [GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift](GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift)

- 函数：`makeSkeletonRotationGizmoRingTriangleVertices(...)` 内部的 `addTorus(color:u:v:halfRingOnly:)`
- 逻辑调整：
  - 保留 `faceOnThreshold` 与 `normalView` 计算（判定是否 face-on）
  - 计算 `effectiveHalfRingOnly = halfRingOnly && !faceOn`
  - 若 `effectiveHalfRingOnly == true`：继续走 viewZ 半圈裁剪（clipSegmentToFrontHalf）
  - 若 `effectiveHalfRingOnly == false`：直接生成整圈（不裁剪）
- `clipSegmentToFrontHalf` 简化：不再接受 `useViewX`，只按 viewZ 与 `centerViewZ` 插值裁剪。

### 2) CPU hit-test：同步 face-on 整圈规则

修改 [GameEngine_Ver_1/MotionEditorApp/Runtime/SkeletonEditing/MotionEditorSkeletonGizmoController.swift](GameEngine_Ver_1/MotionEditorApp/Runtime/SkeletonEditing/MotionEditorSkeletonGizmoController.swift)

- 函数：`gizmoHitTestAxis(ray:frame:tubeRadiusModel:viewModel:)` 内的 `scoreForRing(u:v:)`
- 逻辑调整：
  - 保留 `faceOnThreshold`、`normalModel`→`normalView` 判定
  - 若 face-on：对整圈 polyline segments 评估最小 dist2（不做 clip）
  - 否则：按 viewZ 半圈裁剪（clipSegmentToFrontHalf）并只评估可见 segments
- 同时把 `clipSegmentToFrontHalf` 从 `useViewX` 版本改回仅 viewZ 版本。

### 3) 静态检查

- 对上述两文件运行诊断（ReadLints），确保无编译级明显问题。

### 4) 记录变更

- 生成新的 `commit_records/<timestamp>_...md`，记录：
  - 策略从“face-on 用 viewX 半圈”改为“face-on 整圈”的原因
  - 渲染端与 CPU 命中端同步点
  - 关键 diff 片段

## 验收点

- 非拖拽：
  - 一般视角仍是半圈
  - 环面 face-on 时该轴显示整圈且不闪烁
- 拖拽：仅 active 轴整圈，其他轴隐藏
- hover/press：半圈时只命中可见半圈；face-on 整圈时可命中整圈

