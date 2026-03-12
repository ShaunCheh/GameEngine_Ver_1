---
name: FBXGLB折叠方案C
overview: 为 macOS 的 FBX/GLB 预览面板制定基于 `LayoutState + 可折叠 split` 的分阶段实施计划。目标是在不污染 `ToolState`/runtime 职责的前提下，为 mesh 列表和日志区域引入可展开/收起能力，并保持现有数据流与面板复用关系稳定。
todos:
  - id: phase1-split-collapse
    content: 为 `VerticalSplitContainerView_macOS` 设计并实现正式的 collapse/restore 能力
    status: pending
  - id: phase2-layout-state
    content: 在 `MotionEditorLayoutState` 中建模按 `PreviewSource` 维度的 mesh/log 展开态与恢复比例
    status: pending
  - id: phase3-shared-panel-ui
    content: 在 `MotionEditorSearchablePreviewPanelBase_macOS` 中接入共享 section header 与状态同步
    status: pending
  - id: phase4-constructor-wiring
    content: 调整 `MainShellViewController_macOS` 到 FBX/GLB panel 的构造依赖，把 `layoutState` 显式传入
    status: pending
  - id: phase5-regression-check
    content: 围绕折叠、拖拽、日志搜索、mesh 选择做交互回归验证
    status: pending
isProject: false
---

# FBX/GLB 可展开收起方案C计划

## 目标

在 `FBX` / `GLB` 面板内，为 `mesh` 列表与日志区增加“可展开/收起”能力，采用 `MotionEditorLayoutState` 负责布局状态、`VerticalSplitContainerView_macOS` 负责折叠容器能力、`MotionEditorSearchablePreviewPanelBase_macOS` 负责统一 UI 接入的结构。

## 现状锚点

- 共享壳层在 `[GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorSearchablePreviewPanelBase_macOS.swift](GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorSearchablePreviewPanelBase_macOS.swift)`，`FBX` 与 `GLB` 都复用这里的 `mesh + log` 区域。
- 上下布局容器在 `[GameEngine_Ver_1/MotionEditorApp/UI/macOS/VerticalSplitContainerView_macOS.swift](GameEngine_Ver_1/MotionEditorApp/UI/macOS/VerticalSplitContainerView_macOS.swift)`，当前只有拖拽分割，没有真正的折叠/恢复语义。
- 布局状态宿主在 `[GameEngine_Ver_1/MotionEditorApp/Engine/MotionEditorLayoutState.swift](GameEngine_Ver_1/MotionEditorApp/Engine/MotionEditorLayoutState.swift)`，目前只管理侧栏面板显隐与宽度。
- 内容状态宿主在 `[GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolState.swift](GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolState.swift)`，当前保存的是 `logLines`、`meshList`、`selectedMeshResource` 等内容状态，不适合继续承载 panel chrome 布局状态。
- 面板装配入口在 `[GameEngine_Ver_1/MainShell/Platforms/macOS/MainShellViewController_macOS.swift](GameEngine_Ver_1/MainShell/Platforms/macOS/MainShellViewController_macOS.swift)`，这里负责实例化 `MotionEditorFbxImportPanelView_macOS` / `MotionEditorGlbPanelView_macOS` 并缓存面板容器。

## 分阶段实施

### 阶段1：补齐容器层的折叠能力

目标：先让 `VerticalSplitContainerView_macOS` 从“只能 resize”升级为“resize + collapse/restore”。

涉及文件：

- `[GameEngine_Ver_1/MotionEditorApp/UI/macOS/VerticalSplitContainerView_macOS.swift](GameEngine_Ver_1/MotionEditorApp/UI/macOS/VerticalSplitContainerView_macOS.swift)`

计划动作：

- 为 split 容器新增正式 API，例如 `setTopCollapsed(_:)`、`setBottomCollapsed(_:)`、`restoreSplit()` 或同级语义接口。
- 增加用于恢复的内部状态，例如“折叠前 ratio”或“最后一次双展开 ratio”。
- 统一容器行为：
  - 顶部折叠时，顶部 host 高度归零，底部占满。
  - 底部折叠时，底部归零，顶部占满。
  - 两侧都展开时，恢复 divider 和拖拽逻辑。
  - 禁止出现“两侧同时折叠”的无效布局。
- 把当前 `topRatio` 的 `0.05...0.95` 限制与 collapse 模式解耦，避免为了支持折叠去污染现有拖拽逻辑。

阶段产出：

- 一个可复用的、独立于 FBX/GLB 业务的“可折叠垂直 split 容器”。

### 阶段2：把面板内部折叠状态放到 LayoutState

目标：把 `mesh/log` 展开态归入 host layout 范畴，而不是继续塞进 `ToolState`。

涉及文件：

- `[GameEngine_Ver_1/MotionEditorApp/Engine/MotionEditorLayoutState.swift](GameEngine_Ver_1/MotionEditorApp/Engine/MotionEditorLayoutState.swift)`

计划动作：

- 为 `FBX` / `GLB` 设计按 `PreviewSource` 分开的 panel 布局状态结构，例如：
  - `isMeshSectionExpanded`
  - `isLogSectionExpanded`
  - `expandedTopRatio`
- 保持 `MotionEditorLayoutState` 的职责纯粹：只保存 panel 内部折叠态和分割比例，不保存日志文本、mesh 数据、搜索命中等内容。
- 增加最小必要的读写接口，例如按 source 获取/更新布局状态，而不是让 view 直接拼装内部字段。
- 明确状态约束：
  - 默认 `mesh/log` 都展开。
  - 折叠任一侧时记录恢复比例。
  - 任一侧展开恢复时优先回到用户上次拖拽后的比例。

阶段产出：

- 一个能表达 `FBX` / `GLB` 面板内部布局偏好的宿主状态层。

