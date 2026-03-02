---
name: motioneditor-true-bone-hit-test
overview: 用方案 A1 实现与 `rods3D` 渲染一致的“真相交”骨骼命中（Ray vs 圆柱+端盖），并通过枚举在原生面板中切换策略（预留 B/C，不实现）。
todos:
  - id: add-strategy-enum-tools
    content: 在 `MotionEditorToolState` 增加骨骼 picking 策略字段/事件/监听，并定义 `MotionEditorBonePickingStrategy` 枚举（预留 B/C）。
    status: pending
  - id: implement-a1-ray-capped-cylinder
    content: 在 `MotionEditorSkeletonGizmoController` 实现 Ray–capped-cylinder 交测试，并在 `cpuPick...` 路径按策略选择 A1。
    status: pending
  - id: panel-ui-toggle
    content: 在 iOS/macOS 原生 gizmo 面板新增 segmented/popup 控件切换策略（B/C 标为 reserved 或禁用）。
    status: pending
  - id: runtime-wire-up
    content: 在 `MotionEditorPhase1Runtime` 读取 tools 中的策略，点击时使用对应 picking；扩展 PickDbg 日志打印策略。
    status: pending
  - id: sanity-checks
    content: 验证编译通过；在典型角度下点击骨骼能选中；切换策略不崩溃。
    status: pending
isProject: false
---

## 目标

- 将 MotionEditor 的骨骼点击选中从“中心线距离阈值近似”升级为 **真正相交测试**：Ray 与 `RenderDebugSkeletonStyle.rods3D` 所显示的骨骼实体（圆柱侧面 + 可选端盖）相交。
- 在 **原生 gizmo 面板（iOS/macOS）**新增一个 picking 策略切换控件（segmented 或 popup），通过枚举切换：
  - 已实现：A1 `rayCappedCylinder`（本次实现）
  - 预留但不实现：B `triangleMesh`，C `gpuPick`
- 命中半径：按你选择 **严格匹配渲染 rod 半径**（不做额外像素膨胀）。

## 当前现状（对齐代码）

- 骨骼渲染样式：`RenderDebugSkeletonStyle.rods3D(radiusModel:sides:capped)`，渲染端生成网格见 [GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift](GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift) 的 `makeSkeletonRodTriangleVertices(...)`。
- 现 CPU picking：在 [GameEngine_Ver_1/MotionEditorApp/Runtime/SkeletonEditing/MotionEditorSkeletonGizmoController.swift](GameEngine_Ver_1/MotionEditorApp/Runtime/SkeletonEditing/MotionEditorSkeletonGizmoController.swift) 的 `cpuPickJointIndexDetailed(...)` 使用 `closestRaySegment` + 半径阈值（近似）。

## 设计

- **新枚举**：`MotionEditorBonePickingStrategy`
  - `.rayCappedCylinder`（A1）
  - `.triangleMesh_reserved`（B 预留）
  - `.gpuPick_reserved`（C 预留）
- **工具状态扩展**：在 `MotionEditorToolState` 增加 `bonePickingStrategy`（线程安全读写 + UI 监听），并新增事件（如 `.bonePickingStrategyChanged(...)`），由面板驱动。
- **Runtime 读取策略**：`MotionEditorPhase1Runtime.tick()` 从 `ctx.tools` 读取当前策略，在点击边缘时调用对应 picking 函数。

## A1 实现细节（Ray vs Capped Cylinder）

- 输入：
  - `ro, rd`：由 `invMVP` 反投影得到的 MODEL 空间射线（继续复用 `cpuPickJointIndexDetailed` 里的构造方式）。
  - 骨骼段：`a`(parent) 与 `b`(child)（使用 `SkeletonLines.jointPositionsModel` 经过 palette 变换后的当前姿态位置）。
  - 半径：严格按渲染逻辑：`r = min(radiusModel, len * 0.45)`；是否 capped 取自 `skeletonStyle.rods3D(..., capped: Bool)`。
- 相交测试：
  - **侧面**：将 ray 分解为轴向/径向分量，解二次方程 p_\perp + t d_\perp^2 = r^2，过滤 t>=0 且轴向坐标 y\in[0,len]。
  - **端盖**（若 capped）：ray 与平面（法线为轴向 `w`）求交，再判断平面内半径 \le r。
  - 取最小正 `t` 作为该骨骼段的命中；再在全骨架中取最小 `t` 命中的 child joint index（与现语义一致）。
- 退化处理：
  - 极短骨骼段（len 很小）跳过。
  - ray 与轴近似平行时（`|d_perp|` 或 `|dot(rd,w)|` 很小）走相应分支避免除零。

## UI：面板加入策略切换

- iOS：在 [GameEngine_Ver_1/MotionEditorApp/UI/iOS/MotionEditorGizmoPanelView_iOS.swift](GameEngine_Ver_1/MotionEditorApp/UI/iOS/MotionEditorGizmoPanelView_iOS.swift) 增加 `UISegmentedControl`（例如 `A1 / B(reserved) / C(reserved)`）。B/C 置灰或标注 Reserved；切换时向 `MotionEditorToolState` 发送事件/写入策略。
- macOS：在 [GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorGizmoPanelView_macOS.swift](GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorGizmoPanelView_macOS.swift) 增加 `NSSegmentedControl` 或 `NSPopUpButton`，同样写入策略。

## 日志与诊断

- 保留现有 `[PickDbg]` miss 日志（含 `closestJoint/dist/radius/cam`*），并补充打印当前 `strategy`，便于对比 A1 与近似法差异。
- 在 Debug 下可选再加一个“命中类型”字段（side/cap）用于验证。

## 验收点

- 在原来容易 miss 的相机角度下，点击绿色 rod 表面能稳定选中（严格几何一致，不依赖半径 slack）。
- 切换到 B/C（reserved）时：不 crash，明确回退到 A1 或提示 reserved（按实现选择）。

## 风险与备选

- 若严格几何相交仍感觉边缘难点：后续可把 A1 里半径做一个可配置像素膨胀（你当前选择不做）。
- 若性能问题（hover 高频）：将 A1 的实现保持 O(bones) 且不分配内存；必要时只在 press-edge 做相交（当前就是 press-edge）。

