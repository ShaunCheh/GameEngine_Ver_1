---
name: gizmo_rotate_joint_drag
overview: 实现“拖动旋转 gizmo 环→旋转选中 joint 的 local 旋转（影响子树）→实时更新 skinned mesh”的交互；支持拖动模式（增量/绝对）可切换，并支持按 Shift 角度吸附。
todos:
  - id: add-gizmo-drag-config
    content: 在 SkeletonViewer 增加 gizmo 拖动模式（delta/absolute）与 Shift 吸附配置，并接入 DebugMenu。
    status: pending
  - id: pose-and-palette
    content: 实现 bindLocal 缓存、extraLocalRot 状态、globalAnimated 递推与 jointMatricesModel 写回 world.ragdolls。
    status: pending
  - id: gizmo-hit-and-drag
    content: 实现 gizmo 三环 CPU 命中、drag 角度计算（增量/绝对）与吸附，并在 dragging 时更新 palette。
    status: pending
  - id: input-conflict
    content: 在 gizmo dragging 期间屏蔽 CameraControllerSystem 的 orbit 输入，完成 press/drag/release 状态机。
    status: pending
  - id: verify
    content: 手动验证：拖动环旋转 joint、mesh 跟随、Shift 吸附、模式切换、相机不串扰。
    status: pending
isProject: false
---

## 目标与行为定义

- **按下并拖动 gizmo 的 X/Y/Z 环**，对“当前选中 joint”施加 **local 旋转**（影响子树）。
- **mesh 实时跟随变化**：更新 `world.ragdolls.jointMatricesModel[ownerEntity]`，让 `Renderer` 使用显式 skinning palette。
- **拖动模式可切换**：
  - **增量式**（默认）：按帧用拖动增量更新旋转。
  - **绝对式**：用“当前鼠标角度相对按下角度”的差值计算旋转。
- **角度吸附**：按住 Shift（keyCode 56/60）以固定步长（例如 15°）吸附。

## 关键现状（与实现对齐）

- Gizmo 的画法在 `Renderer.makeSkeletonRotationGizmoLineVertices(...)`：
  - **中心**是 parent 与 joint 的中点（`center=(posJ+posP)/2`），
  - **半径**是 `boneLen*0.35` 并 clamp 到 [0.06,0.18]，
  - **环平面**分别是 joint local 的 YZ/XZ/XY。
- `RenderItem.jointMatricesModel` 会覆盖 `skinningMode == .restPose` 的默认 palette；`RenderGatherSystem` 从 `world.ragdolls.jointMatricesModel[id]` 取显式 palette。

## 实现方案（文件与核心改动）

### 1) 在 SkeletonViewer 增加 gizmo 交互状态 + DebugMenu 配置

- 文件：`GameEngine_Ver_1/Runtime/Scenes/Nier2BSkeletonViewerScene.swift`
- 增加：
  - `enum GizmoDragMode { case delta, absolute }`（DebugMenu `selectOne` 切换）
  - `snapStepDegrees`（固定 15°，或做成可调数值但先写死）
  - `DragState`：记录 activeAxis、按下时的参考向量/角度、起始关节旋转、累计角度、已应用吸附角等。

### 2) 维护“骨架姿态状态”并生成显式 skinning palette

- 在 `Nier2BSkeletonViewerScene` 内缓存 skeleton 绑定数据（从 `GltfSkeletonDebugLoader.SkeletonDebugData`）：
  - `jointBindGlobalsModel`
  - `inverseBindMatrices`
  - 由 bindGlobals 推导并缓存 `bindLocal[j] = inv(globalBind[parent]) * globalBind[j]`（root 为 globalBind）
- 维护 `extraLocalRot[j]: simd_quatf`（初始 identity，只对被编辑 joint 写入）
- Palette 生成：
  - `localAnimated[j] = bindLocal[j] * rotation(extraLocalRot[j])`
  - `globalAnimated[root] = localAnimated[root]`
  - `globalAnimated[child] = globalAnimated[parent] * localAnimated[child]`
  - `jointMatricesModel[j] = globalAnimated[j] * inverseBind[j]`
- 写回：`world.ragdolls.jointMatricesModel[ownerEntity] = jointMatricesModel`
  - 这样 mesh、骨架 debug、gizmo 都会用“当前姿态”。

### 3) Gizmo 环命中（CPU）与拖动角度计算

- 命中：在鼠标按下时（left press edge），对 3 个环做 hit test，选中最接近的一个。
  - 计算当前 joint 的 `globalAnimated[j]`（无编辑时可用 bindGlobals）。
  - 复用 Renderer 的规则计算 `center/radius`（保证视觉与交互一致）。
  - 构造 MODEL-space ray（你已有 CPU picking 的 unproject 逻辑，可抽成复用函数）。
  - 将 ray 变换到 gizmo 局部：`rayLocal = inverse(gizmoFrame) * rayModel`，其中 gizmoFrame 的原点为 `center`，轴为 joint 的正交化 basis（与 Renderer 2456~2525 行一致）。
  - 对每个 axis：求 ray 与对应平面交点（X环：x=0；Y环：y=0；Z环：z=0），算平面内半径 `rHit`，若 `abs(rHit - radius) <= band` 判定命中。
- 拖动：
  - **增量式**：每帧计算当前交点向量与上一帧向量的夹角 \Delta\theta，更新 `extraLocalRot[selected]`。
  - **绝对式**：用“当前向量相对按下向量”的角度 \theta，旋转 = `startRot * Rot(axis, theta)`。
  - **Shift 吸附**：将 \theta 或累计角做 `round(theta/snapStep)*snapStep`，并用“已应用角”避免抖动。
- 冲突处理：
  - 当 gizmo dragging 时，**屏蔽相机 orbit 的输入**（将传给 `CameraControllerSystem.step` 的 `pointerDeltaPx` 置 0，或直接跳过 step）。

### 4) 鼠标事件边沿与状态机

- 在 `Nier2BSkeletonViewerScene.update(input:viewportRectPxTopLeft:)` 内增加 macOS-only：
  - 维护 `prevPressedMouseButtons` 以得到 left press/release edge（和你在 `SceneStackGameInstance` 里的做法一致）。
  - press：若命中某环 → 进入 dragging；否则保持现有相机控制。
  - drag：若 dragging → 计算角度/更新 palette。
  - release：退出 dragging。

### 5) 可视化反馈（最小但有效）

- 继续复用已有的“命中骨骼段高亮”“Pick HUD”。
- （可选增强）在 overlay 上显示当前 activeAxis 与累计角度/吸附角，便于调试。

## 受影响文件

- `GameEngine_Ver_1/Runtime/Scenes/Nier2BSkeletonViewerScene.swift`（主实现：drag 状态、CPU hit test、姿态+palette 写回、DebugMenu 选项、输入冲突处理）
- （可能复用）`GameEngine_Ver_1/SimdMath.swift` 的旋转矩阵工具（已存在 `simd_float4x4.rotation(quat)`）

## 验证步骤

- 选中某 joint（CPU picking 默认）。
- 点击 gizmo 的某个环并拖动：
  - gizmo 旋转轴应保持 joint local 轴语义。
  - mesh 顶点应实时随拖动变化（palette 更新生效）。
- 按住 Shift 拖动：角度以 15° 递增吸附。
- DebugMenu 切换拖动模式：增量/绝对两种模式都可用。
- Gizmo dragging 时，相机不应被同时 orbit（输入冲突已被屏蔽）。

