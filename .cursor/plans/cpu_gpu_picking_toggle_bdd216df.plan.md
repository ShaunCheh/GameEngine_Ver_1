---
name: cpu_gpu_picking_toggle
overview: 为骨架选择增加 CPU picking 备选实现，并保留现有 GPU picking；在 SkeletonViewer 的 DebugMenu 中提供可切换选项，CPU 模式下直接在 Scene 侧用射线-胶囊体（骨骼段）相交计算 jointIndex。
todos:
  - id: add-backend-toggle
    content: 在 `Nier2BSkeletonViewerScene` 增加 CPU/GPU picking 切换（DebugMenu selectOne + 状态字段）。
    status: pending
  - id: implement-cpu-picking
    content: 在 `Nier2BSkeletonViewerScene` 实现模型空间射线 + 射线-骨骼段胶囊命中，返回 child jointIndex。
    status: pending
  - id: route-by-backend
    content: 在 `SceneStackGameInstance` 根据 backend 分流：CPU 直接计算并写回 hovered/selected；GPU 保持现有 requestPick。
    status: pending
  - id: verify-behavior
    content: 用段编号/段高亮 + Pick HUD 对比 GPU/CPU 命中一致性，并确认 CPU 模式下不再发起 GPU pick 请求。
    status: pending
isProject: false
---

## 目标

- **保留现有 GPU picking**（离屏 ID buffer + readback）。
- **新增 CPU picking**（不依赖 GPU readback），并在 `Nier2BSkeletonViewerScene` DebugMenu 中提供 **GPU/CPU 切换选项**。
- CPU picking 的“命中语义”与当前骨骼段显示一致：**以 child jointIndex 代表骨骼段（parent→child）**。

## 当前链路入口（需要改动的触发点）

- 点击/悬停 pick 请求发起点：`GameEngine_Ver_1/Runtime/SceneStackGameInstance.swift`（`ctx.requestPick(RenderPickRequest(... kind: .click/.hover))`）。
- GPU picking 执行与解码：`GameEngine_Ver_1/Rendering/Renderer.swift`（picking pass + readback）。
- Scene 侧状态写回：`Nier2BSkeletonViewerScene.setSelectedSkeletonBone(_:)` + `setHoveredPickJointIndex(_:)`。

## CPU picking 设计

- **输入**：`positionPxTopLeft`（窗口像素）、`viewportRectPxTopLeft`（主视口）、相机 `lens + orbitRig.viewMatrix`、角色 `modelMatrix`。
- **几何**：与 GPU picking 同源：`GltfSkeletonDebugLoader.SkeletonDebugData` 的
  - `jointBindPositionsModel`
  - `jointMatricesRestPose`（用于把 joint 点变到 rest pose 下的 MODEL 空间位置，保持与 Renderer picking 路径一致）
- **命中体**：每个骨骼段（parent→child）视为 **胶囊体（capsule）**，半径取与 GPU picking 一致的规则：
  - `minR=0.02`
  - 若显示风格是 `.rods3D(radiusModel)` / `.octahedral3D(radiusModel)` 则 `max(minR, radiusModel)`，否则 `minR`
- **算法**：
  - 由屏幕像素生成一条**模型空间射线**（使用 `PerspectiveLens` 的 `perspectiveRH_ZO` / Metal Z=[0,1] 约定）：
    - 计算 NDC：
      - x_{ndc}=2*((px-vp.x)/vp.w)-1
      - y_{ndc}=1-2*((py-vp.y)/vp.h)
      - z_{near}=0, z_{far}=1
    - `invMVP = inverse(P*V*M)`，分别 unproject near/far 得到 `rayOrigin`、`rayDir`
  - 遍历段 `i`（child），计算射线与段胶囊的**最小距离**（用“射线-线段最近点”+ 半径阈值），选择 `tRay` 最小的命中作为结果。

## 切换选项（DebugMenu）

- 在 `GameEngine_Ver_1/Runtime/Scenes/Nier2BSkeletonViewerScene.swift` 增加：
  - `enum DebugPickBackend { case gpu, cpu }`
  - DebugMenu `selectOne`：`GPU Picking` / `CPU Picking`

## 触发逻辑改造（核心）

- 在 `SceneStackGameInstance.tickFrame(ctx:)`：
  - 若 top scene 是 `Nier2BSkeletonViewerScene` 且 pickBackend==`.cpu`：
    - **不调用** `ctx.requestPick`（避免 GPU 读回开销/干扰）
    - 直接调用 `viewer.cpuPickJointIndex(atPx:viewportRect:)` 得到 `jointIndex?`
    - click：`viewer.setSelectedSkeletonBone(jointIndex)`
    - hover：`viewer.setHoveredPickJointIndex(jointIndex)`
  - 若 pickBackend==`.gpu`：维持现有逻辑不变。

## HUD/高亮兼容

- CPU 模式下：
  - 继续使用 `setHoveredPickJointIndex` / `setSelectedSkeletonBone` 驱动段高亮与 gizmo。
  - （可选增强）把 CPU 结果也写入现有 Pick HUD 显示（例如新增一行 `backend=cpu chosen=...`），避免“HUD 只有 GPU 结果”。

## 需要修改的文件

- `GameEngine_Ver_1/Runtime/Scenes/Nier2BSkeletonViewerScene.swift`
  - 增加 pick backend 状态 + DebugMenu 选项
  - 增加 `cpuPickJointIndex(atPx:viewportRectPxTopLeft:)`（射线构建 + 段胶囊命中）
- `GameEngine_Ver_1/Runtime/SceneStackGameInstance.swift`
  - 根据 backend 分流：GPU 走 `ctx.requestPick`，CPU 直接调用 scene 计算并写回
- （可能复用）`GameEngine_Ver_1/SimdMath.swift` 或在 scene 内新增小工具函数
  - 最近点计算/射线构建（优先放 scene 内，避免全局污染）

## 验证方式

- DebugMenu 切换 GPU/CPU 后：
  - hover/click 对同一骨骼段的命中应一致（用 Pick HUD + 段高亮验证）
  - CPU 模式下不应再出现 GPU readback 相关日志/延迟（如果开启 hover）
  - CPU 模式下旋转相机后命中应随几何变化，而不是固定跳到相邻段

