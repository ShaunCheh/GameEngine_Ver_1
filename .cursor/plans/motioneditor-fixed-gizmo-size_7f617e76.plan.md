---
name: motioneditor-fixed-gizmo-size
overview: 在 MotionEditor 面板增加“固定 gizmo 大小”开关与滑条；开启后 gizmo 的环直径以屏幕像素固定（不随骨骼长度/镜头远近变化），并保证渲染与 CPU hit-test 使用同一套 SharedHost 计算。
todos:
  - id: add-gizmosizing
    content: 新增 `SharedHost/Rendering/GizmoSizing.swift`：实现屏幕直径(px) -> model 半径的统一换算。
    status: completed
  - id: toolstate-fixedsize
    content: "`MotionEditorToolState` 增加 fixedSizeEnabled + fixedDiameterPx（含 observer/get/set）。"
    status: completed
  - id: panel-fixedsize-ui
    content: iOS/macOS 面板增加 Fixed Size 开关 + Diameter(px) slider，并与 ToolState 双向绑定。
    status: completed
  - id: renderitem-fields
    content: "`RenderItem` 增加 debugSkeletonGizmoFixedSizeEnabled/debugSkeletonGizmoFixedDiameterPx 字段与默认值。"
    status: completed
  - id: renderer-use-fixedsize
    content: "`Renderer.makeSkeletonRotationGizmoRingTriangleVertices` 在 fixedOn 时用 GizmoSizing 算 radius；否则沿用 boneLen 半径。"
    status: completed
  - id: controller-use-fixedsize
    content: "`MotionEditorSkeletonGizmoController` 在 gizmoHitTestAxis wrapper 中对 frame.radius 做 fixed override（调用 GizmoSizing），并新增 controller 属性接 runtime 写入。"
    status: completed
  - id: runtime-wire-fixedsize
    content: "`MotionEditorPhase1Runtime` 每帧从 tools 读取 fixed size，写入 controller + RenderItem；可选：ringDragState.frame.radius 同步 override。"
    status: completed
  - id: sanity-lints
    content: 对改动文件跑 `ReadLints`，确保无编译级问题。
    status: completed
isProject: false
---

# MotionEditor 固定 gizmo 屏幕尺寸（方案三）

## 需求语义（已确认）

- **固定量**：屏幕空间“环直径（px）”固定（slider 控制 diameterPx）。
- **生效范围**：`Local + Screen` 两种 facingMode 都生效。

## 现状与切入点

- gizmo 环半径目前在两侧都基于 `boneLen`（会随骨骼变化）
  - 渲染：`Renderer.makeSkeletonRotationGizmoRingTriangleVertices(...)`
  - 命中：`MotionEditorSkeletonGizmoController.gizmoHitTestAxis(...)` 依赖 `GizmoFrame.radius`
- tube 粗细已有 `desiredTubeRadiusPx` 的像素估算，但环的“半径”仍是 model-space 由骨骼决定。

## 总体方案（SharedHost 抽统一尺寸换算）

把“给定中心点与相机/投影/viewport，把屏幕 px 直径换算成 model-space 半径”的逻辑抽到 SharedHost，渲染与命中都调用它。

```mermaid
graph TD
PanelUI-->ToolState
ToolState-->Phase1Runtime
Phase1Runtime-->RenderItem
Phase1Runtime-->GizmoController
RenderItem-->Renderer
GizmoController-->CpuHitTest
Renderer-->GizmoSizing
CpuHitTest-->GizmoSizing
```



## 关键改动点

### 1) 新增 SharedHost 工具：`GizmoSizing`

新增文件：`GameEngine_Ver_1/SharedHost/Rendering/GizmoSizing.swift`

- 提供函数（示例签名）：
  - `static func modelRadiusForScreenDiameterPx(centerModel: SIMD3<Float>, diameterPx: Float, viewModel: simd_float4x4, proj: simd_float4x4, viewportRectPxTopLeft: CGRect) -> Float`
- 算法要点：
  - 从 `invViewModel.columns.0` 得到 `rightModel`（单位化）
  - 将 `center` 与 `center + rightModel * 1` 用 `mvp = proj * viewModel` 投影到 top-left 像素坐标
  - `pxPerModel = length(px1 - px0)`
  - `radiusModel = (diameterPx * 0.5) / pxPerModel`
  - 加 `min/max` clamp 与投影失败 fallback（例如返回 `nil` 或返回一个合理默认）

### 2) ToolState 增加固定尺寸状态

修改：`GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolState.swift`

