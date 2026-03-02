20260302_170413_phase6_motioneditor_cpu_picking_and_native_gizmo_panel

## 目的

在 **MotionEditor（Editor 模式）** 实现：

- **骨骼点击选中（CPU picking）**：点击骨骼段选中 child joint index
- **选中高亮 + Gizmo（Metal 绘制）**：沿用 `Renderer.RenderItem` 的 debug 字段输出
- **独立原生面板（UIView/NSView）**：提供 X/Y/Z 角度 slider（deg）控制旋转，不再用 Metal/ImmediateUI 绘制面板
- **姿态真实可编辑**：slider 驱动每 joint 的 extra local rotation，并重建 `jointMatricesModel` palette

本阶段采用 **方案3（面板生命周期由 `MotionEditorEngine.bind/unbind` 负责）**，并按要求使用 **CPU picking**（不走 `Renderer.requestPick` 的 GPU picking）。

## 修改前

### 1) MotionEditor 没有原生 UI 面板（没有 UIView/NSView）

Editor 仅渲染模型与骨骼；没有独立的 gizmo 控制面板。

### 2) MotionEditor 没有骨骼选中/旋转编辑链路

`MotionEditorPhase1Runtime` 的输出仅包含：

- mesh：`fbx-nier.glb`
- `debugDrawSkeleton = true`
- orbit 相机交互

但没有：CPU picking、选中 joint、高亮、gizmo、以及对 `jointMatricesModel` 的显式姿态输出。

## 修改后

### A) 新增工具事件/状态通道（UI -> Runtime）

新增工具事件与工具状态（线程安全队列 + selectedJoint 共享状态）：

```swift
// File: GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolEvents.swift
// Purpose: MotionEditor 原生面板产生的工具事件定义（axis + slider 交互）
enum MotionEditorGizmoAxis: String, Equatable { case x, y, z }
enum MotionEditorToolEvent: Equatable {
    case gizmoSliderBegan(axis: MotionEditorGizmoAxis)
    case gizmoSliderChanged(axis: MotionEditorGizmoAxis, valueDeg: Float)
    case gizmoSliderEnded(axis: MotionEditorGizmoAxis)
}
```

```swift
// File: GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolState.swift
// Class: MotionEditorToolState
// Purpose:
// - UI 面板 enqueue 事件；runtime 每帧 drainEvents 消费
// - selectedJointIndex 用于 runtime -> UI（面板显示当前选中）
final class MotionEditorToolState {
    func enqueue(_ e: MotionEditorToolEvent)
    func drainEvents() -> [MotionEditorToolEvent]
    func getSelectedJointIndex() -> Int?
    func setSelectedJointIndex(_ idx: Int?)
}
```

并把 `tools` 注入 runtime 每帧上下文：

```swift
// File: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorRuntime.swift
// Struct: MotionEditorHostFrameContext
// Purpose: Host 每帧将 tools 注入 runtime（UI 事件与状态通道）
struct MotionEditorHostFrameContext {
    let assets: AssetManager
    let tools: MotionEditorToolState
    // ...
}
```

### B) 方案3：由 MotionEditorEngine 负责面板创建/销毁（bind/unbind）

`MotionEditorEngine` 持有 `tools`，并在平台 bind 时创建并添加原生面板；unbind 时移除：

```swift
// File: GameEngine_Ver_1/MotionEditorApp/Engine/MotionEditorEngine.swift
// Class: MotionEditorEngine
// Function: bind/unbind (iOS/macOS)
// Purpose:
// - 方案3：面板生命周期绑定在 MotionEditorEngine（而非 MainShell VC）
// - 面板通过 tools.enqueue(...) 把 slider 事件送入 runtime
final class MotionEditorEngine: ShellEngine {
    private let tools = MotionEditorToolState()

#if os(iOS) || os(visionOS)
    private var gizmoPanel: MotionEditorGizmoPanelView_iOS?
    func bind(view: UIView, scene: UIWindowScene?, rootViewController: UIViewController?) { /* addSubview(panel) */ }
    func unbind() { /* remove panel */ }
#elseif os(macOS)
    private var gizmoPanel: MotionEditorGizmoPanelView_macOS?
    func bind(view: NSView, window: NSWindow) { /* addSubview(panel) */ }
    func unbind() { /* remove panel */ }
#endif
}
```

原生面板实现（不走 Metal）：

