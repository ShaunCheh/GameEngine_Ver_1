---
name: Mesh显示面板重构
overview: 在 macOS 工具条新增独立 `Mesh` 面板，并把 `Shading/Lighting/Backface Culling` 从 `FBX` 专属状态提升为按 `PreviewSource` 保存的通用显示状态；同时保留 iOS 与旧 FBX API 的兼容层，分阶段迁移 runtime 和面板绑定。
todos:
  - id: display-state-model
    content: 在 MotionEditorToolState 中引入按 PreviewSource 存储的 PreviewDisplayState，并保留 FBX 兼容包装 API
    status: pending
  - id: generic-display-events
    content: 在 MotionEditorToolEvents 与 runtime 中接入通用 display commit 事件，同时兼容旧 FBX commit 事件
    status: pending
  - id: runtime-active-source
    content: 把 MotionEditorPhase1Runtime 的 shading/backface/lighting 全部切到 active-source display state
    status: pending
  - id: macos-mesh-toolbar
    content: 为 macOS toolbar/layout/shell 增加 Mesh sidebar tool 与 panel container 路由
    status: pending
  - id: macos-mesh-panel
    content: 实现 MotionEditorMeshPanelView_macOS，并把 Shading/Lighting/Backface 控件迁入新面板
    status: pending
  - id: fbx-panel-compat
    content: 精简 macOS FBX 面板并保留 iOS/旧 FBX API 的兼容路径
    status: pending
  - id: verification
    content: 验证 macOS 面板切换、source 级状态隔离、GLB 默认光照不回退，以及 iOS 编译兼容
    status: pending
isProject: false
---

# Mesh 面板与显示状态重构计划

## 目标

- 在 macOS 左侧工具条新增独立 `Mesh` 面板，交互形态与现有 `FBX`、`GLB`、`Gizmo` 一致。
- 把 `Shading`、`Lighting`、`Backface Culling` 从 `FBX` 面板内部控件，提升为按 `PreviewSource` 存储的通用 `PreviewDisplayState`。
- 本轮默认范围：macOS 新增 `Mesh` 面板；iOS 不新增 `Mesh` UI，只保留兼容 API 与现有 `FBX` 面板行为。
- `PreviewSource` 继续只表达资产来源（`glb` / `fbx`）；`Mesh` 是新的 sidebar tool，不是新的 source。

## 现状锚点

- [GameEngine_Ver_1/MotionEditorApp/Engine/MotionEditorLayoutState.swift](GameEngine_Ver_1/MotionEditorApp/Engine/MotionEditorLayoutState.swift)：当前 `MotionEditorSidebarTool` 只有 `.gizmo` / `.glb` / `.fbx`。
- [GameEngine_Ver_1/MainShell/Platforms/macOS/MainShellViewController_macOS.swift](GameEngine_Ver_1/MainShell/Platforms/macOS/MainShellViewController_macOS.swift)：`currentSidebarPanelContainer(for:)` 决定当前只挂一个侧栏 panel。
- [GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolState.swift](GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolState.swift)：已经有 `activePreviewSource` 和按 source 分开的 `meshList / selectedMesh / log`，但 `Shading / Lighting / Backface` 仍是 `fbxPreview*` 顶层字段。
- [GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift](GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift)：`shading`、`backface` 已部分 source-aware，但组帧仍直接取 `fbxPreviewLightingRig()`，这是必须拆掉的核心耦合点。

## 目标数据流

```mermaid
flowchart LR
    toolbar["Toolbar<br/>Mesh"] --> sidebarTool["MotionEditorSidebarTool.mesh"]
    sidebarTool --> mainShell["MainShellViewController_macOS"]
    mainShell --> meshPanel["MotionEditorMeshPanelView_macOS"]
    meshPanel --> toolState["MotionEditorToolState<br/>PreviewDisplayState(source)"]
    fbxPanel["MotionEditorFbxImportPanelView_macOS"] --> compatApi["FBX 兼容 API"]
    iosPanel["MotionEditorFbxImportPanelView_iOS"] --> compatApi
    compatApi --> toolState
    toolState --> runtime["MotionEditorPhase1Runtime"]
    runtime --> renderer["RenderItem / RenderLightingRig / Renderer"]
```



## 实施步骤

