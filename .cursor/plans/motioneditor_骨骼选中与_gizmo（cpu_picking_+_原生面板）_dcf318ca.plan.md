---
name: MotionEditor 骨骼选中与 Gizmo（CPU picking + 原生面板）
overview: 在 MotionEditor 中实现骨骼点击选中（CPU picking）、选中高亮与旋转 gizmo（Metal 渲染），并用独立的 UIView/NSView 面板提供 X/Y/Z 角度 slider 来驱动骨骼旋转编辑（不再用 Metal/ImmediateUI 绘制面板）。
todos:
  - id: tool-events-state
    content: 定义 MotionEditorToolEvent + ToolState（事件队列、selectedJointIndex）
    status: pending
  - id: ctx-wire-tools
    content: 扩展 MotionEditorHostFrameContext，MotionEditorEngine 注入 toolState
    status: pending
  - id: engine-panel-bind
    content: MotionEditorEngine.bind/unbind 创建/销毁 GizmoPanelView（iOS/macOS 各一份），slider 事件写入 toolState
    status: pending
  - id: cpu-pick-controller
    content: 迁移/实现 CPU picking（invMVP unproject + ray-segment）并基于 AssetManager skeletonDebugData 工作
    status: pending
  - id: pose-edit-palette
    content: 实现 extra local rotation + 计算 jointMatricesModel palette，用于 mesh/skeleton/gizmo 同步变形
    status: pending
  - id: runtime-integration
    content: 在 MotionEditor runtime 中处理点击选中、消费 slider 事件、抑制 orbit 冲突，并填充 RenderItem debug 字段
    status: pending
  - id: smoke-check
    content: iOS/macOS 基本验收：选中、高亮、gizmo、slider 驱动旋转
    status: pending
isProject: false
---

## 目标与约束

- **目标**：Editor 模式下，点击骨骼段选中 joint；选中后 Metal 渲染骨骼高亮与旋转 gizmo；通过单独的 **UIView（iOS）/NSView（macOS）面板**提供 **X/Y/Z 三个角度 slider（deg）**，拖动 slider 会真实改变骨骼姿态。
- **约束**：
  - 面板不再走 `ImmediateUI`（不再用 Metal 绘制）。
  - 选中与 gizmo 仍使用 Renderer 现成字段（`RenderItem.debugSelectedSkeletonBone`、`debugShowSkeletonRotationGizmo`、`debugGizmoHotAxis/ActiveAxis` 等）。
  - **CPU picking**：复用 `Nier2BSkeletonViewerScene.cpuPickJointIndex(...)` 的“invMVP unproject + ray-segment 最近距离”算法。
  - **方案3**：面板生命周期由 `MotionEditorEngine.bind/unbind` 负责（不是 MainShell VC）。

## 现有可复用代码（关键锚点）

- **Renderer 已支持**：
  - 骨骼 pick 数据结构：`RenderPickRequest/RenderPickResult`（我们本次不用 GPU pick，但会复用 `RenderItem` 的选中/gizmo 字段）。
  - gizmo/选中字段：见 `[GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift](GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift)` 的 `RenderItem`。
- **CPU picking + gizmo 计算**：
  - `cpuPickJointIndex(positionPxTopLeft:viewportRectPxTopLeft:)`
  - `gizmoRayModel(...)`、`gizmoHitTestAxis(...)`、`gizmoAngleAtPointerPx(...)`
  - 这些都在 `[GameEngine_Ver_1/GameApp/Runtime/Scenes/Nier2BSkeletonViewerScene.swift](GameEngine_Ver_1/GameApp/Runtime/Scenes/Nier2BSkeletonViewerScene.swift)`。
- **骨骼数据来源**：`AssetManager.getOrLoadSkeletonDebugData(resourceName:)`（从 `.glb` 取 `jointParents` + `jointBindPositionsModel`）。

## 设计（高层数据流）

```mermaid
flowchart TD
  MainShellVC -->|switchToEditor| MotionEditorEngine
  MotionEditorEngine -->|bind| GizmoPanelView
  GizmoPanelView -->|UIEvents(XYZSliderBegan/Changed/Ended)| ToolEventQueue
  MotionEditorEngine -->|tick| MotionEditorRuntime
  MotionEditorRuntime -->|consumeToolEvents+InputSnapshot| SelectionAndGizmoController
  SelectionAndGizmoController -->|jointMatricesModel+debugSelection| RenderFrame
  MotionEditorEngine -->|drawFrame| Renderer
```



- **UI 面板（原生）**只产生“工具事件”（slider begin/change/end），不接触渲染。
- **Runtime**是“权威状态”：
  - 选中 jointIndex
  - gizmo hot/active axis
  - 每 joint 的 extra local rotation
  - 由此生成 `jointMatricesModel`（显式 palette）喂给 `RenderItem.jointMatricesModel`

## 实施步骤

1. **新增 MotionEditor 工具事件与共享状态（纯 Swift，不含 UIKit/AppKit）**
  - 新文件建议放在：
    - `[GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolEvents.swift](GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolEvents.swift)`
    - `[GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolState.swift](GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolState.swift)`
  - 内容：
    - `enum MotionEditorToolEvent { case sliderBegan(axis), sliderChanged(axis,valueDeg), sliderEnded(axis) }`
    - `final class MotionEditorToolState`：维护事件队列（线程内简单数组即可），以及 `selectedJointIndex`（用于面板显示）。