```swift
// File: GameEngine_Ver_1/MotionEditorApp/UI/iOS/MotionEditorGizmoPanelView_iOS.swift
// Class: MotionEditorGizmoPanelView_iOS
// Purpose: UIView 面板，提供 X/Y/Z slider，并通过 tools.enqueue 发送事件
// Note: 仅在 iOS/visionOS 编译（#if os(iOS) || os(visionOS)）
final class MotionEditorGizmoPanelView_iOS: UIView {
    // slider touchDown/valueChanged/touchUp* -> tools.enqueue(.gizmoSlider*)
}
```

```swift
// File: GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorGizmoPanelView_macOS.swift
// Class: MotionEditorGizmoPanelView_macOS
// Purpose: NSView 面板，提供 X/Y/Z NSSlider，并通过 tools.enqueue 发送事件
// Note: 仅在 macOS 编译（#if os(macOS)）
final class MotionEditorGizmoPanelView_macOS: NSView {
    // TrackingSlider.mouseDown -> began/ended，action -> changed
}
```

### C) CPU picking + 姿态编辑 controller（纯逻辑，不依赖 Game World）

新增控制器，迁移/改写 `Nier2BSkeletonViewerScene` 的关键算法，面向 MotionEditor：

```swift
// File: GameEngine_Ver_1/MotionEditorApp/Runtime/SkeletonEditing/MotionEditorSkeletonGizmoController.swift
// Class: MotionEditorSkeletonGizmoController
// Purpose:
// - CPU picking：invMVP unproject ray + ray/segment 最近距离，返回 child joint index
// - 姿态编辑：extraLocalRot + 重建 jointMatricesModel palette（MODEL space）
// - gizmo 轴的局部旋转轴 axisLocal（用于 slider delta 应用）
final class MotionEditorSkeletonGizmoController {
    func ensureSkeletonLoadedIfNeeded(assets: AssetManager, resourceName: String) -> GltfSkeletonDebugLoader.SkeletonDebugData?
    func cpuPickJointIndex(positionPxTopLeft: CGPoint, viewportRectPxTopLeft: CGRect, lens: PerspectiveLens, viewMatrix: simd_float4x4, modelMatrix: simd_float4x4, skeletonStyle: RenderDebugSkeletonStyle) -> Int?
    func applyRotationDelta(jointIndex: Int, axisLocal: SIMD3<Float>, deltaAngleRad: Float)
    func rebuildPalette() -> [simd_float4x4]?
}
```

### D) 接入 MotionEditorPhase1Runtime（选中 + slider 旋转 + Metal gizmo）

`MotionEditorPhase1Runtime` 在每帧：

1. `ctx.tools.drainEvents()` 消费 slider 事件并应用旋转（delta）
2. CPU picking：点击/轻触选中骨骼段（child joint index），并 `ctx.tools.setSelectedJointIndex(...)` 反馈给面板显示
3. slider 拖动期间抑制 orbit 相机输入（避免冲突）
4. 输出 `RenderItem`：写入 `debugSelectedSkeletonBone / debugShowSkeletonRotationGizmo / debugSkeletonGizmoJointIndex / debugGizmoActiveAxis` 以及 `jointMatricesModel`

```swift
// File: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Class: MotionEditorPhase1Runtime
// Function: tick(ctx:)
// Purpose: 处理工具事件 + CPU picking，产出带选中与 gizmo 的 RenderFrame
final class MotionEditorPhase1Runtime: MotionEditorRuntime {
    func tick(ctx: MotionEditorHostFrameContext) -> RenderFrame {
        let toolEvents = ctx.tools.drainEvents()
        // gizmoSliderBegan/Changed/Ended -> applyRotationDelta(...)

        // CPU picking -> selectedChildJointIndex
        // macOS：left mouse press edge
        // iOS：touch ended + 小位移阈值作为 tap 近似

        // RenderItem 输出：
        // - debugSelectedSkeletonBone = selectedChild
        // - debugShowSkeletonRotationGizmo = (selectedChild != nil)
        // - debugSkeletonGizmoJointIndex = resolved joint
        // - jointMatricesModel = palette（显式姿态）
    }
}
```

## 行为变化（验收点）

- Editor 模式下出现独立 **UIView/NSView** gizmo 面板（非 Metal UI）。\n
- 点击骨骼段可选中 joint；选中后骨骼高亮与 gizmo 显示由 **Metal** 绘制。\n
- 拖动 X/Y/Z slider（deg）会实时改变骨骼姿态（通过 `jointMatricesModel` 显式 palette）。\n
- 拖动 slider 时 orbit 相机输入被抑制，避免交互冲突。\n

