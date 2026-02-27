---
name: palette_only_cpu_picking_overlay
overview: 将 `Nier2BSkeletonViewerScene` 的 CPU picking 与屏幕空间骨骼段高亮/编号从“restPose jointMatricesRestPose”切换为“仅使用当前 palette（world.ragdolls.jointMatricesModel）”，并在 palette 缺失时自动初始化一份等价 rest pose 的 palette（由 bindTRS+invBind 计算得到）。
todos:
  - id: add-palette-init-helper
    content: 在 Nier2BSkeletonViewerScene 添加 ensureEditPaletteInitializedIfNeeded()，保证 palette 始终存在且只来源于 bindTRS+invBind+extra
    status: pending
  - id: cpu-pick-use-palette-only
    content: 修改 cpuPickJointIndex(...)：删除 restPose 路径，改为仅用 palette 计算 segment 端点并做 ray/segment 距离测试
    status: pending
  - id: overlay-use-palette-only
    content: 修改 buildOverlayUI(ctx:)：删除 restPose jointPosModel，改为仅用 palette 端点位置投影绘制高亮/编号
    status: pending
  - id: add-commit-record
    content: 在 commit_records/ 新增 markdown 记录此次“CPU picking/overlay 仅用 palette + palette 初始化”的修改前后与关键代码
    status: pending
isProject: false
---

## 目标

- CPU picking 与 overlay 高亮/编号 **只使用当前 palette**（`world.ragdolls.jointMatricesModel[ownerEntity]`），不再引用 `skel.jointMatricesRestPose`。
- 当 palette 尚不存在时，自动生成并写入一份初始 palette（等价 rest pose，但来源是 `bindGlobals/bindLocalTRS + invBind` 计算），保证一进入场景就能正确点击/高亮。

## 现状与根因定位（已确认）

- `cpuPickJointIndex(...)` 目前用 `skel.jointMatricesRestPose` 去变换 `jointBindPositionsModel`，所以编辑后骨骼可视位置变化时，CPU picking 仍停在旋转前位置。
- `buildOverlayUI(...)` 也写死使用 `skel.jointMatricesRestPose`，导致屏幕空间高亮/编号停在旋转前。
- `Renderer` 侧画 rods 和 GPU picking 都优先用 `item.jointMatricesModel`（来自 `world.ragdolls.jointMatricesModel`），因此 CPU 路径与渲染路径产生分叉。

关键片段（仅作为定位引用）：

```swift
// GameEngine_Ver_1/Runtime/Scenes/Nier2BSkeletonViewerScene.swift
// cpuPickJointIndex(): 当前使用 skel.jointMatricesRestPose
let jm = skel.jointMatricesRestPose
```

```swift
// GameEngine_Ver_1/Runtime/Scenes/Nier2BSkeletonViewerScene.swift
// buildOverlayUI(): 当前使用 skel.jointMatricesRestPose
let jm = skel.jointMatricesRestPose
```

## 实施方案

### 1) 在 Scene 内提供“仅基于 palette 的 jointPosModel”统一入口

在 `Nier2BSkeletonViewerScene` 新增一个小工具函数（或闭包构造器），在 MODEL space 输出当前骨骼端点位置：

- 输入：`jointIndex`
- 输出：`SIMD3<Float>`
- 数据来源：只取 `world.ragdolls.jointMatricesModel[ownerEntity]`（count 匹配才用）
- 计算方式：与 `Renderer.makeSkeletonRodTriangleVertices` 一致：
  - `p_bind = skel.jointBindPositionsModel[i]`
  - `p_current = palette[i] * float4(p_bind,1)`

这样 CPU picking 与 overlay 都能复用同一套位置来源，避免再出现“一边在用 restPose，一边在用 palette”。

### 2) palette 缺失时自动初始化（你选择的行为）

新增 `ensureEditPaletteInitializedIfNeeded()`：

- 触发点：
  - `update(...)` 每帧（轻量检查）
  - 或者在 `setSelectedSkeletonBone(...)`、`cpuPickJointIndex(...)`、`buildOverlayUI(...)` 入口处调用（更局部）
- 逻辑：
  - `ensureSkeletonDebugLoadedIfNeeded()`
  - `ensureEditPoseCaches()`（确保 `cachedBindLocalTRS` 和 `cachedExtraLocalRot` 有值；extra 默认为 identity）
  - 若 `world.ragdolls.jointMatricesModel[ownerEntity]` 不存在或 count 不匹配，则调用 `rebuildPaletteAndWriteToWorld()` 写入初始 palette

该初始 palette 与 rest pose 等价，但不会读取 `jointMatricesRestPose` 数组。

### 3) 修改 CPU picking：只用 palette 端点位置

在 `cpuPickJointIndex(...)`：

- 删除/不再使用：
  - `let jm = skel.jointMatricesRestPose`
  - `useJM` / `jointPosModel` 的 restPose 路径
- 改为：
  - 先 `ensureEditPaletteInitializedIfNeeded()`
  - 用 palette 计算 `a,b` 端点位置后再做 ray-segment 最近距离测试
- palette 不可用时（理论上会被初始化）：返回 `nil`

### 4) 修改 overlay 高亮/编号：只用 palette 端点位置

在 `buildOverlayUI(ctx:)`：

- 删除/不再使用：
  - `let jm = skel.jointMatricesRestPose`
  - `useJM` / restPose jointPosModel
- 改为：
  - `ensureEditPaletteInitializedIfNeeded()`
  - 用 palette 计算 segment 的 `a,c` 端点位置，投影到屏幕绘制高亮线段/端点圆

### 5) 自检点

- 旋转大腿后：
  - 点击旋转后的大腿/小腿 rods 位置能正确选中
  - overlay 高亮线段与 3D rods 位置一致
- 初始未编辑时：
  - picking/overlay 正常工作（因为 palette 会被自动初始化）

### 6) 记录变更

按你现有流程在 `commit_records/` 新增一份 markdown：包含

- 修改前后行为
- CPU picking/overlay 改动点
- palette 初始化策略
- 关键代码片段（标注文件路径/函数名，并给必要功能性注释）

## 影响文件

- `GameEngine_Ver_1/Runtime/Scenes/Nier2BSkeletonViewerScene.swift`
  - `cpuPickJointIndex(...)`
  - `buildOverlayUI(ctx:)`
  - 新增 `ensureEditPaletteInitializedIfNeeded()` 和 palette 版 `jointPosModel` 工具

## 风险与规避

- **风险**：palette 与 rods 端点位置的定义（`palette * bindPos`）并非“关节 global translation”，但它与 Renderer rods/picking 的生成方式一致；目标是让 CPU picking/overlay 与可视 rods 完全对齐。
- **规避**：严格复用 Renderer 的端点计算方式，避免出现“骨骼显示和 picking 不一致”。