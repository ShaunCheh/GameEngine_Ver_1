---
name: GLB多mesh角色化计划
overview: 先补一个不改 runtime 真源的 GLB 工具条/面板壳，再按方案2把 GLB/FBX 收敛到统一的 character runtime contract，最后按方案3把编辑器状态上升到 CharacterRegistry/Document 宿主层。默认前置阶段只覆盖当前 bundle GLB 路径，不在这一步引入新的外部 GLB 导入器。
todos:
  - id: prephase-glb-toolbar-panel
    content: 前置阶段：在左侧工具条添加 GLB 按钮，并新增带 mesh 列表、日志区、上下可拖拽分割的 GLB 面板壳
    status: pending
  - id: scheme2-phase0-identity
    content: 方案2 Phase0：为 GLB 子 mesh 设计稳定的 RenderMeshResource 与 AssetManager cache key
    status: pending
  - id: scheme2-phase1-extractor
    content: 方案2 Phase1：把 glTF merged loader 重构为 per-mesh extractor
    status: pending
  - id: scheme2-phase2-runtime-asset
    content: 方案2 Phase2：让 AssetManager 为 GLB 构建真正的 RuntimeSkeletalAssetFacts(meshEntries[])
    status: pending
  - id: scheme2-phase3-runtime-state
    content: 方案2 Phase3：把 MotionEditor runtime 从 fbxPreview* 泛化为统一 activeCharacter/activeMesh 状态
    status: pending
  - id: scheme2-phase4-gizmo-render
    content: 方案2 Phase4：统一 Gizmo、outline、skeleton overlay 与 render owner 选择逻辑
    status: pending
  - id: scheme2-phase5-cleanup
    content: 方案2 Phase5：冻结边界并清理 GLB 单 mesh 与 fbxPreview 专用旧路径
    status: pending
  - id: scheme3-phase0-contract
    content: 方案3 Phase0：定义 CharacterRegistry / MotionEditorDocument 最小合同
    status: pending
  - id: scheme3-phase1-host
    content: 方案3 Phase1：把 CharacterRegistry / Document 宿主接入 Engine 与 HostFrameContext
    status: pending
  - id: scheme3-phase2-ui-bind
    content: 方案3 Phase2：让 GLB/FBX/Gizmo 面板改成 document-bound 视图
    status: pending
  - id: scheme3-phase3-finalize
    content: 方案3 Phase3：清理全局 preview 状态，正式切到 character 级组织
    status: pending
isProject: false
---

# GLB 多 mesh 角色化计划

## 阶段关系

```mermaid
flowchart LR
preUi["前置阶段<br/>GLB 工具条与面板壳"] --> scheme2["方案2<br/>统一 runtime character contract"]
scheme2 --> scheme3["方案3<br/>CharacterRegistry / Document 宿主层"]
```



## 基线与约束

- [GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift](GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift)：`RenderMeshResource` 目前只有 `case glb(name: String)`，还不能标识 `GLB` 子 mesh。
- [GameEngine_Ver_1/SharedHost/Assets/AssetManager.swift](GameEngine_Ver_1/SharedHost/Assets/AssetManager.swift)：`buildRuntimeSkeletalAssetFactsForGlb()` 目前只生成一个 `RuntimeSkeletalAssetMeshEntry`，注释也明确写着“Current MotionEditor GLB path consumes one merged mesh resource per GLB.”。
- [GameEngine_Ver_1/SharedHost/Gltf/GltfMeshLoader.swift](GameEngine_Ver_1/SharedHost/Gltf/GltfMeshLoader.swift) 与 [GameEngine_Ver_1/SharedHost/Gltf/GltfSkinnedMeshLoader.swift](GameEngine_Ver_1/SharedHost/Gltf/GltfSkinnedMeshLoader.swift)：当前都是 merged loader，会把默认场景里的 `mesh.primitives` 合并成一个结果。
- [GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift](GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift)：当前同时存在默认 `GLB` 主链路和 `fbxPreview*` 专用链路，`gizmoController` 与 `fbxGizmoController` 也是双路径。
- [GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorFbxImportPanelView_macOS.swift](GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorFbxImportPanelView_macOS.swift)：已经有 `meshTableView + textView + VerticalSplitContainerView_macOS` 这套 panel 结构，可以直接作为 `GLB` 面板的 UI 模板。
- [GameEngine_Ver_1/MotionEditorApp/Document/Keep_MotionEditorDocument.swift](GameEngine_Ver_1/MotionEditorApp/Document/Keep_MotionEditorDocument.swift)：document 层当前为空，占位可作为方案3入口。
- [GameEngine_Ver_1/MotionEditorApp/Engine/MotionEditorLayoutState.swift](GameEngine_Ver_1/MotionEditorApp/Engine/MotionEditorLayoutState.swift) 只能存 host chrome；业务真源不要再塞回 layout state。

