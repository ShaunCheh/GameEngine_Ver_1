# 20260309_215214_fbx_gizmo_fixed_world_radius

## 背景

这次修改针对 imported `FBX` 的骨骼编辑 `gizmo` 过小问题。

根因不是骨架骨棒样式，而是 `gizmo` 半径本身仍然沿用“模型空间骨长驱动”的旧逻辑，最终又被 imported `FBX` 的 `modelMatrix * fbxPreviewMeshScale` 一起缩小。

本轮目标是：

- 将 imported `FBX` 的骨骼编辑 `gizmo` 改成固定世界半径
- 保证显示半径和交互半径一致，避免只改显示、不改命中测试
- 不去改原有 `fbx-nier.glb` 的默认 `gizmo` 行为

本轮修改文件：

- `GameEngine_Ver_1/MotionEditorApp/Runtime/SkeletonEditing/MotionEditorSkeletonGizmoController.swift`
- `GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift`
- `GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift`

## 时间戳来源

```bash
# 当前时间戳
date +"%Y%m%d_%H%M%S"
```

```text
20260309_215214
```

## 1. `MotionEditorSkeletonGizmoController` 增加固定世界半径配置

### 修改前

`GizmoController` 只有固定屏幕尺寸配置，没有固定世界半径配置。

```swift
// GameEngine_Ver_1/MotionEditorApp/Runtime/SkeletonEditing/MotionEditorSkeletonGizmoController.swift
// 函数: 类型字段定义
// 修改前: 只有 fixedSizeEnabled / fixedDiameterPx，没有 fixed world radius 开关
var targetJoint: GizmoTargetJoint = .parent
var facingMode: RenderGizmoFacingMode = .screen
var dragMode: GizmoDragMode = .delta
var snapStepDeg: Float = 15.0
var fixedSizeEnabled: Bool = false
var fixedDiameterPx: Float = 160.0
```

### 修改后

新增 `fixedWorldRadiusEnabled` 和 `fixedWorldRadius`，把“固定世界半径”从临时判断收成 controller 的正式能力。

```swift
// GameEngine_Ver_1/MotionEditorApp/Runtime/SkeletonEditing/MotionEditorSkeletonGizmoController.swift
// 函数: 类型字段定义
// 修改后: 新增 fixed world radius 配置，供 FBX gizmo 使用
var targetJoint: GizmoTargetJoint = .parent
var facingMode: RenderGizmoFacingMode = .screen
var dragMode: GizmoDragMode = .delta
var snapStepDeg: Float = 15.0
var fixedSizeEnabled: Bool = false
var fixedDiameterPx: Float = 160.0
var fixedWorldRadiusEnabled: Bool = false
var fixedWorldRadius: Float = 0.12
```

## 2. `gizmoFrameForJoint(...)` 从“骨长驱动半径”改为“可选固定世界半径”

### 修改前

`gizmoFrameForJoint(...)` 的半径完全依赖骨长：

```swift
// GameEngine_Ver_1/MotionEditorApp/Runtime/SkeletonEditing/MotionEditorSkeletonGizmoController.swift
// 函数: gizmoFrameForJoint(...)
// 修改前: gizmo 半径按骨长在模型空间中计算，会继续随 modelMatrix 缩放
let boneLen = simd_length(posJ - posP)
let radius: Float = {
    let minR: Float = 0.06
    let maxR: Float = 0.18
    let r = boneLen * 0.35
    return min(maxR, max(minR, r.isFinite ? r : minR))
}()
```

### 修改后

现在优先判断 `fixedWorldRadiusEnabled`。如果开启，就把世界半径按 `modelMatrix` 的均匀尺度换算回模型空间半径，这样 imported `FBX` 即使整体缩小，`gizmo` 视觉尺寸也不会跟着一起缩。

```swift
// GameEngine_Ver_1/MotionEditorApp/Runtime/SkeletonEditing/MotionEditorSkeletonGizmoController.swift
// 函数: approxUniformScale(...), gizmoFrameForJoint(...)
// 修改后: 优先使用固定世界半径；否则才回退到原来的骨长驱动半径
private func approxUniformScale(_ m: simd_float4x4) -> Float {
    let x = SIMD3<Float>(m.columns.0.x, m.columns.0.y, m.columns.0.z)
    let y = SIMD3<Float>(m.columns.1.x, m.columns.1.y, m.columns.1.z)
    let z = SIMD3<Float>(m.columns.2.x, m.columns.2.y, m.columns.2.z)
    let sx = simd_length(x)
    let sy = simd_length(y)
    let sz = simd_length(z)
    return max(1e-4, (sx + sy + sz) / 3)
}

let radius: Float = {
    if fixedWorldRadiusEnabled {
        return max(0, fixedWorldRadius / approxUniformScale(modelMatrix))
    }
    let minR: Float = 0.06
    let maxR: Float = 0.18
    let boneLen = simd_length(posJ - posP)
    let r = boneLen * 0.35
    return min(maxR, max(minR, r.isFinite ? r : minR))
}()
```

