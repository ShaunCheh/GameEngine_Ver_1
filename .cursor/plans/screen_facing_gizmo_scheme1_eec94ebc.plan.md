---
name: screen_facing_gizmo_scheme1
overview: 实现方案一：gizmo 始终朝向屏幕（camera billboard）。渲染与交互统一使用相机基向量构建三环，旋转语义为绕相机 right/up/forward 三轴；并提供菜单切换（屏幕/骨骼local），默认屏幕。
todos:
  - id: add-facing-mode-menu
    content: 在 Nier2BSkeletonViewerScene 增加 GizmoFacingMode(screen/local) 与菜单 selectOne，默认 screen，并写回 RenderableComponent
    status: pending
  - id: plumb-facing-mode-to-renderer
    content: 在 World/RenderGather/RenderItem/Renderer 贯穿透传 debugSkeletonGizmoFacingMode
    status: pending
  - id: renderer-screen-facing-rings
    content: Renderer 根据 facingMode 选择 basis：screen 用相机 right/up/forward（MODEL space），local 用 joint local；并在两处 gizmo pass 统一实现
    status: pending
  - id: scene-screen-facing-hit-angle
    content: Scene 的 gizmoFrameForJoint 在 screen 模式用相机 basis；拖拽继续锁定 frame；并把旋转轴改为拖拽开始锁定的 axisLocal（由 camera axis 转 joint local）
    status: pending
  - id: commit-record
    content: 在 commit_records/ 写入此次“屏幕朝向 gizmo（方案一）”的修改记录（含代码块、前后对比、语义说明）
    status: pending
isProject: false
---

## 目标

- gizmo 三环在视觉上始终正对屏幕（billboard）。
- 交互（hit-test/角度）与渲染保持一致，不出现“看得见但点不到/拖不动”。
- 菜单提供 **Gizmo 朝向**：`屏幕 / 骨骼local`，默认 `屏幕`（你已选择）。

## 需求理解（方案一语义）

- **朝向**：使用相机坐标系（camera right/up/forward）构建三环，使其不随骨骼倾斜。
- **旋转轴语义**：三环分别对应相机 `right/up/forward` 三轴（在拖拽开始时锁定，避免反馈抖动）。

## 实现设计

### 1) 增加 gizmo 朝向枚举，并贯穿 Scene → World/RenderItem → Renderer

- 在 `[GameEngine_Ver_1/Runtime/Scenes/Nier2BSkeletonViewerScene.swift](GameEngine_Ver_1/Runtime/Scenes/Nier2BSkeletonViewerScene.swift)` 新增：
  - `enum GizmoFacingMode: String { case screen, local }`
  - `private var gizmoFacingMode: GizmoFacingMode = .screen`
  - Debug menu 加 `.selectOne`（屏幕/骨骼local）
- 在 `[GameEngine_Ver_1/World/World.swift](GameEngine_Ver_1/World/World.swift)` 的 `RenderableComponent` 增加 `debugSkeletonGizmoFacingMode`（或类似字段）。
- 在 `[GameEngine_Ver_1/Systems/RenderGatherSystem.swift](GameEngine_Ver_1/Systems/RenderGatherSystem.swift)` 透传到 `RenderItem`。
- 在 `[GameEngine_Ver_1/Rendering/Renderer.swift](GameEngine_Ver_1/Rendering/Renderer.swift)` 的 `RenderItem` 增加同名字段。

### 2) Renderer：当 facing=screen 时，用相机基向量生成三环（不再从 joint global 提取轴）

在 `Renderer` 的 gizmo 绘制处（main pass 与 overlay gizmo pass）：

- 现状：`makeSkeletonRotationGizmoRingTriangleVertices(...)` 内从 joint global 抽取 `x/y/z`。
- 改造：
  - 在调用点用 `viewModel = viewMatrix * modelMatrix` 得到 `invViewModel`。
  - 由 `invViewModel` 得到 camera basis（MODEL space）：
    - `camRightModel = normalize(invViewModel.col0.xyz)`
    - `camUpModel    = normalize(invViewModel.col1.xyz)`
    - `camForwardModel = normalize(-invViewModel.col2.xyz)`（注意 view forward 为 -Z）
  - 根据 `debugSkeletonGizmoFacingMode`：
    - `screen`：把 `x/y/z` 取为 `camRightModel/camUpModel/camForwardModel`
    - `local`：保持现有 joint-local 轴提取逻辑
  - 仍然使用你已改成的连接点锚定：`center = posJ`

建议实现方式：在 `Renderer.swift` 新增一个通用 helper，允许传入自定义 `basisX/basisY/basisZ`，避免重复代码。

### 3) Scene：hit-test 与角度计算改为与渲染同一套 facing 逻辑

在 `[GameEngine_Ver_1/Runtime/Scenes/Nier2BSkeletonViewerScene.swift](GameEngine_Ver_1/Runtime/Scenes/Nier2BSkeletonViewerScene.swift)`：

- 改造 `gizmoFrameForJoint(_:)`：
  - `local`：维持从 joint global 正交化提取轴
  - `screen`：用 `orbitRig.viewMatrix` 与 `owner` 的 `modelMatrix` 计算 `invViewModel`，得到 `camRight/up/forward` 作为 `x/y/z`
  - `center`：保持 `posJ`
- 拖拽稳定性：沿用你已有的“拖拽开始锁定 `GizmoFrame`”机制；当 facing=screen 时，锁定的是相机基向量（拖拽期间你已抑制相机输入，所以稳定）。

### 4) 旋转应用（语义）

- 方案一的轴为 camera right/up/forward。
- 由于当前骨骼编辑存储的是 `extraLocalRot[j]`（局部旋转），需要在拖拽开始时把 camera 轴从 MODEL space 转换到 **joint local space** 并锁定：
  - 从 joint global 抽取正交基 `xj/yj/zj`（MODEL space）。
  - `axisLocal = normalize( [dot(axisModel,xj), dot(axisModel,yj), dot(axisModel,zj)] )`
- 在 `applyGizmoRotationDelta/Absolute` 中使用该 `axisLocal` 生成 `dq`，而不是固定 `(1,0,0)` 等。

这样可以保证：视觉上的屏幕轴 gizmo，拖拽时确实在对应轴上改变该 joint 的局部旋转。

### 5) 验证点（手动）

- 旋转骨骼后 gizmo 仍始终正对屏幕（不会随骨骼倾斜）。
- `hotAxis/activeAxis` 高亮与实际交互一致。
- 拖拽不再出现抖动（frame 锁定 + axisLocal 锁定）。
- 切换菜单 `屏幕/骨骼local`：两种模式都能正常绘制+命中+旋转。

### 6) 记录变更

在 `commit_records/` 生成一份 markdown：

- 修改前/后（local 轴 gizmo vs screen-facing gizmo）
- 渲染/交互一致性策略
- 轴语义说明（camera right/up/forward）
- 关键代码片段（标注文件路径/函数名）

## 主要改动文件

- `[GameEngine_Ver_1/Runtime/Scenes/Nier2BSkeletonViewerScene.swift](GameEngine_Ver_1/Runtime/Scenes/Nier2BSkeletonViewerScene.swift)`
- `[GameEngine_Ver_1/World/World.swift](GameEngine_Ver_1/World/World.swift)`
- `[GameEngine_Ver_1/Systems/RenderGatherSystem.swift](GameEngine_Ver_1/Systems/RenderGatherSystem.swift)`
- `[GameEngine_Ver_1/Rendering/Renderer.swift](GameEngine_Ver_1/Rendering/Renderer.swift)`