2. **扩展 Host->Runtime 上下文以携带工具事件入口**
  - 修改 `[GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorRuntime.swift](GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorRuntime.swift)`：
    - 在 `MotionEditorHostFrameContext` 增加 `tools: MotionEditorToolState`（或 `dequeueToolEvents` closure）。
  - 修改 `[GameEngine_Ver_1/MotionEditorApp/Engine/MotionEditorEngine.swift](GameEngine_Ver_1/MotionEditorApp/Engine/MotionEditorEngine.swift)`：
    - engine 持有 `toolState`
    - `tickRenderFrame()` 组装 ctx 时传入。
3. **方案3：在 `MotionEditorEngine.bind/unbind` 创建与销毁面板（UIView/NSView）**
  - iOS：新增 `[GameEngine_Ver_1/MotionEditorApp/UI/iOS/MotionEditorGizmoPanelView_iOS.swift](GameEngine_Ver_1/MotionEditorApp/UI/iOS/MotionEditorGizmoPanelView_iOS.swift)`
    - 3 个 `UISlider`（X/Y/Z），颜色与旧面板一致
    - 通过 target-action：
      - touchDown -> `sliderBegan(axis)`
      - valueChanged -> `sliderChanged(axis,valueDeg)`
      - touchUpInside/Outside/cancel -> `sliderEnded(axis)`
  - macOS：新增 `[GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorGizmoPanelView_macOS.swift](GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorGizmoPanelView_macOS.swift)`
    - 3 个 `NSSlider` + 标签；用 tracking/target-action 发送 begin/change/end（必要时用 `NSEvent` 监听 mouseDown/up）。
  - `MotionEditorEngine.bind(...)`：把面板加到传入 root view（`UIView`/`NSView`），右上角布局（避开 modeButton：先以 margin 固定；后续可做更精细避让）。
  - `unbind()`：移除面板并清空引用。
4. **在 MotionEditor runtime 中实现 CPU picking + 姿态编辑（从 Nier2B 迁移纯逻辑）**
  - 建议新建纯控制器（避免把大段逻辑堆在 `MotionEditorPhase1Runtime`）：
    - `[GameEngine_Ver_1/MotionEditorApp/Runtime/SkeletonEditing/MotionEditorSkeletonGizmoController.swift](GameEngine_Ver_1/MotionEditorApp/Runtime/SkeletonEditing/MotionEditorSkeletonGizmoController.swift)`
  - 迁移/改写内容（脱离 World/ECS）：
    - **CPU picking**：基于 `Nier2BSkeletonViewerScene.cpuPickJointIndex`（invMVP unproject + `closestRaySegment`）
      - 数据从 `ctx.assets.getOrLoadSkeletonDebugData(resourceName: "fbx-nier")` 取 `bindPos/parents`
      - 先支持单 mesh（`fbx-nier`），后续再泛化。
    - **姿态缓存**：从 `Nier2B` 迁移 `bindLocalTRS + extraLocalRot` 的思路
      - 初始化：extraRot 全部 identity
      - 每帧根据 extraRot 计算 joint global（MODEL space）并生成 `jointMatricesModel`（palette）
    - **gizmo 轴高亮/编辑**：
      - slider 事件驱动 `applyGizmoRotationDelta/Absolute`（先实现 delta，与 Nier2B 对齐；absolute 可作为第二步）
      - 把“当前 slider 正在操作的轴”映射到 `RenderItem.debugGizmoActiveAxis`，hover（可选）映射到 `debugGizmoHotAxis`。
5. **把 controller 接入 `MotionEditorPhase1Runtime`（或升级为 PhaseX runtime）**
  - 在 `[GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift](GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift)`：
    - 新增状态：
      - `selectedJointIndex`
      - `prevPressedMouseButtons`（macOS）与触摸点击处理（iOS）用于“点击边沿”判断（InputSnapshot 本身不提供 press edge）
      - `skeletonController`
    - tick 流程：
      - 先消费 `ctx.tools` 的 slider 事件 -> 更新 gizmoActiveAxis 并应用旋转
      - 再处理点击选中：用 `cpuPickJointIndex(pointerPx, vpRect)` 更新 `selectedJointIndex`
      - 若正在拖 slider，则抑制 orbit camera step（对齐 Nier2B 的冲突处理）
      - 生成 `RenderItem`：
        - `debugSkeletonPickable = true`
        - `debugSelectedSkeletonBone = selectedJointIndex`
        - `debugShowSkeletonRotationGizmo = (selectedJointIndex != nil)`
        - `debugSkeletonGizmoJointIndex = selectedJointIndex`（或按“父/子”目标策略扩展）
        - `jointMatricesModel = computedPalette`（让 skinned mesh + skeleton/gizmo 都跟随编辑姿态）
      - 同步 `ctx.tools.selectedJointIndex = selectedJointIndex`（让面板显示当前选中）。
6. **验收清单（Phase6 的子集）**
  - 点击骨骼段：选中 joint，高亮变化（Metal）。
  - 选中后 gizmo 出现（Metal）。
  - 拖动 X/Y/Z slider：骨骼姿态实时变化；active axis 高亮与 slider 对应。
  - 拖 slider 时相机不乱转；松手后相机恢复 orbit。
  - iOS 与 macOS 行为一致。

## 风险与回滚策略

- 若一次性迁移“完整 Nier2B gizmo 生态（drag ring + panel + snap + target joint 等）”过大：
  - 先只做 panel 驱动旋转（CPU），ring 拖拽后续补齐。
  - 保持 `RenderItem` 字段与 controller API 不变，后续逐步增强。

