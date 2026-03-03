---
name: motioneditor-gizmo-facing-local-toggle
overview: 在 MotionEditor 中实现 gizmo 朝向可切换：Local（跟随骨骼局部坐标系）/Screen（始终朝向屏幕），并通过原生面板切换；同时调整 runtime 不再每帧硬编码 `.screen`，让渲染与交互共享同一状态。
todos:
  - id: toolstate-facingmode
    content: 在 MotionEditorToolState 增加 gizmoFacingMode 状态、observer、getter/setter（默认 .screen）。
    status: pending
  - id: panel-facingmode-toggle
    content: iOS/macOS 面板新增 Local/Screen segmented，并与 ToolState 双向绑定。
    status: pending
  - id: runtime-wire-facingmode
    content: MotionEditorPhase1Runtime 每帧从 tools 读取 facingMode 设置 gizmoController，不再硬编码 .screen。
    status: pending
  - id: sanity-check
    content: ReadLints 检查相关文件，确保无明显编译级问题。
    status: pending
isProject: false
---

## 目标

- 在 MotionEditor 实现 gizmo 朝向模式切换：
  - **Local**：三环基于选中骨骼（实际 gizmo 目标 joint）的局部轴 `x/y/z` 朝向。
  - **Screen**：三环 billboard 到屏幕（使用相机 basis）。
- 切换入口：沿用当前架构，在 **原生 gizmo 面板（iOS/macOS）**新增 segmented 控件切换。
- 保持现有三环显示策略（半圈/拖拽仅 active 整圈/face-on 整圈）不变：该策略在 `Renderer`/`gizmoHitTestAxis` 中与 basis 无关，local/screen 只改变环的坐标系。

## 现状对齐（关键代码）

- 当前每帧硬编码：`MotionEditorPhase1Runtime.tick()` 里写死 `gizmoController.facingMode = .screen`，导致无法切换。
  - 文件：[GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift](GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift)
- 控制器已有朝向字段：`MotionEditorSkeletonGizmoController.facingMode: RenderGizmoFacingMode`。
  - 文件：[GameEngine_Ver_1/MotionEditorApp/Runtime/SkeletonEditing/MotionEditorSkeletonGizmoController.swift](GameEngine_Ver_1/MotionEditorApp/Runtime/SkeletonEditing/MotionEditorSkeletonGizmoController.swift)
- 渲染端已支持：`RenderItem.debugSkeletonGizmoFacingMode`，Renderer 在 `.screen` 时提供 `basisOverrideModel`（billboard），否则走 joint basis（local）。
  - 文件：[GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift](GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift)

## 方案二（面板+ToolState）落地方式

### 1) ToolState 增加“gizmoFacingMode”状态

修改 [GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolState.swift](GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolState.swift)：

- 新增字段：`private var gizmoFacingMode: RenderGizmoFacingMode = .screen`（默认保持现行为不变）
- 新增 observer：`onGizmoFacingModeChanged: ((RenderGizmoFacingMode) -> Void)?`
- 新增 getter/setter：`getGizmoFacingMode()` / `setGizmoFacingMode(_:)`

### 2) iOS/macOS 面板新增 Local/Screen 切换

- iOS：修改 [GameEngine_Ver_1/MotionEditorApp/UI/iOS/MotionEditorGizmoPanelView_iOS.swift](GameEngine_Ver_1/MotionEditorApp/UI/iOS/MotionEditorGizmoPanelView_iOS.swift)
  - 增加 `UISegmentedControl(items:["Local","Screen"])`
  - 绑定 tools：初始读取 + 监听 `onGizmoFacingModeChanged` + valueChanged 写入 `setGizmoFacingMode`
- macOS：修改 [GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorGizmoPanelView_macOS.swift](GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorGizmoPanelView_macOS.swift)
  - 增加 `NSSegmentedControl(labels:["Local","Screen"], ...)`
  - 同样绑定 tools

### 3) Runtime 接线：不再硬编码 .screen

修改 [GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift](GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift)：

- 用 `ctx.tools.getGizmoFacingMode()` 设置 `gizmoController.facingMode`
- 去掉或改写原有“Defaults”里写死 `.screen` 的那行

### 4) 一致性验证点

- 切到 **Local**：
  - gizmo 三环随骨骼局部轴旋转（关节旋转后再次选择/拖拽可观察方向差异）
  - ring hit-test / drag 仍可用（同一 controller 的 `facingMode` 生效）
- 切到 **Screen**：行为与当前一致
- 三环显示策略保持：半圈/拖拽/face-on 规则不变

## 备注（basis 来源）

- Local 模式的 basis 默认取当前 gizmo 绑定的 joint（`resolveGizmoJointIndex` 的结果），以保证“显示/拖拽/实际编辑目标”一致。

