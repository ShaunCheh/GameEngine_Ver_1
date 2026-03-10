---
name: macOS左侧工具条
overview: 把当前 macOS 的两段式 `panel + 3D` 容器升级为三段式 `toolbar + panel + 3D`。`FBX` 入口从 root 浮层迁入固定左侧工具条，面板继续由 shell 注入并通过 divider 与 3D 区域调宽，`gizmoPanel` 暂时保持现状。
todos:
  - id: upgrade-triple-split
    content: 把 `EditorSplitContainerView_macOS` 从两段式升级成 `toolbarHostView + panelHostView + dividerView + metalHostView` 三段式容器
    status: pending
  - id: move-fbx-into-toolbar
    content: 把 `FBX` 按钮从 root 浮层迁入左侧固定工具条，并由 shell 注入 toolbar content view
    status: pending
  - id: generalize-layout-state
    content: 调整 `MotionEditorLayoutState`，补齐工具条宽度和左侧 panel 状态，避免继续按 `FBX` 特判扩展
    status: pending
  - id: retune-editor-shell
    content: 重写 `MainShellViewController_macOS` 的 editor shell 装配逻辑，并清理旧的 panel 顶部 `56pt` 偏移
    status: pending
  - id: verify-toolbar-panel-metal
    content: 验证工具条固定、panel 可展开/拖宽、3D 区域真实缩放，以及 game/editor 切换恢复行为
    status: pending
isProject: false
---

# macOS 左侧工具条三段式布局计划

## 目标

- 在 `Motion Editor` 下把当前的两段式布局升级为三段式：固定宽度工具条 + 可展开面板 + 3D 渲染区。
- 把 `FBX` 按钮从 root 浮层移入左侧固定工具条；工具条始终显示且宽度不变。
- 点击 `FBX` 后只展开/收起工具条右侧的面板区，拖拽仍只作用于“面板 | 3D”之间的分割线。
- 保持 `MotionEditorEngine` 当前 owner 关系不变：`layoutState` 继续由 engine 持有；`gizmoPanel` 本期不迁移。

## 当前代码锚点

- 当前 shell 仍把 `FBX` 按钮直接挂在 root 上，而不是容器内部：[GameEngine_Ver_1/MainShell/Platforms/macOS/MainShellViewController_macOS.swift](GameEngine_Ver_1/MainShell/Platforms/macOS/MainShellViewController_macOS.swift)
- 当前 split 只有 `panelHostView + dividerView + metalHostView` 两段式结构：[GameEngine_Ver_1/MainShell/UI/macOS/EditorSplitContainerView_macOS.swift](GameEngine_Ver_1/MainShell/UI/macOS/EditorSplitContainerView_macOS.swift)
- 当前布局状态还是 `FBX` 专用字段，而不是更通用的 editor chrome 状态：[GameEngine_Ver_1/MotionEditorApp/Engine/MotionEditorLayoutState.swift](GameEngine_Ver_1/MotionEditorApp/Engine/MotionEditorLayoutState.swift)
- 当前 `FBX` 面板本身已经是 content-only view，适合作为 panel 内容继续复用：[GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorFbxImportPanelView_macOS.swift](GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorFbxImportPanelView_macOS.swift)

## 目标结构

```mermaid
flowchart LR
    shell["MainShellViewController_macOS"]
    split["EditorSplitContainerView_macOS"]
    toolbar["toolbarHostView"]
    panel["panelHostView"]
    divider["dividerView"]
    metal["metalHostView"]
    toolbarContent["MotionEditorToolbarContentView_macOS"]
    fbxPanel["MotionEditorFbxImportPanelView_macOS"]
    engine["MotionEditorEngine"]
    layout["MotionEditorLayoutState"]

    shell --> split
    split --> toolbar
    split --> panel
    split --> divider
    split --> metal
    shell --> toolbarContent
    toolbar --> toolbarContent
    shell --> fbxPanel
    panel --> fbxPanel
    shell --> engine
    engine --> layout
```



## 实施步骤

### 1. 把 `EditorSplitContainerView_macOS` 升级成三段式容器

- 修改 [GameEngine_Ver_1/MainShell/UI/macOS/EditorSplitContainerView_macOS.swift](GameEngine_Ver_1/MainShell/UI/macOS/EditorSplitContainerView_macOS.swift)
- 新增 `toolbarHostView`，并让容器内部布局变成：`toolbarHostView | panelHostView | dividerView | metalHostView`
- 保持 divider 只位于 `panelHostView` 和 `metalHostView` 之间；工具条不参与拖拽
- 新增/调整 API：
- `setToolbarContentView(_:)`
- `toolbarWidth`
- `setPanelVisible(_:)`
- `setPanelWidth(_:)`
- `onPanelWidthChanged`
- 约束策略改为：
- 工具条始终参与布局
- 面板隐藏时只折叠 `panelHostView + dividerView`
- 面板显示时恢复 `panelHostView + dividerView + metalHostView` 的原有横向 split

