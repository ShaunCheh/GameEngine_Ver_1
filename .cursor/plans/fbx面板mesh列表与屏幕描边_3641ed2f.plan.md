---
name: FBX面板Mesh列表与屏幕描边
overview: 在 MotionEditor 的 FBX 面板新增“已加载 mesh 列表”与选中态，并在渲染端对选中 mesh 叠加红色屏幕空间描边（穿透遮挡，默认 2px）。
todos:
  - id: toolstate_mesh_list_and_select_event
    content: 在 MotionEditorToolState 增加 FBX mesh 列表与选中项；在 MotionEditorToolEvent 增加 fbxPreviewSelectMesh(index:) 事件
    status: pending
  - id: runtime_sync_list_and_outline_request
    content: 在 MotionEditorPhase1Runtime：导入后同步列表到 ToolState；消费选择事件；在 RenderFrame 中下发 outline 请求（mesh+modelMatrix）
    status: pending
  - id: ui_ios_mesh_table
    content: iOS FBX 面板加入 UITableView 列表，点击行 enqueue 选择事件，并通过 ToolState 回调刷新选中态
    status: pending
  - id: ui_macos_mesh_table
    content: macOS FBX 面板加入 NSTableView 列表，同步选中态与点击选择
    status: pending
  - id: renderer_outline_mask_and_pass
    content: Renderer 增加 outlineMaskTexture 与 mask pass + fullscreen outline pass（红色 2px，穿透遮挡）
    status: pending
  - id: shaders_mask_and_outline
    content: Shaders.metal 增加 fragment_mask 与 fullscreen outline shader（邻域检测输出红色）
    status: pending
  - id: build_and_smoke_check
    content: 跑 macOS Debug 构建并手动验证：列表选中切换 + 描边可见 + UI overlay 不被覆盖
    status: pending
isProject: false
---

## 目标与验收

- **UI**：FBX 面板新增一个可滚动的“已加载 mesh 列表”，点击行可选中并保持选中态。
- **渲染**：选中 mesh 在屏幕上叠加 **红色轮廓线（屏幕空间描边）**，**穿透遮挡**，粗细 **2px**。
- **联动**：导入 FBX 后列表自动刷新；切换选中项立即更新描边对象。

## 现状复用点（不会推翻架构）

- **ToolState/ToolEvent**：已有 `MotionEditorToolState` 队列与 UI observer（例如 `onFbxPreviewScaleChanged`）。见：
  - `GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolState.swift`
  - `GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolEvents.swift`
- **Renderer 离屏渲染基础设施**：已有 GPU picking 的 offscreen RGBA8 + depth target 创建与缓存，可复用同样模式给 outline mask。见：
  - `GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift`（`getOrCreatePickTargets(...)` 等）
- **Metal shader 单文件**：`SharedHost/Rendering/Shaders.metal`，可在此新增 mask 与 outline 的 shader。

## 数据流（方案一实现形态）

```mermaid
flowchart TD
  uiPanel["FBX面板UI"] --> toolState["ToolState: mesh列表+选中项"]
  uiPanel --> toolEvent["ToolEvent: 选择提交"]
  toolEvent --> runtime["MotionEditorPhase1Runtime"]
  runtime --> renderFrame["RenderFrame: outline请求"]
  renderFrame --> renderer["Renderer: maskPass+outlinePass"]
```

## 方案细化（按模块拆）

### 1) ToolState：承载 mesh 列表与选中项

- 在 `MotionEditorToolState` 增加：
  - `fbxPreviewMeshList: [FbxPreviewMeshListItem]`（供 UI 展示：`displayName/resourceName/tris/modelName` 等）
  - `fbxPreviewSelectedMeshIndex: Int?`
  - observer：`onFbxPreviewMeshListChanged`、`onFbxPreviewSelectedMeshChanged`
- 在 `MotionEditorToolEvent` 增加一个带 payload 的事件：
  - `case fbxPreviewSelectMesh(index: Int)`（UI 点击行时 enqueue）

