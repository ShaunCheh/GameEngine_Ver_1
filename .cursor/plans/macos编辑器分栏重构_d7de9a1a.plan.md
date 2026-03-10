---
name: macOS编辑器分栏重构
overview: 把 `macOS` 下的 `MotionEditor` 从“MTKView 全屏 + FBX overlay”改成真正的分栏布局：`MTKView` 与 `FBX` 编辑侧栏进入同一个 split container，拖拽右边框时真实缩窄 viewport。布局真源放在 `MotionEditorEngine` 持有的 `MotionEditorLayoutState` 中，`MotionEditorToolState` 继续只负责 UI/runtime 参数与事件。
todos:
  - id: add-layout-state
    content: 新增 `MotionEditorLayoutState`，并在 `MotionEditorEngine` 中持有/暴露 `FBX` 面板显隐与宽度状态
    status: pending
  - id: add-macos-split-view
    content: 实现 `EditorSplitContainerView_macOS`，提供 `metalHostView`、`panelHostView`、panel 显隐、宽度 clamp 与拖拽 divider
    status: pending
  - id: rehouse-shell-layout
    content: 重构 `MainShellViewController_macOS`，让 shell 持有 split、`FBX` 按钮和 `FBX` panel，并把 `mtkView` 放入 split 的 metal host
    status: pending
  - id: slim-editor-engine-macos
    content: 收缩 `MotionEditorEngine` 的 macOS UI 装配职责，移除 engine-owned `fbxButton/fbxPanel`，改为只绑定 backends 与暴露 `tools/layoutState`
    status: pending
  - id: wire-mode-switching
    content: 调整 macOS editor/game 切换流程，统一把 engine 绑定到真实 `mtkView`，并在 shell 中控制 split panel 的显隐与内容注入
    status: pending
  - id: validate-window-bounds
    content: 校准窗口最小尺寸并验证拖拽、切模式、关闭重开、terminate 重建等关键场景
    status: pending
isProject: false
---

# macOS 编辑器分栏重构计划

## 目标

- 在 `macOS` 上新增真正的 `[EditorSplitContainerView_macOS](GameEngine_Ver_1/MainShell/UI/macOS/EditorSplitContainerView_macOS.swift)`，让 `MTKView` 与 `FBX` 面板进入同一个布局树。
- 保持当前交互语义：`FBX` 面板仍由按钮展开/关闭，但展开后不再覆盖渲染区，而是挤压 `MTKView` 的可用宽度。
- 按你指定的分层落地：`MotionEditorLayoutState` 为布局真源，owner 放在 `[MotionEditorEngine](GameEngine_Ver_1/MotionEditorApp/Engine/MotionEditorEngine.swift)`；split 容器负责拖拽与约束；`MotionEditorToolState` 不承载任何面板宽度状态。
- 本期聚焦 `FBX` 面板进入 split；`gizmoPanel` 继续保持现状，避免把这次改造成多面板系统。

## 现有锚点

- `[MainShellViewController_macOS](GameEngine_Ver_1/MainShell/Platforms/macOS/MainShellViewController_macOS.swift)` 现在是 `root + 全屏 MTKView + modeButton`，没有 editor split。
- `[MotionEditorEngine](GameEngine_Ver_1/MotionEditorApp/Engine/MotionEditorEngine.swift)` 的 macOS `bind(view:window:)` 目前直接把 `fbxButton` / `fbxPanel` 挂到传入的 `view`，并写死 `widthAnchor == 360`。
- `[MainShellViewController_iOS](GameEngine_Ver_1/MainShell/Platforms/iOS/MainShellViewController_iOS.swift)` 已经采用正确模式：shell 控制 `splitView.setPanelVisible(...)`，而 engine 绑定到真实 `mtkView`，不是整个 root view。
- `[MotionEditorFbxImportPanelView_macOS](GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorFbxImportPanelView_macOS.swift)` 本身已经是 `tools` 驱动的纯内容 view，可直接由 shell 创建并塞进 `panelHostView`。

## 目标结构

```mermaid
flowchart LR
    shell["MainShellViewController_macOS"]
    split["EditorSplitContainerView_macOS"]
    metal["metalHostView"]
    panel["panelHostView"]
    engine["MotionEditorEngine"]
    layout["MotionEditorLayoutState"]
    fbxButton["FBXButton"]
    fbxPanel["MotionEditorFbxImportPanelView_macOS"]
    tools["MotionEditorToolState"]

    shell --> split
    split --> metal
    split --> panel
    shell --> fbxButton
    shell -->|"bind(mtkView)"| engine
    engine --> layout
    shell -->|"create with eng.tools"| fbxPanel
    panel --> fbxPanel
    fbxPanel --> tools
```



## 实施步骤

### 1. 新增布局真源 `MotionEditorLayoutState`

- 新增 `[MotionEditorLayoutState](GameEngine_Ver_1/MotionEditorApp/Engine/MotionEditorLayoutState.swift)`，只保存宿主布局状态：
- `isFbxPanelVisible`
- `fbxPanelWidth`
- `fbxPanelMinWidth`
- 必要时补 `fbxPanelMaxWidthRatio`
- 这个对象放在 `[MotionEditorEngine](GameEngine_Ver_1/MotionEditorApp/Engine/MotionEditorEngine.swift)` 内持有并暴露只读访问，例如 `var layoutState: MotionEditorLayoutState { ... }`。
- 明确生命周期语义：因为 owner 在 engine，宽度/显隐状态在同一个 editor engine 实例内保持；若用户以 `terminate` 方式切走 editor，状态会重置，这是本期接受的行为边界。

### 2. 新增 `EditorSplitContainerView_macOS`

