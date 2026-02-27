20260227_122319_gizmo_anchor_at_joint_connection_point

## 需求

将 skeleton rotation gizmo 的显示位置从“骨骼段中点”改为“关节连接处（joint 位置）”。

## 修改前 / 修改后

- **修改前**
  - gizmo 以骨骼段两端点（parent/child）做平均，显示在**骨骼中段**：
    - `center = (posJ + posP) * 0.5`

- **修改后**
  - gizmo 直接使用目标 joint 的位置作为锚点，显示在**连接处**：
    - `center = posJ`

## 关键改动（代码）

### 1) Scene 侧：CPU gizmo frame 的 anchor 改为 joint 位置

```swift
// GameEngine_Ver_1/Runtime/Scenes/Nier2BSkeletonViewerScene.swift
// func gizmoFrameForJoint(_:): gizmo anchor 从“段中点”改为“joint 连接处”
let posJ = SIMD3<Float>(gj.columns.3.x, gj.columns.3.y, gj.columns.3.z)
let posP = gp.map { SIMD3<Float>($0.columns.3.x, $0.columns.3.y, $0.columns.3.z) } ?? posJ

// Gizmo anchor: joint connection point (not bone segment midpoint).
let center = posJ
```

### 2) Renderer 侧：GPU gizmo ring 的 anchor 改为 joint 位置

```swift
// GameEngine_Ver_1/Rendering/Renderer.swift
// makeSkeletonRotationGizmoRingTriangleVertices(...): gizmo anchor 从“段中点”改为“joint 连接处”
let posJ = SIMD3<Float>(gj.columns.3.x, gj.columns.3.y, gj.columns.3.z)
let posP = gp.map { SIMD3<Float>($0.columns.3.x, $0.columns.3.y, $0.columns.3.z) } ?? posJ

// Gizmo anchor: joint connection point (not bone segment midpoint).
let center = posJ
```

## 验证点

- 点击/选中骨骼段后，gizmo 三环应出现在对应关节的连接处（端点），而不是骨骼段的中间位置。\n
- gizmo 的 hover/drag 命中仍能正常工作（环位置改变但交互不应失效）。\n

