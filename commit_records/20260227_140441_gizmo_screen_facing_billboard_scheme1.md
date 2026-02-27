20260227_142101_gizmo_screen_facing_billboard_scheme1

## 需求

实现“方案一”：让 gizmo 始终朝向屏幕（billboard），并提供菜单可切换（屏幕/骨骼local），默认屏幕朝向。

关键确认：

- **旋转中心**仍然在 joint 连接处（`posJ`）
- **朝向**改为跟随 camera（使用 camera basis 在 MODEL space 的表达）
- **旋转语义**变为绕 camera right/up/forward 三轴（在拖拽开始时锁定并转换到 joint local）

## 修改前 / 修改后（如实说明）

- **修改前**
  - gizmo 的三环朝向来自骨骼自身坐标系（从 joint global 提取并正交化得到 `x/y/z`）\n
  - gizmo 会随骨骼姿态倾斜（视角不好时环会“斜着一片”，交互不友好）

- **修改后**
  - 增加 `RenderGizmoFacingMode { local, screen }`，并在菜单中提供切换\n
  - `screen` 模式下三环朝向使用 camera basis（MODEL space），视觉上始终正对屏幕\n
  - 交互（hit-test/测角）与渲染使用同一套 `GizmoFrame`（拖拽开始锁定），避免抖动\n
  - 旋转应用改为使用拖拽开始时锁定的 `axisLocal`（把 camera 轴投影到 joint local）\n

## 关键改动（代码）

### 1) 新增 facing mode，并贯穿 World → RenderGather → RenderItem

```swift
// GameEngine_Ver_1/Rendering/Renderer.swift
// enum RenderGizmoFacingMode: gizmo 朝向模式
enum RenderGizmoFacingMode: String, Equatable {
    case local
    case screen
}
```

```swift
// GameEngine_Ver_1/World/World.swift
// RenderableComponent: 透传 gizmo 朝向模式
var debugSkeletonGizmoFacingMode: RenderGizmoFacingMode
```

```swift
// GameEngine_Ver_1/Systems/RenderGatherSystem.swift
// gatherRenderItems(from:): World → RenderItem 透传
debugSkeletonGizmoFacingMode: r.debugSkeletonGizmoFacingMode,
```

```swift
// GameEngine_Ver_1/Rendering/Renderer.swift
// RenderItem: 接收 gizmo 朝向模式
var debugSkeletonGizmoFacingMode: RenderGizmoFacingMode
```

### 2) Scene：菜单切换 + 默认 screen，并写回 renderable

```swift
// GameEngine_Ver_1/Runtime/Scenes/Nier2BSkeletonViewerScene.swift
// debugMenuSections(): Gizmo 朝向切换（默认 screen）
.selectOne(
    id: "viewer.nier2b.skeleton.gizmoFacingMode",
    title: "Gizmo 朝向 / Gizmo Facing",
    options: [
        DebugMenuOption(id: "screen", title: "屏幕 / Screen (Billboard)"),
        DebugMenuOption(id: "local", title: "骨骼 / Local"),
    ],
    get: { self.gizmoFacingMode.rawValue },
    set: { newValue in
        if let v = RenderGizmoFacingMode(rawValue: newValue) {
            self.gizmoFacingMode = v
            self.writeGizmoFacingModeToWorld(v)
        }
    }
)
```

### 3) Renderer：screen 模式用 camera basis 生成三环（仍以 joint 为中心）

```swift
// GameEngine_Ver_1/Rendering/Renderer.swift
// gizmo 绘制处：screen 模式下由 invViewModel 得到 camera basis（MODEL space）并 override ring basis
let basisOverrideModel: (x: SIMD3<Float>, y: SIMD3<Float>, z: SIMD3<Float>)? = {
    guard item.debugSkeletonGizmoFacingMode == .screen else { return nil }
    let invViewModel = simd_inverse(viewModel)
    // right/up/forward in MODEL space
    // ... normalize + orthonormalize ...
    return (right, up, forward)
}()

let gizmoVerts = Self.makeSkeletonRotationGizmoRingTriangleVertices(
    skeleton: skel,
    jointMatricesModel: skinMats,
    jointIndex: gizmoJoint,
    hotAxis: item.debugGizmoHotAxis,
    activeAxis: item.debugGizmoActiveAxis,
    basisOverrideModel: basisOverrideModel
)
```

### 4) Scene：screen 模式用 camera basis 构建 `GizmoFrame`，拖拽开始锁定并转换出 `axisLocal`

```swift
// GameEngine_Ver_1/Runtime/Scenes/Nier2BSkeletonViewerScene.swift
// GizmoDragState: 增加 axisLocal（拖拽开始锁定）
var frame: GizmoFrame
var axisLocal: SIMD3<Float>
```

```swift
// GameEngine_Ver_1/Runtime/Scenes/Nier2BSkeletonViewerScene.swift
// gizmoFrameForJoint(_:): screen 模式下返回 camera basis（MODEL space），center 仍为 posJ
case .screen:
    let modelMatrix = (world.transforms[ownerEntity] ?? Transform.identity).matrix
    let viewModel = orbitRig.viewMatrix * modelMatrix
    let invViewModel = simd_inverse(viewModel)
    // right/up/forward in MODEL space
    return (right, up, forward)
```

```swift
// GameEngine_Ver_1/Runtime/Scenes/Nier2BSkeletonViewerScene.swift
// Press edge：把 axisModel（来自锁定 frame.x/y/z）转换到 joint local 并锁定
var a = SIMD3<Float>(
    simd_dot(axisModel, jb.x),
    simd_dot(axisModel, jb.y),
    simd_dot(axisModel, jb.z)
)
// normalize -> axisLocal
```

并且 `applyGizmoRotationDelta/Absolute` 改为使用 `axisLocal` 生成 `dq`，而不是固定 (1,0,0)/(0,1,0)/(0,0,1)。

## 验证点

- 默认 `screen`：gizmo 三环始终正对屏幕，不随骨骼倾斜\n
- 切到 `local`：恢复原先随骨骼坐标系朝向\n
- 两种模式下 hover/drag 命中与显示一致，拖拽无抖动\n

