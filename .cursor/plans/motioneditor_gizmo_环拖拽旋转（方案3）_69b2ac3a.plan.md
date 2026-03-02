---
name: MotionEditor Gizmo 环拖拽旋转（方案3）
overview: 在 MotionEditor 中实现 gizmo 旋转环的 hover/drag 交互：拖动 X/Y/Z 环会按对应轴对选中骨骼进行旋转（更新 jointMatricesModel），并通过 RenderItem debug 字段驱动 Metal 高亮。采用方案3：把 gizmo 当作 Editor 工具层模型/交互器，Renderer 只负责绘制。
todos: []
isProject: false
---

## 目标

- 在 **MotionEditor** 中支持 gizmo 环拖拽旋转（iOS + macOS）：
  - pointer/touch 悬停环：高亮 `debugGizmoHotAxis`
  - 按下并拖拽环：锁定轴并高亮 `debugGizmoActiveAxis`，持续旋转目标 joint
- 行为尽量对齐 `Nier2BSkeletonViewerScene`：
  - `delta/absolute` 两种拖拽模式
  - `snap step`（Shift 吸附）
  - `parent/child` 目标 joint
  - `screen/local` gizmo 朝向
- 保持架构边界：
  - **方案3**：把 gizmo 交互抽象为 MotionEditor 工具层（model + interactor），不把逻辑塞进 Renderer；Renderer 仍只根据 `RenderItem` 字段绘制。

## 现有可复用代码（锚点）

- MotionEditor 已有骨骼姿态编辑通路：`MotionEditorSkeletonGizmoController.applyRotationDelta(...)` + `paletteJointMatricesModel`（显式 `jointMatricesModel`）。
  - 文件：`[GameEngine_Ver_1/MotionEditorApp/Runtime/SkeletonEditing/MotionEditorSkeletonGizmoController.swift](GameEngine_Ver_1/MotionEditorApp/Runtime/SkeletonEditing/MotionEditorSkeletonGizmoController.swift)`
- Nier2B 里已有成熟的环交互 CPU 数学：
  - `gizmoHitTestAxis(...)` / `gizmoAngleAtPointerPx(...)`
  - 拖拽状态机（锁定 frame、prevAngle、accumAngle、snap、delta/absolute）
  - 文件：`[GameEngine_Ver_1/GameApp/Runtime/Scenes/Nier2BSkeletonViewerScene.swift](GameEngine_Ver_1/GameApp/Runtime/Scenes/Nier2BSkeletonViewerScene.swift)`
- 渲染输出字段已具备：`RenderItem.debugGizmoHotAxis/debugGizmoActiveAxis`、`debugSkeletonGizmoFacingMode`、`debugShowSkeletonRotationGizmo`。
  - 文件：`[GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift](GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift)`

## 设计（方案3：工具层抽象）

新增一个“工具层 gizmo 模型/交互器”，由 runtime 驱动：

- `MotionEditorGizmoToolModel`：
  - 当前选中 joint（child 与 resolved target）
  - 配置：dragMode、targetJoint、facingMode、snapStepDeg
  - 交互状态：hotAxis、activeAxis、dragState（锁定 frame + startAngle/prevAngle + accum）
- `MotionEditorGizmoRingInteractor`：
  - 输入：`InputSnapshot` + viewportRect + camera(view/lens) + modelMatrix + skeleton/palette
  - 输出：
    - 是否消耗输入（用于抑制 orbit camera）
    - 需要应用的旋转（delta 或 absolute）
    - 渲染用的 hot/active axis

```mermaid
flowchart TD
  Input[
```