- 新增 `[EditorSplitContainerView_macOS](GameEngine_Ver_1/MainShell/UI/macOS/EditorSplitContainerView_macOS.swift)`，职责只做布局，不碰业务：
- 持有 `metalHostView`、`panelHostView`、`dividerView`
- 侧栏固定在左侧，拖拽的是侧栏右边框，和当前 `FBX` 面板的方位保持一致
- 支持 `setPanelVisible(_:)`、`setPanelContentView(_:)`、`setPanelWidth(_:)`
- 内部做最小宽度 / 最大比例 clamp，并在拖拽结束后把结果回写到 `MotionEditorLayoutState`
- 实现上复用 `[VerticalSplitContainerView_macOS](GameEngine_Ver_1/MotionEditorApp/UI/macOS/VerticalSplitContainerView_macOS.swift)` 现有的 AppKit divider/pan/cursor 写法，但改为横向分栏语义
- 这个容器本身就承担此前讨论里“`SidePanelContainerView_macOS` 或类似容器”的角色，不再额外拆一层空壳 view

### 3. 重构 `MainShellViewController_macOS` 为 shell-owned split

- 改造 `[MainShellViewController_macOS](GameEngine_Ver_1/MainShell/Platforms/macOS/MainShellViewController_macOS.swift)` 的 `loadView()`：
- `root` 里新增 `splitView`
- 把 `mtkView` 从直接铺满 root 改为挂到 `splitView.metalHostView`
- `modeButton` 继续作为 root 顶层浮层
- shell 新增对 `fbxButton` 与 `MotionEditorFbxImportPanelView_macOS` 的持有；editor 模式下使用 `eng.tools` 创建 panel，并放入 `splitView.panelHostView`
- `FBX` 按钮改为 shell 级显隐控制：点击时切换 `eng.layoutState.isFbxPanelVisible`，再驱动 `splitView.setPanelVisible(...)`
- `MotionEditorFbxImportPanelView_macOS.onRequestClose` 也回写到 `eng.layoutState`，保证按钮打开、面板关闭、再次展开时宽度仍取上次值

### 4. 收缩 `MotionEditorEngine` 的 macOS 装配职责

- 调整 `[MotionEditorEngine](GameEngine_Ver_1/MotionEditorApp/Engine/MotionEditorEngine.swift)`：
- 新增并持有 `MotionEditorLayoutState`
- macOS 分支不再创建/销毁 `fbxButton` 与 `fbxPanel`
- `bind(view:window:)` / `unbind()` 只保留 platform backend 绑定，以及仍需留在 engine 内部的 UI（本期保持 `gizmoPanel` 现状）
- 关键语义切换：shell 传给 engine 的 `view` 改成真实 `mtkView`，不再是 root view；这样 presentation sampling、viewport layout、pointer capture 都会随着 split 后的渲染区宽度真实更新
- `[ShellEngine](GameEngine_Ver_1/MainShell/ShellEngine.swift)` 协议签名可保持不变，因为它本来就只要求传入一个 `NSView`

### 5. 同步调整 macOS mode 切换与生命周期

- 在 `[MainShellViewController_macOS](GameEngine_Ver_1/MainShell/Platforms/macOS/MainShellViewController_macOS.swift)` 的 `bindPlatformBackendsForActiveMode()` 中，对 `game` / `editor` 两个 engine 都统一改为 `bind(view: mtkView, window: window)`
- editor 模式：根据 `eng.layoutState.isFbxPanelVisible` 决定 split 是否显示 panel，并把 `MotionEditorFbxImportPanelView_macOS` 注入 `panelHostView`
- game 模式：`splitView.setPanelVisible(false)`，让 `mtkView` 重新占满可用区域
- `terminateEditorEngine()` 时同时清掉 shell 持有的 `fbxPanel`，避免旧 panel 的 observer 留存
- 保留当前先 `unbind` 再 `switchMode` 的顺序，避免 `NSWindow.delegate` 被两个 engine 争用

### 6. 重新校准窗口最小尺寸与约束边界

- 评估 `[MainShellAppDelegate_macOS](GameEngine_Ver_1/MainShell/Platforms/macOS/MainShellAppDelegate_macOS.swift)` 的 `contentMinSize`，使其与左侧 panel 最小宽度 + 最小可用渲染区匹配
- 小窗口场景优先避免约束冲突，而不是强行保住历史上的 `360` 固定值
- `MotionEditorFbxImportPanelView_macOS` 原有内部纵向 split 保持不变，只验证它在更窄宽度下的自适应是否足够

## 验证点

- 进入 editor 模式且 `FBX` 面板隐藏时，`MTKView` 占满 split 可用区域
- 点击 `FBX` 按钮后，左侧 panel 出现，`MTKView` 宽度立刻缩窄，viewport/picking 跟随新尺寸工作
- 拖拽 panel 右边框时，宽度连续变化且不会以 overlay 方式覆盖渲染区
- 关闭再打开 `FBX` 面板，宽度记住上次值
- 在 `.pause` / `.backgroundContinue` 模式下切 editor/game，再切回来，panel 宽度与显隐状态仍在；在 `.terminate` 后回到 editor，状态按 engine 生命周期重置
- `gizmoPanel` 现状不被这次改造破坏

## 关键风险

- 最大风险是“bind 到谁”：若 shell 仍把 root view 传给 engine，split 只是视觉分栏，presentation/viewport 仍会按整窗采样，等于没有从根上解决问题
- `MotionEditorToolState` 不能再混入布局状态，否则会重新把 shell layout 和 runtime 参数耦回去
- 新的外层横向 split 与 `FBX` 面板内部的 `[VerticalSplitContainerView_macOS](GameEngine_Ver_1/MotionEditorApp/UI/macOS/VerticalSplitContainerView_macOS.swift)` 会形成嵌套分栏，必须在最小尺寸策略上统一约束