### 阶段3：在共享基类中接入 section header 和状态同步

目标：只改共享 panel 壳层，一次覆盖 `FBX` / `GLB`。

涉及文件：

- `[GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorSearchablePreviewPanelBase_macOS.swift](GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorSearchablePreviewPanelBase_macOS.swift)`

计划动作：

- 为 `mesh` 区和日志区增加统一的 section header，header 内至少包含标题和展开/收起触发器。
- 共享基类只负责三件事：
  - 渲染 header/body 结构。
  - 从 `MotionEditorLayoutState` 读取初始展开态。
  - 把用户点击 header 的动作回写到 `MotionEditorLayoutState`，并驱动 `VerticalSplitContainerView_macOS` 更新。
- 保持现有内容数据流不变：
  - `meshList` 仍由 `MotionEditorToolState.setPreviewMeshList(...)` 推送。
  - 日志文本仍由 `appendFbxImportLogLine(...)` / `appendGlbPreviewLogLine(...)` 推送。
  - 搜索逻辑仍保留在 `MotionEditorLogSearchNavigator_macOS`，不把搜索状态上提到 layout state。
- 明确交互细节：
  - 当只剩一个 section 展开时，另一个 header 仍可点击恢复。
  - 两侧都展开时 divider 可拖拽。
  - 折叠/展开不应清空日志、不应丢失 mesh 选择、不应重置搜索 query。

阶段产出：

- `FBX/GLB` 共享基类具备一致的 section 折叠体验，并与布局状态层正确解耦。

### 阶段4：调整面板构造链路，把 LayoutState 显式传入

目标：让 panel 基类能访问 layout state，而不是把布局状态错误地下沉到 `ToolState`。

涉及文件：

- `[GameEngine_Ver_1/MainShell/Platforms/macOS/MainShellViewController_macOS.swift](GameEngine_Ver_1/MainShell/Platforms/macOS/MainShellViewController_macOS.swift)`
- `[GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorFbxImportPanelView_macOS.swift](GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorFbxImportPanelView_macOS.swift)`
- `[GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorGlbPanelView_macOS.swift](GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorGlbPanelView_macOS.swift)`
- 如有必要，补充调整 `[GameEngine_Ver_1/MotionEditorApp/Engine/MotionEditorEngine.swift](GameEngine_Ver_1/MotionEditorApp/Engine/MotionEditorEngine.swift)` 的构造依赖关系。

计划动作：

- 扩展 panel 初始化签名，使 `MotionEditorSearchablePreviewPanelBase_macOS` 或其子类能拿到 `layoutState`。
- 保持 `FBX` 子类只负责前置控件，`GLB` 子类继续保持薄包装，不把折叠逻辑散落到两个子类。
- 利用 `MainShellViewController_macOS` 当前对 `glbPanelContainer` / `fbxPanelContainer` 的缓存特性，确保同一 session 内切 panel 再切回时，布局状态来源一致。

阶段产出：

- 构造依赖链路清晰，布局状态来源明确，避免后续形成“view 偷拿内容状态总线顺便存布局”的耦合。

### 阶段5：回归验证与边界检查

目标：验证“可折叠”不会破坏现有 mesh/log/selection/search 行为。

重点验证文件：

- `[GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorSearchablePreviewPanelBase_macOS.swift](GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorSearchablePreviewPanelBase_macOS.swift)`
- `[GameEngine_Ver_1/MotionEditorApp/UI/macOS/VerticalSplitContainerView_macOS.swift](GameEngine_Ver_1/MotionEditorApp/UI/macOS/VerticalSplitContainerView_macOS.swift)`
- `[GameEngine_Ver_1/MotionEditorApp/Engine/MotionEditorLayoutState.swift](GameEngine_Ver_1/MotionEditorApp/Engine/MotionEditorLayoutState.swift)`

验证点：

- `FBX` 和 `GLB` 面板都能独立记住各自的展开态与分割比例。
- 切换 `FBX` / `GLB` / `Mesh` / 关闭侧栏后再回来，展开态符合预期。
- 折叠日志区时，日志追加仍正常，重新展开后日志完整可见。
- 折叠 mesh 区时，runtime 继续更新 mesh 列表，不影响当前选中资源。
- 日志搜索的 query、命中高亮、上下跳转在折叠/展开前后不异常。
- divider 只在双展开时可拖拽，折叠时不会留下可交互但无意义的拖拽区域。

## 实施顺序建议

1. 先做 `VerticalSplitContainerView_macOS`，把“可折叠 pane”做成稳定基础设施。
2. 再扩展 `MotionEditorLayoutState`，把面板内折叠态正式建模。
3. 然后统一改 `MotionEditorSearchablePreviewPanelBase_macOS`，一次吃下 `FBX/GLB`。
4. 最后才调整面板构造与入口接线，收口到 `MainShellViewController_macOS`。
5. 收尾时集中做交互回归和 lints 检查。

## 明确不做

- 不改 `MotionEditorToolState` 中现有 `mesh/log/selection` 内容状态职责。
- 不改 `MotionEditorPhase1Runtime` 的 mesh/log 发布链路。
- 不顺手扩散到 iOS；本轮只收敛在 macOS 当前架构下完成。

## 关键风险

- `VerticalSplitContainerView_macOS` 当前实现是“比率 + 最小高度”模型，新增 collapse 语义时要避免把拖拽逻辑和折叠逻辑搅在一起。
- `MotionEditorSearchablePreviewPanelBase_macOS` 同时承载日志搜索、mesh 选择、status 更新，接入 header 时要避免破坏已有 observer 刷新顺序。
- 如果构造链路传参处理不好，容易把 `layoutState` 访问又绕回 `tools`，导致职责回退。

