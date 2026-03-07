20260307_120223_fbx_test_pose_axis_visibility_boost_and_rotation_arm

## 目的 / 问题

在开启 `Skinned Preview` + `Test Pose (auto rotate)` 时：

- 需要**明确看到** Test Pose 使用的旋转轴（joint #1 的 local Y 轴），但此前轴标记“太小/不明显”，肉眼很难定位。
- 需要更直观解释“旋转会影响当前选中 mesh 的空间关系”，因此新增绘制“旋转臂”（从 joint #1 指向当前选中 mesh 的中心点）。

---

## 修改位置

- **文件**：`GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift`
- **函数**：`makeFrame(viewportLayout:skeletonStyleMode:)`

---

## 修改 1：旋转轴可视化强化（加粗蓝色 + 更大标记 + 更大文字）

### 修改前

```swift
// File: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Function: makeFrame(viewportLayout:skeletonStyleMode:)
// Purpose: Test Pose 轴（joint #1 local Y）可视化：轴线/文字较小，可能不易观察
let baseLen: Float = {
    if let skel = fbxGlobalSkeletonLinesModel, let parent = skel.jointParents[safe: j], parent >= 0 {
        let a = skel.jointPositionsModel[parent]
        let b = skel.jointPositionsModel[j]
        let boneLen = simd_length(b - a)
        let r = boneLen * 0.35
        if r.isFinite { return min(0.60, max(0.08, r)) }
    }
    return 0.20
}()

let eps = (baseLen * 0.015) * s
let offsets: [SIMD3<Float>] = [
    .zero,
    camR * eps, camR * -eps,
    camU * eps, camU * -eps,
]

let labelAnchor = origin + camR * (eps * 6.0) + camU * (eps * 6.0)
let size = (baseLen * 0.18) * s
```

### 修改后

```swift
// File: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Function: makeFrame(viewportLayout:skeletonStyleMode:)
// Purpose: 强化 joint #1 local Y 轴可视化（更长、更粗、带原点 marker、文字更大）
let baseLen: Float = {
    if let skel = fbxGlobalSkeletonLinesModel, let parent = skel.jointParents[safe: j], parent >= 0 {
        let a = skel.jointPositionsModel[parent]
        let b = skel.jointPositionsModel[j]
        let boneLen = simd_length(b - a)
        // Make the marker intentionally bold/large for visibility.
        let r = boneLen * 1.10
        if r.isFinite { return min(3.00, max(0.80, r)) }
    }
    return 1.20
}()

// Simulate bold lines by drawing multiple parallels.
let eps = (baseLen * 0.06) * s
let offsets: [SIMD3<Float>] = [
    .zero,
    camR * eps, camR * -eps,
    camU * eps, camU * -eps,
    (camR + camU) * (eps * 0.70),
    (camR + camU) * (-eps * 0.70),
    (camR - camU) * (eps * 0.70),
    (camR - camU) * (-eps * 0.70),
]

// Add a conspicuous marker at the axis origin (cross in camera plane).
let crossR = camR * (eps * 2.2)
let crossU = camU * (eps * 2.2)
out.append(RenderLineVertex(positionWorld: origin - crossR, color: c))
out.append(RenderLineVertex(positionWorld: origin + crossR, color: c))
out.append(RenderLineVertex(positionWorld: origin - crossU, color: c))
out.append(RenderLineVertex(positionWorld: origin + crossU, color: c))

// Optional: small circle-ish marker (octagon) in camera plane.
let ringR = eps * 2.0
let segs = 8
var prev: SIMD3<Float>? = nil
for i in 0...segs {
    let t = Float(i) / Float(segs) * (Float.pi * 2.0)
    let p = origin + camR * (cos(t) * ringR) + camU * (sin(t) * ringR)
    if let q = prev {
        out.append(RenderLineVertex(positionWorld: q, color: c))
        out.append(RenderLineVertex(positionWorld: p, color: c))
    }
    prev = p
}

let labelAnchor = origin + camR * (eps * 8.0) + camU * (eps * 6.0)
let size = (baseLen * 0.42) * s
```

### 行为变化（要点）

- **轴线更长**：`baseLen` 的默认值和基于骨长的比例上调，并放宽上限。
- **轴线更粗**：通过更多 `offsets` 画多条平行线模拟“粗线”。
- **轴原点更醒目**：增加“十字 + 八边形 ring”标记，避免只看到一段蓝线却找不到轴起点。
- **文字更明显**：`J1 Y` 的 anchor 偏移更远，`size` 更大。

---

## 修改 2：绘制“旋转臂”（joint #1 -> 选中 mesh 中心点）

### 修改前

`debugLineBatches` 只合并了“全局稳定骨架线 + 旋转轴高亮”，没有任何“轴到 mesh 的关系线”，因此很难一眼理解当前旋转会影响哪个区域/距离。

