---
name: FBX骨架线对齐世界空间
overview: 将 FBX 导入生成的绿色骨架线从 mesh 的 model-space 统一转换到与渲染一致的 world-space（使用同一条 modelMatrix：ModelGlobal * 预览缩放），从而修复“骨架往后倒/连线不贴合”。
todos:
  - id: align-import-bindpose-lines
    content: 在 runFbxImportA2_2A 的 bind-pose skeleton lines 生成处，将 jointPositionsModel 乘以该 mesh 的 modelMatrix（含 preview scale），写入 world-space line batch
    status: pending
  - id: align-tick-animated-lines
    content: 在 tick 的动态骨架线更新处，将 joint translation（model-space）乘以同一 modelMatrix 后再写入 RenderLineVertex.positionWorld
    status: pending
  - id: prevent-phase2-overwrite
    content: 避免 Phase2 skeleton rest lines 覆盖 Phase3 per-mesh skeleton lines（条件化赋值或仅在无 Phase3 数据时才写入）
    status: pending
  - id: manual-verify-a2
    content: 在 MotionEditor 中导入 A2/2A 并切换选择多个 mesh，确认骨架线不再后倒且对齐 mesh
    status: pending
isProject: false
---

## 目标

- 让 MotionEditor 中 **FBX 导入**的绿色骨架线与对应 mesh 在同一坐标空间下显示，不再出现整体“往后倒”、连线错位。

## 根因（已由日志证实）

- `Renderer` 的 `debugLineBatches` 明确按 **world-space** 绘制（只用 `proj * view`），读取 `RenderLineVertex.positionWorld` 作为世界坐标。
- 当前 FBX 导入生成的骨架点（`bindLines.jointPositionsModel`，以及 tick 中从 `palette * inverse(invBind)` 得到的 `globals.columns.3`）都处在 **mesh 的 model-space**，但被直接写入 `positionWorld`。
- 对 `A2/2A#5`，`modelGlobal` 为绕 X 轴 -90° 的旋转（basis 显示 `y=(0,0,1), z=(0,-1,0)`），因此骨架线必然相对 mesh 看起来“向后倒”。

## 实施方案（代码修改点）

### 1) 导入后立即显示的 bind-pose 骨架线：在写入 `RenderLineVertex` 前乘上 mesh 的 `modelMatrix`

- 文件：[GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift](GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift)
- 位置：`runFbxImportA2_2A(...)` 中 `Show bind-pose skeleton lines immediately...` 这一段
- 做法：
  - 取选中条目 `e = fbxPreviewMeshes[s]`
  - 复用 mesh 的摆放矩阵：`modelMatrix = e.modelGlobal * scaleUniform(fbxPreviewMeshScale)`（与 mesh 渲染处一致）
  - 将 `bindLines.jointPositionsModel[p]` / `[j]` 先做点变换 `worldP = modelMatrix * float4(p,1)`，再写入 `RenderLineVertex(positionWorld: worldP, ...)`

### 2) tick 每帧动态骨架线：同样把从 palette 反推得到的 joint 平移乘上 `modelMatrix`

- 文件同上
- 位置：`tick(ctx:)` 中 `Update animated skeleton debug lines from the current palette...` 这一段
- 做法：
  - 当前 `pos` 是 jointGlobal 的 translation（mesh model-space）
  - 用当前选中 mesh 的 `modelMatrix` 将 `pos` 转为 world-space，再写入 `RenderLineVertex.positionWorld`

### 3) 避免 Phase2 Skeleton rest lines 覆盖 Phase3 per-mesh 线（减少“对齐后又被覆盖”的闪烁/混淆）

- 文件同上
- 位置：`runFbxImportA2_2A(...)` 末尾 `Phase 2: extract skeleton (rest pose) and draw debug lines.`
- 做法（择一，推荐 A）：
  - **A（推荐）**：当 Phase3 已抽到 per-mesh skeleton（例如 `!fbxPreviewSkeletonLinesByTempName.isEmpty`）时，不再把 `fbxPreviewSkeletonLines` 设置为 Phase2 的 `skel.jointGlobalRest` 线，避免覆盖掉 per-mesh 线。
  - B：保留 Phase2 线但改为单独的显示通道（需要 UI 开关/多 batch 处理，改动更大）。

## 验收步骤

- 在 MotionEditor：FBX 面板 Run 导入 `A2/2A.fbx`
- 选择 `A2/2A#5 (0-Body-0)`：
  - 绿色骨架线应与 mesh 对齐，不再整体后倒
  - 连线 parent->child 应贴合当前 mesh 的姿态（至少坐标系一致）
- 选择多个 mesh（#0~#12）快速抽查：若各自 `modelGlobal` 不同，骨架线仍应随之正确对齐。

## 影响范围

- 仅影响 MotionEditor 的 FBX 预览骨架线生成（`fbxPreviewSkeletonLines`），不改动 FBX 解析/skin 算法，也不影响 `fbx-nier` 既有 skeleton debug 绘制路径。