- 新增：
  - `gizmoFixedSizeEnabled: Bool`（默认 `false`）
  - `gizmoFixedDiameterPx: Float`（默认建议 160）
  - getter/setter + observers（模式同 `gizmoFacingMode`）

### 3) iOS/macOS 面板增加开关 + 尺寸滑条

修改：

- `GameEngine_Ver_1/MotionEditorApp/UI/iOS/MotionEditorGizmoPanelView_iOS.swift`
  - 在 `stack` 中加入：
    - `UISwitch`（Fixed Size）
    - `UISlider`（Diameter px）
  - slider 在开关关闭时 disabled（或隐藏）
  - 与 `MotionEditorToolState` 双向绑定（observer 回填 + UI -> ToolState）
- `GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorGizmoPanelView_macOS.swift`
  - 使用 `NSButton(checkbox)` 或 `NSSwitch` + `NSSlider`
  - 保持现有“填满宽度”的约束策略（参考 sliderX/Y/Z 处理）

### 4) RenderItem 携带 gizmo 固定尺寸参数（给 Renderer 用）

修改：`GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift`（`struct RenderItem`）

- 新增字段（带默认值，避免影响其它 call sites）：
  - `debugSkeletonGizmoFixedSizeEnabled: Bool = false`
  - `debugSkeletonGizmoFixedDiameterPx: Float = 160`

### 5) Renderer 使用 GizmoSizing 计算固定半径

修改：`GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift`

- 在 `makeSkeletonRotationGizmoRingTriangleVertices(...)` 中：
  - 若 `item.debugSkeletonGizmoFixedSizeEnabled == true`：
    - 用 `GizmoSizing.modelRadiusForScreenDiameterPx(...)` 得到 `radius`
  - 否则沿用现有 `boneLen * 0.35` 的半径
- face-on / activeAxis / half-ring / Local 背半环虚线规则保持原样；只是 ring 的 `radius` 来源变为“固定/骨骼”二选一。

### 6) CPU hit-test 同步固定半径（前半环优先逻辑保持）

修改：`GameEngine_Ver_1/MotionEditorApp/Runtime/SkeletonEditing/MotionEditorSkeletonGizmoController.swift`

- 增加 controller 状态（与现有 `facingMode/dragMode` 类似，每帧由 runtime 设置）：
  - `var fixedSizeEnabled: Bool = false`
  - `var fixedDiameterPx: Float = 160`
- 在 `gizmoHitTestAxis(positionPxTopLeft:..., lens:..., viewMatrix:..., modelMatrix:...)` wrapper 中：
  - 计算 `proj = lens.projectionMatrix(aspect:)`
  - 若 `fixedSizeEnabled`：
    - `var frame2 = frame; frame2.radius = GizmoSizing.modelRadiusForScreenDiameterPx(centerModel: frame.center, diameterPx: fixedDiameterPx, viewModel: viewModel, proj: proj, viewportRectPxTopLeft: vp)`
    - 再调用内部 `gizmoHitTestAxis(ray:..., frame: frame2, ...)`

### 7) Phase1Runtime 把 ToolState 值写入 RenderItem + Controller

修改：`GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift`

- 每帧读取：
  - `let fixedOn = ctx.tools.getGizmoFixedSizeEnabled()`
  - `let fixedDiaPx = ctx.tools.getGizmoFixedDiameterPx()`
- 设置：
  - `gizmoController.fixedSizeEnabled = fixedOn`
  - `gizmoController.fixedDiameterPx = fixedDiaPx`
- 构建渲染 item 时写入：
  - `debugSkeletonGizmoFixedSizeEnabled = fixedOn`
  - `debugSkeletonGizmoFixedDiameterPx = fixedDiaPx`
- （可选但建议）在 ring drag start 保存 `RingDragState.frame` 前，也用同一 helper 把 `frame.radius` 改为固定半径，避免 debug/UI 里半径信息出现不一致。

## 默认参数建议

- `fixedDiameterPx` 默认：160
- slider 范围：80–320（步进 iOS 连续 / macOS continuous）
- clamp（model 半径）：例如 0.03–0.5，避免极端相机/投影导致过大过小

## 验收点

- 开关关闭：行为与现在一致（随骨骼/镜头变化）
- 开关开启：
  - 不同骨骼切换时 gizmo 屏幕直径保持稳定
  - 缩放/拉近拉远相机时 gizmo 屏幕直径保持稳定
  - hover/drag 的命中区域与显示一致（背半环虚线空段不可点、前半环优先）