```swift
// File: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Function: makeFrame(viewportLayout:skeletonStyleMode:)
// Purpose: debug lines 仅包含 global skeleton + axis highlight
debugLineBatches: (fbxGlobalSkeletonLinesWorld.isEmpty && fbxTestPoseAxisHighlightWorld.isEmpty)
    ? []
    : [RenderLineBatch(vertices: fbxGlobalSkeletonLinesWorld + fbxTestPoseAxisHighlightWorld, depthMode: .overlay)],
```

### 修改后

新增 `fbxTestPoseRotationArmWorld`，在 `Skinned Preview` + `Test Pose` 同时开启时绘制：

- 旋转臂：`joint #1`（来自 `fbxGlobalSkeletonLinesModel`）到当前选中 mesh 的 `bounds` 中心（经 `modelGlobal * scale` 变换到世界）。
- 线条加粗：同样用 camera plane offsets 画多条平行线。
- mesh 中心 marker：画一个小十字，明确目标点。

并把它合并进 `debugLineBatches`。

```swift
// File: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Function: makeFrame(viewportLayout:skeletonStyleMode:)
// Purpose: 绘制旋转臂（joint #1 -> selected mesh center），并合并到 debugLineBatches
let fbxTestPoseRotationArmWorld: [RenderLineVertex] = {
    // Draw a "rotation arm" from joint #1 to the selected mesh center (WORLD space).
    guard fbxPreviewSkinnedEnabled, fbxPreviewAutoTestPoseEnabled else { return [] }
    guard let sel = fbxPreviewSelectedMeshIndex, sel >= 0, sel < fbxPreviewMeshes.count else { return [] }
    guard let skel = fbxGlobalSkeletonLinesModel else { return [] }
    let j = 1
    guard j >= 0, j < skel.jointPositionsModel.count else { return [] }

    let s = fbxPreviewMeshScale
    let jointWorld = skel.jointPositionsModel[j] * s

    let e = fbxPreviewMeshes[sel]
    let centerModel = (e.boundsMin + e.boundsMax) * 0.5
    let modelMatrix = e.modelGlobal * simd_float4x4.scaleUniform(s)
    let centerWorld = fbxMulPoint(modelMatrix, centerModel)

    // Bold arm line using camera-plane offsets (same trick as axis bolding).
    let invView = simd_inverse(cam.viewMatrix)
    var camR = SIMD3<Float>(invView.columns.0.x, invView.columns.0.y, invView.columns.0.z)
    var camU = SIMD3<Float>(invView.columns.1.x, invView.columns.1.y, invView.columns.1.z)
    let r2 = simd_length_squared(camR)
    let u2 = simd_length_squared(camU)
    if r2 > 1e-12 { camR /= sqrt(r2) } else { camR = SIMD3<Float>(1, 0, 0) }
    if u2 > 1e-12 { camU /= sqrt(u2) } else { camU = SIMD3<Float>(0, 1, 0) }

    let armLen = simd_length(centerWorld - jointWorld)
    let eps = max(0.02, min(0.20, armLen * 0.02))
    let offsets: [SIMD3<Float>] = [
        .zero,
        camR * eps, camR * -eps,
        camU * eps, camU * -eps,
    ]

    let c = SIMD3<Float>(0.20, 0.45, 1.00) // match axis blue
    var out: [RenderLineVertex] = []
    out.reserveCapacity(offsets.count * 2 + 8)
    for o in offsets {
        out.append(RenderLineVertex(positionWorld: jointWorld + o, color: c))
        out.append(RenderLineVertex(positionWorld: centerWorld + o, color: c))
    }

    // Mark the mesh center with a small cross.
    let crossR = camR * (eps * 2.0)
    let crossU = camU * (eps * 2.0)
    out.append(RenderLineVertex(positionWorld: centerWorld - crossR, color: c))
    out.append(RenderLineVertex(positionWorld: centerWorld + crossR, color: c))
    out.append(RenderLineVertex(positionWorld: centerWorld - crossU, color: c))
    out.append(RenderLineVertex(positionWorld: centerWorld + crossU, color: c))

    return out
}()

debugLineBatches: (fbxGlobalSkeletonLinesWorld.isEmpty && fbxTestPoseAxisHighlightWorld.isEmpty && fbxTestPoseRotationArmWorld.isEmpty)
    ? []
    : [RenderLineBatch(vertices: fbxGlobalSkeletonLinesWorld + fbxTestPoseAxisHighlightWorld + fbxTestPoseRotationArmWorld, depthMode: .overlay)],
```

---

## 备注

- 本记录只覆盖你刚刚提到的两项：**旋转轴强化显示**、**绘制旋转臂**。
- 该文件为新增记录，未删除/修改其它 `.md` 文件，也未做任何提交（`git commit`）。 