### 2) Runtime：导入后填充列表；消费选中事件；把选中 mesh 下发给 Renderer

- 修改 `MotionEditorPhase1Runtime`：
  - FBX 导入完成后，把当前 `fbxPreviewMeshes` 映射为 ToolState 的列表项并触发回调。
  - 消费 `.fbxPreviewSelectMesh(index:)`：更新 Runtime 内部的 `selectedIndex`（并同步 ToolState 的 selected）。
  - `makeFrame(...)` 生成 `RenderFrame` 时额外挂入 outline 请求（选中 mesh 的 `RenderMeshResource.fbxTemp(name:)` + 对应 `modelMatrix`）。

> 说明：当前 preview mesh 的 `modelMatrix` 已在 Runtime 可得（`modelGlobal * scaleUniform(fbxPreviewMeshScale)`），直接提供给 Renderer 用于 mask pass。

### 3) UI：在 FBX 面板加入原生列表控件

- iOS：`MotionEditorFbxImportPanelView_iOS.swift`
  - 在现有 stack（title / 按钮行 / scaleRow / status / logTextView）里，在 logTextView 之前插入 `UITableView`。
  - dataSource 来自 ToolState 的 `fbxPreviewMeshList`；`didSelectRowAt` enqueue `fbxPreviewSelectMesh(index:)`。
  - 订阅 `onFbxPreviewMeshListChanged`/`onFbxPreviewSelectedMeshChanged`，在主线程刷新 table 与选中高亮。
- macOS：`MotionEditorFbxImportPanelView_macOS.swift`
  - 插入 `NSTableView` + `NSScrollView`，同样订阅 ToolState 回调刷新。

### 4) Renderer：新增“mask pass + outline pass”（穿透遮挡）

- 扩展渲染输入：
  - 在 `GameEngine_Ver_1/SharedHost/Rendering/RenderFrame.swift` 给 `RenderFrame` 增加可选字段（例如 `outline: RenderOutlineRequest?`），包含：
    - `mesh: RenderMeshResource`
    - `modelMatrix: simd_float4x4`
    - `color: SIMD3<Float>`（固定红色）
    - `thicknessPx: Int`（固定 2）
- 在 `Renderer.swift`：
  - 复用 picking 的模式缓存一张 `outlineMaskTexture (RGBA8)`（尺寸=drawable size）。
  - **mask pass**：只渲染选中 mesh 到 `outlineMaskTexture`（clear 为 0，绘制为 1）。
    - 因为选择了“穿透遮挡”，mask pass 不需要与主场景深度对齐。
  - **outline pass**：在 drawable 上画一个 fullscreen triangle，shader 采样 mask 的邻域（2px 半径）做边缘检测/膨胀，在边缘输出红色并 alpha blend。
  - outline pass 的执行时机：主 3D 绘制与 debug lines 后、UI overlay 前（保证 UI 不被描边覆盖）。

### 5) Shaders：新增 mask + outline shader

- 修改 `SharedHost/Rendering/Shaders.metal`：
  - `fragment_mask`：输出固定 `float4(1,1,1,1)`（写入 mask）。
  - `vertex_fullscreen` + `fragment_outline`：采样 mask（texture0），按 thickness 做邻域检测输出红色。

## 风险与边界

- 由于选择“穿透遮挡”，轮廓会在任何情况下显示在最上层（符合你本次选择；若未来需要“仅可见轮廓”，再加深度对齐/深度 prepass）。
- Outline 采用 RGBA8 mask + 邻域检测，成本与屏幕分辨率相关；但 MotionEditor 场景一般可控，且仅对 1 个选中 mesh 生效。

## 验收步骤

- 导入 `A2/2A.fbx` 后：FBX 面板出现 mesh 列表，行数与日志里的 extractedMeshes 一致。
- 点击任意行：
  - 列表行高亮（选中态）
  - 画面中对应 mesh 出现 **红色屏幕描边（2px，穿透遮挡）**
  - 切换行时描边对象即时切换。
