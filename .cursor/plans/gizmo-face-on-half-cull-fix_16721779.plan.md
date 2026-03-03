---
name: gizmo-face-on-half-cull-fix
overview: 用方案B（法线夹角判定）修复半圈裁剪导致的蓝环断续：当环面接近正对相机时改用稳定的 viewX 分半；并同步 CPU gizmo hit-test 的可见性裁剪规则，保证看得见才命中。
todos:
  - id: renderer-face-on-split
    content: 在 Renderer 的 addTorus 半圈裁剪中加入 normalView.z 的 face-on 判定；face-on 时改用 viewX 分半裁剪。
    status: completed
  - id: hit-test-face-on-split
    content: 在 gizmoHitTestAxis 同步相同 face-on 判定与 viewX/viewZ 分半裁剪，仅对可见 segments 做命中评估。
    status: completed
  - id: lint-check
    content: 对两处改动文件跑 ReadLints，确认无明显编译级问题。
    status: completed
isProject: false
---

## 目标

- 解决“拖动镜头时蓝色环断断续续”的视觉问题。
- 维持既定行为：
  - 非拖拽：三轴环默认半圈显示（Blender 风格）。
  - 拖拽：仅 activeAxis 显示整圈，其他轴隐藏。
- **方案B（更根因）**：当某轴环的环平面几乎正对相机（face-on）时，viewZ 分半不适定；改为使用更稳定的 **viewX 分半**，仍只显示半圈但不闪烁。
- **一致性**：CPU gizmo hover/press 命中只在“可见半圈”上生效，并与渲染使用同一套 face-on 判定与分半方式。

## 关键原因（对应当前实现）

- 当前半圈裁剪使用 `viewZ <= centerViewZ` 判定前半圈。
- 对于 screen-facing 的 Z 环（XY 平面）在某些视角下，环上点的 viewZ 与 centerViewZ 几乎相等，浮点抖动导致 segment 在前/后半圈之间反复翻转，被裁成极短段并跳过 → 断续。

## 实现改动

### 1) 渲染端（修复断续的根本）

修改 [GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift](GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift) 的 `makeSkeletonRotationGizmoRingTriangleVertices`：

- 在 `addTorus(..., halfRingOnly: true)` 内：
  - 计算环平面法线 `normalModel = normalize(cross(uu, vv))`（已有 `normal` 变量）。
  - 变换到 view：`normalView = normalize((float3x3(viewModel)) * normalModel)`。
  - **face-on 判定**：`abs(normalView.z) >= faceOnThreshold`（建议阈值 0.95，可注释说明可调）。
  - 若 face-on：半圈分割改用 **viewX**：判定 `pView.x <= centerView.x`，并对跨边界段用 viewX 线性插值裁剪。
  - 否则：沿用当前 viewZ 分割（`pView.z <= centerView.z`）。
- activeAxis 分支保持现状（active 画整圈，其他不画）。

### 2) CPU hit-test 端（保证“看得见才命中”）

修改 [GameEngine_Ver_1/MotionEditorApp/Runtime/SkeletonEditing/MotionEditorSkeletonGizmoController.swift](GameEngine_Ver_1/MotionEditorApp/Runtime/SkeletonEditing/MotionEditorSkeletonGizmoController.swift) 的 `gizmoHitTestAxis(ray:frame:tubeRadiusModel:)`：

- 为每个轴 ring（X: u=frame.y,v=frame.z；Y: u=frame.x,v=frame.z；Z: u=frame.x,v=frame.y）：
  - 用 `viewModel = viewMatrix * modelMatrix` 计算 `centerView`。
  - 计算 `normalModel = normalize(cross(u,v))`，再算 `normalView`。
  - 若 face-on：仅评估满足 `pView.x <= centerView.x` 的可见半圈 segments（跨边界段按 viewX 插值裁剪）。
  - 否则：按 `pView.z <= centerView.z` 做半圈裁剪与评估。
- 距离评估仍用现有 `closestRaySegment`，但只对“裁剪后的可见 segments”求最小 dist2。

## 受影响文件

- [GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift](GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift)
- [GameEngine_Ver_1/MotionEditorApp/Runtime/SkeletonEditing/MotionEditorSkeletonGizmoController.swift](GameEngine_Ver_1/MotionEditorApp/Runtime/SkeletonEditing/MotionEditorSkeletonGizmoController.swift)

## 验收点

- 拖动镜头时，蓝色环不再出现断断续续（face-on 时仍显示半圈但稳定）。
- hover/点击只能命中可见半圈（看不见的半圈不高亮/不触发起拖）。
- 红/绿/蓝在非 face-on 视角仍按 viewZ 半圈规则表现，保持 Blender 风格。

## 可选调参（如需要）

- `faceOnThreshold`：默认 0.95；若仍抖动可提高到 0.98，若过早触发 viewX 分半可降低到 0.90。