## 前置阶段：GLB 工具条与面板壳

- 在 [GameEngine_Ver_1/MotionEditorApp/Engine/MotionEditorLayoutState.swift](GameEngine_Ver_1/MotionEditorApp/Engine/MotionEditorLayoutState.swift)、[GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorToolbarView_macOS.swift](GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorToolbarView_macOS.swift)、[GameEngine_Ver_1/MainShell/Platforms/macOS/MainShellViewController_macOS.swift](GameEngine_Ver_1/MainShell/Platforms/macOS/MainShellViewController_macOS.swift) 上新增 `GLB` 工具按钮和 `sidebarTool` case，继续沿用现有 `toolbarHostView -> panelHostView -> onToolbarSelectTool(...)` 装配链，不改容器结构。
- 新增一个 `MotionEditorGlbPanelView_macOS`，直接复用 [GameEngine_Ver_1/MotionEditorApp/UI/macOS/VerticalSplitContainerView_macOS.swift](GameEngine_Ver_1/MotionEditorApp/UI/macOS/VerticalSplitContainerView_macOS.swift) 的上下分割能力，先只放：mesh 列表、日志区域、Close 按钮、基础状态栏；不在这个阶段塞进 shading / lighting / skinned preview 等业务控件。
- 在 [GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolState.swift](GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolState.swift) 与 [GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolEvents.swift](GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolEvents.swift) 增加一套最小 `GLB` 面板桥接字段和事件，范围只覆盖：日志文本、mesh 列表、选中 mesh；这一步允许先是 `GLB` 专用桥接，后续在方案2 Phase3 再收口泛化。
- 在 [GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift](GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift) 增加最小只读数据回填：把当前默认 bundle `GLB` 的 mesh 列表和日志推给新 panel，但先不改 `GLB` 主渲染路径。
- 验收口径：工具条出现 `GLB`；点击后展开新 panel；panel 里能看到 mesh 列表与日志；上下分割线能拖拽调高度；`G`/`FBX`/`GLB` 三个按钮能互斥切换并重复点击收起。

## 方案2 Phase0：冻结 GLB 子 mesh 身份模型

- 在 [GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift](GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift) 设计新的 `GLB` 子 mesh 资源标识，目标是让 `RenderMeshResource` 能稳定表达“同一个 GLB character 下的单个 mesh / primitive 资源”。
- 在 [GameEngine_Ver_1/SharedHost/Assets/AssetManager.swift](GameEngine_Ver_1/SharedHost/Assets/AssetManager.swift) 同步扩展 `MeshGPUKey` 与相关 cache key，使 rigid / skinned GPU 缓存都能以新子 mesh 标识命中。
- 兼容策略建议：保留旧的 `.glb(name:)` 作为过渡 alias，只用于旧主链路和回归对照；新的多 mesh character 路径全部改走新 key。
- 验收口径：代码库里已经能表达“一个 GLB asset，多条 mesh resource identity”，后续 phase 不再需要用 `assetName` 强行代替 mesh identity。

## 方案2 Phase1：把 glTF merged loader 拆成 per-mesh extractor

- 在 [GameEngine_Ver_1/SharedHost/Gltf/GltfMeshLoader.swift](GameEngine_Ver_1/SharedHost/Gltf/GltfMeshLoader.swift) 与 [GameEngine_Ver_1/SharedHost/Gltf/GltfSkinnedMeshLoader.swift](GameEngine_Ver_1/SharedHost/Gltf/GltfSkinnedMeshLoader.swift) 之上新增或重构为 per-mesh extractor，输出应至少包含：稳定 mesh key、展示名、`modelGlobal`、rigid/skinned 顶点数据。
- 保持现有 asset-level skeleton 路径尽量不动，优先让每个 mesh 有自己的 geometry / skinning 结果；如果 `primitive` 是真实渲染边界，就把 `primitive` 也纳入 key，而不是继续 merge。
- 继续复用 [GameEngine_Ver_1/SharedHost/Gltf/GltfSkeletonDebugLoader.swift](GameEngine_Ver_1/SharedHost/Gltf/GltfSkeletonDebugLoader.swift) 和 [GameEngine_Ver_1/SharedHost/Gltf/GltfSkinningLoader.swift](GameEngine_Ver_1/SharedHost/Gltf/GltfSkinningLoader.swift) 的资产级事实，除非 per-mesh 提取证明现有 loader 粒度不够。
- 验收口径：给一个包含多个 node / mesh / primitive 的 GLB，extractor 能返回多个独立 mesh entry，而不是一个 merged 结果。

