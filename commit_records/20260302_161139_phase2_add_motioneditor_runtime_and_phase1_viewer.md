20260302_161139_phase2_add_motioneditor_runtime_and_phase1_viewer

## 目的

为方案三（真正的 MotionEditorEngine）准备 runtime 侧最小契约与 Phase 1 运行时实现，目标能力：

- 加载并显示 `fbx-nier.glb`（网格 + 骨骼 debug overlay）
- orbit 相机交互手感与 `Nier2BSkeletonViewerScene` 保持一致（Phase1 先复用 SharedHost 的 orbit 控制器）

> 注意：本阶段只实现 **MotionEditorRuntime**（runtime），还没有实现 **MotionEditorEngine : ShellEngine**，也尚未接入 MainShell 的 editor slot（Phase3/4 再接线）。

## 修改前

MotionEditorApp 目录下只有占位文件（用于保留目录结构），没有实际 runtime/接口实现：

```text
# File: GameEngine_Ver_1/MotionEditorApp/Runtime/
# Purpose: 仅占位（无真实实现）
Keep_MotionEditorRuntime.swift
```

## 修改后

新增 MotionEditor runtime 侧最小接口与 Phase 1 viewer runtime：

```text
# File: GameEngine_Ver_1/MotionEditorApp/Runtime/
# Purpose: Phase2 新增 runtime 契约 + Phase1 viewer runtime
MotionEditorRuntime.swift
MotionEditorPhase1Runtime.swift
Keep_MotionEditorRuntime.swift
```

## 新增 1：MotionEditor runtime 契约

```swift
// File: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorRuntime.swift
// Struct: MotionEditorHostFrameContext
// Protocol: MotionEditorRuntime
// Purpose:
// - Host（未来的 MotionEditorEngine）提供 display/input/assets/pick 等服务
// - Runtime 只维护编辑器状态并输出 RenderFrame
struct MotionEditorHostFrameContext {
    let display: PresentationSystem.DisplayState
    let viewportLayout: ViewportSystem.ViewportLayout
    let rawInput: InputSystem.InputSnapshot
    let assets: AssetManager
    let requestPointerCapture: (PresentationSystem.PointerCaptureMode) -> Void
    let requestPick: (RenderPickRequest) -> Void
    let takeLatestPickResults: () -> [RenderPickResult]
}

protocol MotionEditorRuntime: AnyObject {
    func tick(ctx: MotionEditorHostFrameContext) -> RenderFrame
    func onFocusLost()
}
```

## 新增 2：Phase 1 runtime（fbx-nier.glb + skeleton + orbit 相机）

```swift
// File: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Class: MotionEditorPhase1Runtime
// Function: tick(ctx:) / onFocusLost()
// Purpose:
// - 输出一个 RenderFrame，包含一个 RenderItem(mesh: .glb(name: "fbx-nier"))
// - 开启 debugDrawSkeleton，叠加骨骼
// - 相机交互复用 OrbitCameraControllerSystem.step(...)，并初始化相机参数对齐 Nier2BSkeletonViewerScene
final class MotionEditorPhase1Runtime: MotionEditorRuntime {
    func tick(ctx: MotionEditorHostFrameContext) -> RenderFrame {
        OrbitCameraControllerSystem.step(/* ... */)
        return RenderFrame(camera: RenderCamera(viewMatrix: orbitRig.viewMatrix, lens: lens),
                           lighting: RenderLightingRig.headlightPoint(),
                           items: [RenderItem(mesh: .glb(name: "fbx-nier"),
                                             shading: .litLambert,
                                             modelMatrix: matrix_identity_float4x4,
                                             skinningMode: .restPose,
                                             debugDrawSkeleton: true,
                                             debugSkeletonStyle: .rods3D(radiusModel: 0.03, sides: 10, capped: true))])
    }
}
```

## 备注 / 下一步

- Phase3 将实现 `MotionEditorEngine : ShellEngine`，把 Presentation/Input/Viewport/Renderer/AssetManager 组合起来，并调用 `MotionEditorRuntime.tick(ctx:)` 输出 RenderFrame 再交给 Renderer 绘制。\n
- Phase4 将把 MainShell 的 editor slot 从 `EditorStubGameInstance` 替换为 `MotionEditorEngine`。

