---
name: iOS EditorSplitContainerView（方案A）
overview: 在 iOS 上把 MotionEditor 面板从 Metal overlay 改为与 MTKView 同级的可分割布局：竖屏上下、横屏左右，支持拖拽分割线调整比例；Game 模式隐藏面板让 MTKView 全屏。
todos:
  - id: add-split-view
    content: 新增 EditorSplitContainerView_iOS（metal/panel/divider + ratio + 竖横切换）
    status: pending
  - id: shell-use-split
    content: MainShellViewController_iOS.loadView 改用 split 容器承载 mtkView
    status: pending
  - id: decouple-panel-from-engine
    content: MotionEditorEngine iOS bind/unbind 移除 overlay panel；暴露 tools 给 Shell
    status: pending
  - id: wire-panel-to-mode
    content: bindPlatformBackendsForActiveMode：editor 显示 panel、game 隐藏 panel
    status: pending
  - id: rotation-update
    content: viewWillTransition/trait change 时更新 split 约束并保留 ratio
    status: pending
  - id: lint-smoke
    content: ReadLints + 快速运行时检查点（布局切换/拖拽手势）
    status: pending
isProject: false
---

## 目标

- iOS 上 MotionEditor 的 panel 不再 overlay 在 `MTKView` 上，而是与 `MTKView` **同级并列**。
- **竖屏**：panel 在 `MTKView` 下方（vertical split）。
- **横屏**：panel 在 `MTKView` 右侧（horizontal split）。
- 支持拖拽分割线调整布局，采用 **ratio + min/max** 策略（例如最小 220pt、最大 60%）。
- **Game 模式**：隐藏 panel，`MTKView` 全屏。

## 现状关键点（需要改造的挂载点）

- `[GameEngine_Ver_1/MainShell/Platforms/iOS/MainShellViewController_iOS.swift](GameEngine_Ver_1/MainShell/Platforms/iOS/MainShellViewController_iOS.swift)`：当前 `mtkView` 直接约束为 root 全屏。
- `[GameEngine_Ver_1/MotionEditorApp/Engine/MotionEditorEngine.swift](GameEngine_Ver_1/MotionEditorApp/Engine/MotionEditorEngine.swift)`：当前在 `bind(view:...)` 里 `addSubview(panel)`，属于 overlay 方式，需要移除或改为“由 Shell 承载”。

## 设计

- 新增一个 UIKit 容器视图 `EditorSplitContainerView_iOS`：内部管理
  - `metalHostView`（承载 `mtkView`）
  - `panelHostView`（承载 `MotionEditorGizmoPanelView_iOS`）
  - `dividerView`（分割线 + pan 手势）
- 容器根据 `traitCollection`/`view.bounds` 判断当前是“更接近竖屏还是横屏”，切换两套约束：
  - vertical：`mtkView` top，panel bottom
  - horizontal：`mtkView` left，panel right
- 拖拽 divider 改变一个 `panelRatio`（0~1），并 clamp 到 min/max：
  - min: 220pt（可调）
  - max: 60%（可调）

```mermaid
flowchart TD
  MainShellVC --> SplitContainer
  SplitContainer --> MetalHost
  SplitContainer --> PanelHost
  PanelHost --> GizmoPanelView
  MetalHost --> MTKView
  MotionEditorEngine -->|tick/tools| MotionEditorRuntime
  GizmoPanelView -->|tools.enqueue| MotionEditorToolState
```



## 实施步骤

1. **新增 split 容器视图**
  - 新文件：`GameEngine_Ver_1/MainShell/UI/iOS/EditorSplitContainerView_iOS.swift`
  - 内容：
    - 3 个子 view：`metalHostView`、`panelHostView`、`dividerView`
    - `UIPanGestureRecognizer` 更新 `panelRatio`
    - `applyLayout(for:)`：根据 orientation 切换约束集
    - ratio -> 约束常量：vertical 用 panel height，horizontal 用 panel width
2. **MainShell iOS 改为使用 split 容器**
  - 修改：`MainShellViewController_iOS.loadView()`
  - 做法：
    - root 添加 `splitView` 替代直接添加 `mtkView`
    - `mtkView` 放进 `splitView.metalHostView`
    - `modeButton` 仍 overlay 在 root（或放在 splitView 顶层），保持现有行为
3. **把 MotionEditor 面板承载从 Engine 移到 Shell 容器（去 overlay）**
  - 修改：`MotionEditorEngine.bind/unbind`（iOS 分支）
    - 移除 `addSubview(MotionEditorGizmoPanelView_iOS)` 的逻辑
  - 让 Shell 能创建 panel：
    - 方案：给 `MotionEditorEngine` 增加只读 `tools` 暴露（例如 `var tools: MotionEditorToolState { get }`），供 Shell 创建 `MotionEditorGizmoPanelView_iOS(tools:)`。
4. **在模式切换时挂载/卸载 panel**
  - 修改：`MainShellViewController_iOS.bindPlatformBackendsForActiveMode()`
    - activeMode == `.editor`：
      - `splitView.setPanelVisible(true)`
      - 如果 panel 未创建：创建 `MotionEditorGizmoPanelView_iOS(tools: editorEngine.tools)` 并放进 `panelHostView`
    - activeMode == `.game`：
      - `splitView.setPanelVisible(false)`（或移除 panel view）
5. **竖横屏切换**
  - 在 `MainShellViewController_iOS.viewWillTransition` 或 `traitCollectionDidChange` 里调用 `splitView.updateLayout()`，保持 ratio。
6. **验收**
  - 竖屏：panel 在下、可拖分割线改变高度
  - 横屏：panel 在右、可拖分割线改变宽度
  - Game 模式：panel 隐藏，MTKView 全屏
  - Editor 模式：panel 显示且 slider 事件仍能驱动 gizmo/骨骼