1. 在 [GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolState.swift](GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolState.swift) 引入通用显示模型：新增 `PreviewShadingMode`、`PreviewLightingPreset`、`PreviewDisplayState`，并按 `PreviewSource` 保存；默认值显式种子为 `fbx = solidSmooth + boostedHeadlight + backfaceOn`、`glb = solidSmooth + boostedHeadlight + backfaceOn`，保证 GLB 现有观感不靠隐式分支维持。
2. 在同一文件增加 generic API：`getPreviewDisplayState(source:)`、`setPreviewDisplayState(_:source:)` 以及字段级便捷方法；同时保留 `get/set/onFbxPreviewShadingMode`、`...LightingPreset`、`...BackfaceCullingEnabled` 这组旧接口，全部 forward 到 `.fbx`，用于 iOS 和旧 FBX 面板兼容。
3. 在 [GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolEvents.swift](GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolEvents.swift) 增加通用 display commit 事件（建议 `previewDisplayStateCommit(source:)`）；旧的 `fbxPreviewShadingModeCommit`、`fbxPreviewLightingPresetCommit`、`fbxPreviewBackfaceCullingCommit` 先保留，并在 runtime 中并入同一套刷新路径，保证迁移期两套 UI 都能工作。
4. 在 [GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift](GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift) 切到 generic display state：新增 `activePreviewDisplayState()` / `activePreviewLightingRig()`，用它们替换当前 `activePreviewShadingMode()`、`activePreviewBackfaceCullingEnabled()` 的硬编码分支，并把组帧里的 `fbxPreviewLightingRig()` 改成 active-source lighting；`Run`、`Scale`、`Skeleton Editable`、`Test Pose`、pose persistence 等 FBX 专属逻辑保持不动。
5. 在 [GameEngine_Ver_1/MotionEditorApp/Engine/MotionEditorLayoutState.swift](GameEngine_Ver_1/MotionEditorApp/Engine/MotionEditorLayoutState.swift) 为 `MotionEditorSidebarTool` 新增 `.mesh`；在 [GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorToolbarView_macOS.swift](GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorToolbarView_macOS.swift) 增加 `meshButton`、按钮状态同步与点击回调。
6. 在 [GameEngine_Ver_1/MainShell/Platforms/macOS/MainShellViewController_macOS.swift](GameEngine_Ver_1/MainShell/Platforms/macOS/MainShellViewController_macOS.swift) 增加 `meshPanelContainer`、`ensureMeshPanelContainer(for:)`、`currentSidebarPanelContainer(for:)` 的 `.mesh` 分支，以及 `terminateEditorEngine()` 的清理逻辑；`Mesh` tool 只切 panel，不改 `activePreviewSource`，它应始终编辑“当前 active source 的显示状态”。
7. 新建 [GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorMeshPanelView_macOS.swift](GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorMeshPanelView_macOS.swift)，复用现有 HUD panel 样式；第一版只承载 `Shading`、`Lighting`、`Backface Culling`，并显示当前 `activePreviewSource`；控件只绑定 generic display API，不占用现有 GLB/FBX 的单槽 callback。
8. 精简 [GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorFbxImportPanelView_macOS.swift](GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorFbxImportPanelView_macOS.swift)：移除 `Shading`、`Lighting`、`Backface Culling` 相关 UI 与绑定，保留 `Run`、`Scale`、`Skinned Preview`、`Skeleton Editable`、`Test Pose`、mesh list、log 等 FBX 专属内容，让 `FBX` 面板回归 source/import 职责。
9. 保持 [GameEngine_Ver_1/MotionEditorApp/UI/iOS/MotionEditorFbxImportPanelView_iOS.swift](GameEngine_Ver_1/MotionEditorApp/UI/iOS/MotionEditorFbxImportPanelView_iOS.swift) 本轮 UI 不变，但通过旧 `FbxPreview*` 包装 API 接入新的 generic display state；这样可以先保证编译与行为稳定，再决定是否给 iOS 补 `Mesh` 入口。

## 范围边界

- 本轮 `Mesh` 面板默认只接管 `Shading`、`Lighting`、`Backface Culling`，不顺手把 `Scale`、`Skeleton Editable`、`Test Pose` 搬过去。
- `Skinned Preview` 暂时留在 `FBX` 面板，避免这轮同时引入“GLB 是否允许关闭 skinning”的产品语义变更。
- 不改 `PreviewSource`、`RenderMeshResource` 的含义，也不把 `mesh` 引入 source 维度。

## 风险与验证点

- [GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolState.swift](GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolState.swift) 当前 observer 是单槽 closure；新 `Mesh` 面板不能复用 `onFbxPreview*Changed` 这类 source-specific slot，否则会和缓存中的旧 panel 互相覆盖。
- [GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift](GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift) 里 `lighting` 的 active-source 化是本次最关键回归点；如果漏改，GLB/FBX 仍会共享旧的 FBX lighting preset。
- macOS 验证重点：`Mesh` 面板可独立开关；切换 `GLB / FBX / Mesh / Gizmo` 不丢 panel 宽度和 active preview selection；修改 `Mesh` 设置只影响当前 source，并在 source 间保留各自状态。
- 渲染验证重点：GLB 默认视觉与当前一致；`solidSmooth / solidFlat / unlit / matcap / normalDebug`、三种 lighting preset、backface 开关都能通过 `Mesh` 面板即时生效。
- 跨平台验证重点：iOS 不新增 UI 也应继续编译，通过旧 `FbxPreview*` 包装 API 维持原行为。