### 2. 把 shell 中的 `FBX` 入口迁入工具条宿主

- 修改 [GameEngine_Ver_1/MainShell/Platforms/macOS/MainShellViewController_macOS.swift](GameEngine_Ver_1/MainShell/Platforms/macOS/MainShellViewController_macOS.swift)
- 删除 root 上直接悬浮的 `fbxButton` 约束与显示逻辑
- 新增一个很薄的 toolbar content view（可直接放在 shell 文件内，或单独拆到一个新文件），内部先只放一个 `FBX` 按钮
- shell 在 editor 模式下：
- 把 toolbar content 注入 `splitView.toolbarHostView`
- 把 `MotionEditorFbxImportPanelView_macOS` 注入 `splitView.panelHostView`
- editor/game 切换时，继续由 shell 控制 toolbar/panel 的显隐和内容注入

### 3. 让 `MotionEditorLayoutState` 从“FBX 专用”走向“左侧 chrome 状态”

- 修改 [GameEngine_Ver_1/MotionEditorApp/Engine/MotionEditorLayoutState.swift](GameEngine_Ver_1/MotionEditorApp/Engine/MotionEditorLayoutState.swift)
- 这次不需要一步到位做复杂 workspace state，但至少要补出三段式所需的通用几何语义：
- 固定工具条宽度
- 左侧面板宽度
- 左侧面板显隐
- 可选：引入一个极小的 `activeSidebarTool`，当前只有 `.fbx` 一个 case，避免再次把容器写死成 `FBX` 特判
- `MotionEditorToolState` 保持不变，不承载任何工具条/面板几何状态

### 4. 调整 shell 装配与 `FBX` 面板顶边留白

- 修改 [GameEngine_Ver_1/MainShell/Platforms/macOS/MainShellViewController_macOS.swift](GameEngine_Ver_1/MainShell/Platforms/macOS/MainShellViewController_macOS.swift)
- 当前 `FBX` panel 注入容器时还有给顶层浮层让位的 `top = 56`；迁入工具条后，这个值需要收回到正常内容 inset
- `configureEditorShell(for:animated:)` 需要改成：
- 同步 toolbar 宽度和 panel 宽度
- 注入 toolbar content
- 注入 panel content
- 根据 `layoutState` 决定 panel 是否展开
- `FBX` 按钮点击语义默认保持现状：点击后展开 panel，并继续触发一次 `.fbxImportRunA2_2A`

### 5. 保持 `MotionEditorEngine` 和 `gizmoPanel` 现状稳定

- [GameEngine_Ver_1/MotionEditorApp/Engine/MotionEditorEngine.swift](GameEngine_Ver_1/MotionEditorApp/Engine/MotionEditorEngine.swift) 本期只做最小配合：继续作为 `layoutState` owner，不重新拿回 `FBX` UI ownership
- `gizmoPanel` 继续作为 engine-owned overlay 挂在 `mtkView` 上，本次不迁移，避免把 UI 重构扩大成多工具系统
- 但计划中会显式保留后续演进点：将来如果有更多左侧工具项，再决定是否把 `gizmoPanel` 也纳入统一 chrome 模型

### 6. 验证与窗口边界

- 核对 [GameEngine_Ver_1/MainShell/Platforms/macOS/MainShellAppDelegate_macOS.swift](GameEngine_Ver_1/MainShell/Platforms/macOS/MainShellAppDelegate_macOS.swift) 的 `contentMinSize` 是否仍合理
- 验证以下行为：
- editor 模式下工具条始终显示
- `FBX` 面板展开/收起时工具条宽度不变
- divider 只调整 panel 与 3D 区域的宽度
- 切到 game 时左侧 panel 收起，回 editor 时按 `layoutState` 恢复
- `gizmoPanel` 不与左侧工具条产生布局冲突

## 风险与注意事项

- 绑定目标不能回退：engine 仍必须绑定真实的 `mtkView`，不能绑 `root` 或整个 split 容器，否则 viewport/picking 仍会按整窗尺寸算
- 旧的 `56pt` 顶部偏移需要一起清掉，否则迁入工具条后会留下不必要的顶部空白
- 三段式外层容器叠加 `MotionEditorFbxImportPanelView_macOS` 内部的 [GameEngine_Ver_1/MotionEditorApp/UI/macOS/VerticalSplitContainerView_macOS.swift](GameEngine_Ver_1/MotionEditorApp/UI/macOS/VerticalSplitContainerView_macOS.swift) 后，小窗口下的最小尺寸约束需要重新验收
- `MotionEditorLayoutState` 这次要避免继续写成 `FBX` 专用几何状态，否则后面再加第二个工具时还会重构一次