## 3. `Renderer` 增加 gizmo 固定世界半径字段，保证显示侧和交互侧一致

### 修改前

`RenderItem` 只有 gizmo 固定屏幕尺寸字段，没有固定世界半径字段。

```swift
// GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift
// 函数: RenderItem 字段定义
// 修改前: 渲染侧只知道固定屏幕直径，不知道 fixed world radius
var debugSkeletonGizmoFacingMode: RenderGizmoFacingMode
var debugSkeletonGizmoFixedSizeEnabled: Bool
var debugSkeletonGizmoFixedDiameterPx: Float
var debugHoveredSkeletonBone: Int?
```

### 修改后

`RenderItem` 新增 `debugSkeletonGizmoFixedWorldRadiusEnabled` / `debugSkeletonGizmoFixedWorldRadius`，用于把固定世界半径从 runtime 传到 renderer。

```swift
// GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift
// 函数: RenderItem 字段定义, RenderItem.init(...)
// 修改后: 渲染侧显式支持 gizmo fixed world radius
var debugSkeletonGizmoFacingMode: RenderGizmoFacingMode
var debugSkeletonGizmoFixedSizeEnabled: Bool
var debugSkeletonGizmoFixedDiameterPx: Float
var debugSkeletonGizmoFixedWorldRadiusEnabled: Bool
var debugSkeletonGizmoFixedWorldRadius: Float
var debugHoveredSkeletonBone: Int?

init(
    mesh: RenderMeshResource,
    shading: MeshShadingMode,
    modelMatrix: simd_float4x4,
    backfaceCullingEnabled: Bool = true,
    skinningMode: RenderSkinningMode = .none,
    jointMatricesModel: [simd_float4x4]? = nil,
    debugDrawAxes: Bool = false,
    debugDrawSkeleton: Bool = false,
    debugSkeletonStyle: RenderDebugSkeletonStyle = .lines,
    debugSkeletonDepthMode: RenderLineDepthMode = .overlay,
    debugSkeletonPickable: Bool = false,
    debugSelectedSkeletonBone: Int? = nil,
    debugSkeletonGizmoJointIndex: Int? = nil,
    debugSkeletonGizmoFacingMode: RenderGizmoFacingMode = .local,
    debugSkeletonGizmoFixedSizeEnabled: Bool = false,
    debugSkeletonGizmoFixedDiameterPx: Float = 160.0,
    debugSkeletonGizmoFixedWorldRadiusEnabled: Bool = false,
    debugSkeletonGizmoFixedWorldRadius: Float = 0.12,
    debugHoveredSkeletonBone: Int? = nil,
    debugSkeletonBaseColor: SIMD3<Float> = SIMD3<Float>(0, 1, 0),
    debugSkeletonHoverColor: SIMD3<Float> = SIMD3<Float>(0.10, 0.80, 1.0),
    debugSkeletonSelectedColor: SIMD3<Float> = SIMD3<Float>(1.0, 0.92, 0.10),
    debugShowSkeletonRotationGizmo: Bool = false,
    debugGizmoHotAxis: RenderGizmoAxis? = nil,
    debugGizmoActiveAxis: RenderGizmoAxis? = nil
) {
    self.debugSkeletonGizmoFixedWorldRadiusEnabled = debugSkeletonGizmoFixedWorldRadiusEnabled
    self.debugSkeletonGizmoFixedWorldRadius = debugSkeletonGizmoFixedWorldRadius
}
```

## 4. `Renderer` 的 gizmo ring 半径同步改成固定世界半径

### 修改前

渲染侧 `makeSkeletonRotationGizmoRingTriangleVertices(...)` 也独立按骨长重算了一套半径。

```swift
// GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift
// 函数: makeSkeletonRotationGizmoRingTriangleVertices(...)
// 修改前: gizmo ring 半径仍按骨长计算，显示会继续跟模型缩放
let boneLen = simd_length(posJ - posP)
let radius: Float = {
    if fixedSizeEnabled {
        if let r = GizmoSizing.modelRadiusForScreenDiameterPx(
            centerModel: center,
            diameterPx: fixedDiameterPx,
            viewModel: viewModel,
            proj: proj,
            viewportRectPxTopLeft: viewportRectPxTopLeft,
            clampRadiusModel: 0.03...0.60
        ) {
            return r
        }
    }
    let minR: Float = 0.06
    let maxR: Float = 0.18
    let r = boneLen * 0.35
    return min(maxR, max(minR, r.isFinite ? r : minR))
}()
```

### 修改后

渲染侧现在和 controller 一样，优先支持固定世界半径，这样“显示半径”和“交互半径”就不会分叉。

