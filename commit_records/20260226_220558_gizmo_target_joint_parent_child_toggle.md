20260226_220558_gizmo_target_joint_parent_child_toggle

## 目标

解决「选中大臂骨骼段，但变换发生在小臂」的编辑体验问题：

- 增加一个“**Gizmo 作用关节**”枚举，可在 **Parent joint** 与 **Child joint** 间切换
- 放到 Debug 菜单里
- 默认使用 **Parent joint**

核心原则：仍保持“骨骼段 picking 的语义是 child joint index（段的远端关节）”不变，但 gizmo 的**锚点/命中/应用旋转**可以切换到 parent joint，以符合直觉。

## 修改前 / 修改后（如实说明）

- **修改前**
  - picking 选中的是骨骼段（parent->child），并以 **child joint index** 作为 `debugSelectedSkeletonBone`。
  - gizmo 的渲染位置、命中测试与旋转应用都使用 `debugSelectedSkeletonBone`，等价于始终编辑 child joint。
  - 结果：点“大臂段(肩→肘)”时，旋转实际发生在“肘关节”（child），视觉上更像在动小臂/手。

- **修改后**
  - 增加 `GizmoTargetJoint = { parent, child }`，默认 `parent`，并在菜单中可切换。
  - Scene 根据 `debugSelectedSkeletonBone`（child）解析出 gizmo anchor joint：
    - `parent`：使用 `parents[child]`（若存在）作为 gizmo anchor
    - `child`：使用 child 本身作为 gizmo anchor（保持旧行为）
  - gizmo 的渲染位置、命中测试与旋转应用统一使用解析后的“gizmo anchor joint index”。

## 关键实现点（代码）

### 1) 透传 gizmo anchor joint：`debugSkeletonGizmoJointIndex`

为了让 Renderer 使用“解析后的 gizmo anchor joint”，新增一个字段并贯穿 World -> RenderGather -> RenderItem -> Renderer：

- **文件路径**：`GameEngine_Ver_1/World/World.swift`
- **结构体**：`RenderableComponent`
- **新增字段**：`debugSkeletonGizmoJointIndex: Int?`

```swift
// GameEngine_Ver_1/World/World.swift
// RenderableComponent: 新增 gizmo anchor joint index（可与 selected child 不同）
var debugSelectedSkeletonBone: Int?
var debugSkeletonGizmoJointIndex: Int?
```

- **文件路径**：`GameEngine_Ver_1/Systems/RenderGatherSystem.swift`
- **函数名**：`RenderGatherSystem.gatherRenderItems(from:)`

```swift
// GameEngine_Ver_1/Systems/RenderGatherSystem.swift
// gatherRenderItems(from:): 透传 debugSkeletonGizmoJointIndex 到 RenderItem
debugSelectedSkeletonBone: r.debugSelectedSkeletonBone,
debugSkeletonGizmoJointIndex: r.debugSkeletonGizmoJointIndex,
```

- **文件路径**：`GameEngine_Ver_1/Rendering/Renderer.swift`
- **结构体**：`RenderItem`

```swift
// GameEngine_Ver_1/Rendering/Renderer.swift
// RenderItem: 新增 debugSkeletonGizmoJointIndex（Renderer 用它做 gizmo 的 jointIndex）
var debugSelectedSkeletonBone: Int?
var debugSkeletonGizmoJointIndex: Int?
```

### 2) Renderer 使用 gizmo anchor joint，而不是固定用 selected child joint

- **文件路径**：`GameEngine_Ver_1/Rendering/Renderer.swift`
- **位置**：gizmo overlay 绘制处（main pass 与 overlay pass）

```swift
// GameEngine_Ver_1/Rendering/Renderer.swift
// gizmo 绘制：优先使用 debugSkeletonGizmoJointIndex 作为 jointIndex
let gizmoJoint = item.debugSkeletonGizmoJointIndex ?? selected
let gizmoVerts = Self.makeSkeletonRotationGizmoRingTriangleVertices(
    skeleton: skel,
    jointMatricesModel: skinMats,
    jointIndex: gizmoJoint,
    hotAxis: item.debugGizmoHotAxis,
    activeAxis: item.debugGizmoActiveAxis
)
```

### 3) Scene：枚举 + 菜单选项 + 解析 parent/child，并统一驱动 gizmo

- **文件路径**：`GameEngine_Ver_1/Runtime/Scenes/Nier2BSkeletonViewerScene.swift`

#### 3.1 新增枚举（默认 parent）

```swift
// GameEngine_Ver_1/Runtime/Scenes/Nier2BSkeletonViewerScene.swift
// Nier2BSkeletonViewerScene: 新增 gizmoTargetJoint（默认 parent）
enum GizmoTargetJoint: String, Equatable {
    case parent
    case child
}
private var gizmoTargetJoint: GizmoTargetJoint = .parent
```

#### 3.2 Debug 菜单增加切换项

```swift
// GameEngine_Ver_1/Runtime/Scenes/Nier2BSkeletonViewerScene.swift
// debugMenuSections(): 增加 Gizmo Target Joint 选项
.selectOne(
    id: "viewer.nier2b.skeleton.gizmoTargetJoint",
    title: "Gizmo 作用关节 / Gizmo Target Joint",
    options: [
        DebugMenuOption(id: "parent", title: "Parent（推荐 / 默认）"),
        DebugMenuOption(id: "child", title: "Child（段的远端关节）"),
    ],
    get: { self.gizmoTargetJoint.rawValue },
    set: { newValue in /* ...切换并写回 anchor... */ }
),
```

#### 3.3 解析并写回 gizmo anchor joint

```swift
// GameEngine_Ver_1/Runtime/Scenes/Nier2BSkeletonViewerScene.swift
// resolveGizmoJointIndex(selectedChild:): parent/child 解析
private func resolveGizmoJointIndex(selectedChild: Int) -> Int {
    switch gizmoTargetJoint {
    case .child:
        return selectedChild
    case .parent:
        let p = parents[selectedChild]
        return (p >= 0) ? p : selectedChild
    }
}

// writeGizmoJointIndexToWorld(_:): 写回 RenderableComponent.debugSkeletonGizmoJointIndex
private func writeGizmoJointIndexToWorld(_ jointIndex: Int?) {
    r.debugSkeletonGizmoJointIndex = jointIndex
}
```

并在 `update(...)` 中把 gizmo 的 hover/hit-test/drag 统一改用该 anchor joint，从而保证：

- 视觉环位置跟编辑关节一致
- 命中测试跟视觉一致
- 实际旋转应用的 joint index 跟视觉一致

## 使用方式（验证点）

- 默认（Parent）：
  - 点“大臂段(肩→肘)”后拖动 gizmo，应该影响大臂（肩关节）而非只动小臂
- 切到 Child：
  - 恢复旧行为：点该段后拖动 gizmo 编辑远端关节（肘）

## 备注

本次改动不改变骨骼段 picking 的语义（仍以 child joint index 标识段），仅把“编辑/显示用的 gizmo anchor joint”做成可配置并默认更符合直觉的 parent joint。