## 方案2 Phase2：让 AssetManager 为 GLB 产出真正的 character->meshEntries[]

- 重写 [GameEngine_Ver_1/SharedHost/Assets/AssetManager.swift](GameEngine_Ver_1/SharedHost/Assets/AssetManager.swift) 的 `buildRuntimeSkeletalAssetFactsForGlb(name:)`，让它像 `FBX` 一样生成完整的 `RuntimeSkeletalAssetFacts`：一个 `handle`、一个 asset-level `skeleton`、多个 `meshEntries`、以及 `skinningByMeshResource`。
- 填满 `runtimeSkeletalAssetHandleByMeshResource` 映射，让任意一个 `GLB` 子 mesh resource 都能反查到所属 runtime skeletal asset。
- 同步改 `loadMeshGPU(resource:variant:)`，让 rigid / skinned 的 GPU buffer 构建来自新的 per-mesh extractor，而不是继续调用 merged loader。
- 验收口径：`AssetManager.getOrLoadRuntimeSkeletalAsset(for:)` 对任意 `GLB` 子 mesh 都能回到同一个 character handle；`meshEntries.count` 与 GLB 实际 mesh 粒度一致。

## 方案2 Phase3：把 MotionEditor runtime 从 fbxPreview* 泛化为统一 preview/character state

- 在 [GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift](GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift) 把 `fbxPreviewMeshes`、`fbxPreviewSelectedMeshIndex`、`currentSelectedFbxPreviewContext()` 这类专用状态，迁成 source-agnostic 的 `activeCharacter / activeMesh / meshList / log / previewSource`。
- 在 [GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolState.swift](GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolState.swift) 与 [GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolEvents.swift](GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolEvents.swift) 做过渡泛化：优先把 mesh list / selected mesh / log 文本抽成不带 `fbx` 前缀的通用接口；`fbxImportRunA2_2A` 这种导入动作可以暂时保留 source-specific event。
- 把前置 `GLB` panel 和现有 `FBX` panel 都绑定到这套统一 preview state；允许 panel UI 不同，但 runtime 真源只保留一套。
- 验收口径：`GLB` 和 `FBX` 两个 panel 都能驱动 mesh 选择、日志更新和当前 active mesh，而 runtime 不再依赖 `fbxPreview`* 作为唯一通路。

## 方案2 Phase4：统一 Gizmo / outline / render owner，去掉默认 GLB 主链路特判

- 在 [GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift](GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift) 移除硬编码 `.glb(name: "fbx-nier")` 主链路，把 `RenderItem`、outline、骨架显示、test pose、skinned preview 都改成按 `activeCharacter + activeMesh` 决定。
- 在 [GameEngine_Ver_1/MotionEditorApp/Runtime/SkeletonEditing/MotionEditorSkeletonGizmoController.swift](GameEngine_Ver_1/MotionEditorApp/Runtime/SkeletonEditing/MotionEditorSkeletonGizmoController.swift) 基础上，统一 `gizmoController / fbxGizmoController / fbxGlobalPoseController` 的 owner 选择逻辑，让 `Gizmo` 只跟当前 runtime skeletal asset 和当前 mesh 绑定，不再跟“默认 GLB”或“FBX preview”两个历史分支绑定。
- 在 [GameEngine_Ver_1/MainShell/Platforms/macOS/MainShellViewController_macOS.swift](GameEngine_Ver_1/MainShell/Platforms/macOS/MainShellViewController_macOS.swift) 保持 panel/shell 装配不再新增分支，新增 source 只在 panel 内容和 tool state 层落地。
- 验收口径：同一个 `Gizmo` 面板可以无缝操作当前 `GLB` 或 `FBX` 角色；mesh list 切换会同步改变 outline、skeleton overlay、gizmo owner 和 skinned render。

## 方案2 Phase5：边界冻结与旧路径清理