```swift
// GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift
// 函数: makeSkeletonRotationGizmoRingTriangleVertices(...)
// 修改后: 渲染侧优先支持 fixed world radius，保证显示和交互一致
@inline(__always)
func approxUniformScale(_ m: simd_float4x4) -> Float {
    let x = SIMD3<Float>(m.columns.0.x, m.columns.0.y, m.columns.0.z)
    let y = SIMD3<Float>(m.columns.1.x, m.columns.1.y, m.columns.1.z)
    let z = SIMD3<Float>(m.columns.2.x, m.columns.2.y, m.columns.2.z)
    let sx = simd_length(x)
    let sy = simd_length(y)
    let sz = simd_length(z)
    return max(1e-4, (sx + sy + sz) / 3)
}

let radius: Float = {
    if fixedSizeEnabled {
        if let r = GizmoSizing.modelRadiusForScreenDiameterPx(
            centerModel: center,
            diameterPx: fixedDiameterPx,
            viewModel: viewModel,
            proj: proj,
            viewportRectPxTopLeft: viewportRectPxTopLeft,
            clampRadiusModel: 0.03...0.60
        ) {
            return r
        }
    }
    if fixedWorldRadiusEnabled {
        return max(0, fixedWorldRadius / approxUniformScale(viewModel))
    }
    let minR: Float = 0.06
    let maxR: Float = 0.18
    let boneLen = simd_length(posJ - posP)
    let r = boneLen * 0.35
    return min(maxR, max(minR, r.isFinite ? r : minR))
}()
```

## 5. `MotionEditorPhase1Runtime` 只给 imported `FBX` 路径启用固定世界半径

### 修改前

`Phase 4` 之前，runtime 没有给 `fbxGizmoController` / `fbxGlobalPoseController` 配任何固定世界半径。

```swift
// GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: init()
// 修改前: FBX gizmo controller 没有固定世界半径设置
init() {
    var rig = OrbitCameraRig(target: SIMD3<Float>(0, 0, 1.0), distance: 3.2)
    rig.rotate(yawRadians: 0, pitchRadians: -0.45)
    self.orbitRig = rig
}
```

### 修改后

现在只给 imported `FBX` 使用的两个 controller 打开固定世界半径，`fbx-nier.glb` 的原 controller 不动。

```swift
// GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: init()
// 修改后: 只给 imported FBX 相关 controller 启用 fixed world radius
init() {
    var rig = OrbitCameraRig(target: SIMD3<Float>(0, 0, 1.0), distance: 3.2)
    rig.rotate(yawRadians: 0, pitchRadians: -0.45)
    self.orbitRig = rig
    fbxGizmoController.fixedWorldRadiusEnabled = true
    fbxGizmoController.fixedWorldRadius = 0.12
    fbxGlobalPoseController.fixedWorldRadiusEnabled = true
    fbxGlobalPoseController.fixedWorldRadius = 0.12
}
```

同时把这两个字段继续往 `RenderItem` 上传，保证 FBX gizmo 的渲染路径也能拿到同一份配置。

```swift
// GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: makeFrame(...)
// 修改后: 将 gizmo fixed world radius 配置从 runtime 传给 RenderItem
debugSkeletonGizmoFacingMode: gizmoController.facingMode,
debugSkeletonGizmoFixedSizeEnabled: gizmoController.fixedSizeEnabled,
debugSkeletonGizmoFixedDiameterPx: gizmoController.fixedDiameterPx,
debugSkeletonGizmoFixedWorldRadiusEnabled: gizmoController.fixedWorldRadiusEnabled,
debugSkeletonGizmoFixedWorldRadius: gizmoController.fixedWorldRadius,
```

```swift
// GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: makeFrame(...)
// 修改后: imported FBX item 也显式携带 fixed world radius 配置
debugSkeletonGizmoFacingMode: (importedPreviewSkeletonRenderActive && selectedPreviewContext?.index == i) ? fbxGizmoController.facingMode : .screen,
debugSkeletonGizmoFixedSizeEnabled: (importedPreviewSkeletonRenderActive && selectedPreviewContext?.index == i) ? fbxGizmoController.fixedSizeEnabled : false,
debugSkeletonGizmoFixedDiameterPx: (importedPreviewSkeletonRenderActive && selectedPreviewContext?.index == i) ? fbxGizmoController.fixedDiameterPx : 160,
debugSkeletonGizmoFixedWorldRadiusEnabled: (importedPreviewSkeletonRenderActive && selectedPreviewContext?.index == i) ? fbxGizmoController.fixedWorldRadiusEnabled : false,
debugSkeletonGizmoFixedWorldRadius: (importedPreviewSkeletonRenderActive && selectedPreviewContext?.index == i) ? fbxGizmoController.fixedWorldRadius : 0.12,
```

## 6. 修改结果

这次修改后：

- imported `FBX` 的 `gizmo` 半径不再跟着 `fbxPreviewMeshScale` 一起缩小
- controller 交互半径和 renderer 显示半径已经统一
- 只给 imported `FBX` 路径启用了 fixed world radius，没有去改 `fbx-nier.glb`

当前默认值：

- `fixedWorldRadius = 0.12`

## 7. 检查情况

本轮已做代码级检查：

- `ReadLints` 对以下文件未报新增错误
  - `GameEngine_Ver_1/MotionEditorApp/Runtime/SkeletonEditing/MotionEditorSkeletonGizmoController.swift`
  - `GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift`
  - `GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift`

本轮没有新增提交，也没有修改任何现有 `.md` 文件，只新增了这份记录文件。