- 清理 merged-only 的 `GLB` 假设，确认 `AssetManager`、runtime、panel、gizmo、renderer 不再把“一个 GLB == 一个 mesh”作为前提。
- 收缩临时兼容层：评估旧 `.glb(name:)` 只保留为向后兼容入口还是彻底下线；同时合并前置阶段为了 `GLB` panel 临时加的专用 tool state 字段。
- 补一轮针对 `GLB` 与 `FBX` 的行为对齐验证：mesh 列表、选中描边、skeleton overlay、gizmo、日志、panel 高度拖拽、侧栏宽度拖拽。
- 方案2结束标准：编辑器内部已经以统一 runtime character contract 工作，source 差异只剩导入方式和个别 source-specific 命令。

## 方案3 Phase0：冻结 CharacterRegistry / Document 最小合同

- 以 [GameEngine_Ver_1/MotionEditorApp/Document/Keep_MotionEditorDocument.swift](GameEngine_Ver_1/MotionEditorApp/Document/Keep_MotionEditorDocument.swift) 为入口，定义最小 document/registry 字段：`characterId`、`sourceKind`、`runtimeSkeletalAssetHandle`、`meshEntries`、`selectedMeshResource`、`activeToolPanel`、必要的日志/可见性状态。
- 边界原则：document 只存“编辑器组织状态”，不复制 `AssetManager` 里的 skeleton/skinning 事实；`MotionEditorLayoutState` 继续只存 shell chrome。
- 验收口径：document contract 足够承载一个或多个 character，但还不接管 UI 真源。

## 方案3 Phase1：把 CharacterRegistry / Document 宿主接入 Engine 与 HostFrameContext

- 在 [GameEngine_Ver_1/MotionEditorApp/Engine/MotionEditorEngine.swift](GameEngine_Ver_1/MotionEditorApp/Engine/MotionEditorEngine.swift) 附近增加 document/registry 宿主，并通过 [GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorRuntime.swift](GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorRuntime.swift) 的 `MotionEditorHostFrameContext` 把它传给 runtime。
- 默认把现有 bundle `GLB` character 和后续 `FBX` 导入 character 都注册进去，runtime 不再自己维护“当前主角色”的私有全局变量。
- 验收口径：runtime 已经能从 registry/document 拿当前 active character，而不是直接读 source-specific preview 变量。

## 方案3 Phase2：把 UI 面板从 source-specific truth 改成 document-bound 视图

- 让 [GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorFbxImportPanelView_macOS.swift](GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorFbxImportPanelView_macOS.swift)、新的 `MotionEditorGlbPanelView_macOS`、以及 [GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorGizmoPanelView_macOS.swift](GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorGizmoPanelView_macOS.swift) 改成“读 document / 发 document action”的视图，不再直接把自己绑定在一组 `fbxPreview`* 或 `glbPreview*` 字段上。
- 在 [GameEngine_Ver_1/MainShell/Platforms/macOS/MainShellViewController_macOS.swift](GameEngine_Ver_1/MainShell/Platforms/macOS/MainShellViewController_macOS.swift) 保持 toolbar/shell 只负责 chrome 装配，character 选择与 mesh 选择下沉到 document action。
- 验收口径：面板切换只影响视图；真正的当前 character / 当前 mesh / 当前 gizmo owner 都由 document 决定。

## 方案3 Phase3：清理全局 preview 状态，正式进入 character 级组织

- 从 [GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolState.swift](GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolState.swift) 里删除或极限收缩 `fbxPreviewMeshList`、`fbxPreviewSelectedMeshIndex` 这类本应属于 document 的字段；tool state 最终只保留真正的工具参数与瞬时 UI 事件。
- 在 runtime 里移除 `FBX preview` 与 `默认 GLB` 的历史命名和辅助函数，让“当前编辑对象”统一变成 document 中的 active character。
- 可选扩展：在这一 phase 后再引入多 character 切换器、外部 GLB 导入、document 持久化；这些都不应该阻塞方案2。
- 方案3结束标准：`MotionEditor` 真正按 character 组织，source 只是 character 的 provenance，而不是 runtime / UI 分支条件。

## 建议实施顺序

- 先做前置阶段，把 `GLB` 按钮和 panel 壳补出来，尽快把用户操作入口固定下来。
- 方案2至少做到 Phase4 再进入方案3的代码实现；方案3 Phase0 的合同设计可以提前写，但不要在方案2 Phase2 之前就强行接管真源。
- 任何时候都不要把 character/document 状态重新塞进 `MotionEditorLayoutState`；也不要让 `MainShell` 重新持有业务事实，只让它持有 panel 宿主与 layout。

