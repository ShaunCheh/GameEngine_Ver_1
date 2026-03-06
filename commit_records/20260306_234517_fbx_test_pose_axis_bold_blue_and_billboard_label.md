20260306_234517_fbx_test_pose_axis_bold_blue_and_billboard_label

## 目的 / 问题

为了更直观地理解 `Test Pose (auto rotate)` 到底在绕哪根轴旋转（当前实现使用 `axisLocal=(0,1,0)`、joint #1），需要在开启 Test Pose 时：

- 用**加粗蓝色**标记旋转轴线段
- 在旁边显示**文字标签**（例如 `J1 Y`）

---

## 修改位置

- 文件：`GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift`
- 函数：`makeFrame(viewportLayout:skeletonStyleMode:)`
- 相关数据：Phase2 的 `skeleton.jointGlobalRest`（用于获取 joint #1 的 local Y 轴方向）

---

## 修改 1：缓存 Phase2 jointGlobalRest（用于轴方向）

### 修改前（如实代码片段）

```swift
// File: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Function: runFbxImportA2_2A(tools:assets:)
// Purpose (Before): 仅缓存用于绘制全局骨架线的 jointPositionsModel，不保留 jointGlobalRest 矩阵
if let skel = skelPhase2, !skel.jointGlobalRest.isEmpty, skel.jointGlobalRest.count == skel.jointParents.count {
    let bindPos: [SIMD3<Float>] = skel.jointGlobalRest.map { m in
        SIMD3<Float>(m.columns.3.x, m.columns.3.y, m.columns.3.z)
    }
    fbxGlobalSkeletonLinesModel = GltfSkeletonLoader.SkeletonLines(
        jointParents: skel.jointParents,
        jointPositionsModel: bindPos
    )
}
```

### 修改后（如实代码片段）

```swift
// File: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Function: runFbxImportA2_2A(tools:assets:)
// Purpose (After): 额外缓存 Phase2 jointGlobalRest（MODEL space），用于获取 joint #1 的 local Y 轴方向
if let skel = skelPhase2, !skel.jointGlobalRest.isEmpty, skel.jointGlobalRest.count == skel.jointParents.count {
    fbxGlobalSkeletonRestGlobalsModel = skel.jointGlobalRest
    let bindPos: [SIMD3<Float>] = skel.jointGlobalRest.map { m in
        SIMD3<Float>(m.columns.3.x, m.columns.3.y, m.columns.3.z)
    }
    fbxGlobalSkeletonLinesModel = GltfSkeletonLoader.SkeletonLines(
        jointParents: skel.jointParents,
        jointPositionsModel: bindPos
    )
}
```

并在导入前清空缓存：

```swift
// File: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Function: runFbxImportA2_2A(tools:assets:)
// Purpose: FBX import 重跑时清空 Phase2 rest globals 缓存，避免使用旧数据
fbxGlobalSkeletonRestGlobalsModel.removeAll(keepingCapacity: true)
```

---

## 修改 2：开启 Test Pose 时绘制“加粗蓝色旋转轴 + 文字标签”

### 背景约束

当前绿色骨架线走 `RenderFrame.debugLineBatches`，该通道绘制的是**1px 线段**。
因此要实现“加粗”，不能简单设置线宽，只能通过“多条平行线”模拟。

另外，为避免引入 UI 字体/atlas 依赖，本次文字标签用 **line-stroke** 方式绘制，并在相机平面上做 billboard（使用相机 right/up）。

### 修改前（如实代码片段）

```swift
// File: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Function: makeFrame(viewportLayout:skeletonStyleMode:)
// Purpose (Before): 仅绘制全局骨架线；Test Pose 未额外标记旋转轴，也没有文字
debugLineBatches: fbxGlobalSkeletonLinesWorld.isEmpty
    ? []
    : [RenderLineBatch(vertices: fbxGlobalSkeletonLinesWorld, depthMode: .overlay)]
```

### 修改后（如实代码片段）

新增 `fbxTestPoseAxisHighlightWorld`（仅在 `Skinned Preview` 与 `Test Pose` 都开启时生效）：
1) 取 joint #1 的 origin（来自 Phase2 全局骨架点）
2) 从 `jointGlobalRest` 的 basis 列中取 local Y 方向（`columns.1.xyz`）
3) 用相机 right/up 做微小 offset，画多条平行线模拟“加粗”
4) 在相机平面上画出 `J1 Y` 的线段字形（billboard 标签）

```swift
// File: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Function: makeFrame(viewportLayout:skeletonStyleMode:)
// Purpose (After): Test Pose 开启时，用加粗蓝色标记 joint #1 的 local Y 轴，并绘制 billboard 文字标签 “J1 Y”
let fbxTestPoseAxisHighlightWorld: [RenderLineVertex] = {
    guard fbxPreviewSkinnedEnabled, fbxPreviewAutoTestPoseEnabled else { return [] }
    // ... compute origin/axis/end ...
    // ... draw bold axis using parallel lines ...
    // ... draw label "J1 Y" using line-strokes in camera plane ...
}()
```

并将其合并到 debugLineBatches：

```swift
// File: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Function: makeFrame(viewportLayout:skeletonStyleMode:)
// Purpose: 合并全局骨架线与 Test Pose 旋转轴高亮
debugLineBatches: (fbxGlobalSkeletonLinesWorld.isEmpty && fbxTestPoseAxisHighlightWorld.isEmpty)
    ? []
    : [RenderLineBatch(vertices: fbxGlobalSkeletonLinesWorld + fbxTestPoseAxisHighlightWorld, depthMode: .overlay)]
```

---

## 验收方法

1) FBX 面板 `Skinned Preview` 开启
2) FBX 面板 `Test Pose (auto rotate)` 开启
3) 观察 joint #1 处出现**加粗蓝色轴线**，其旁显示 `J1 Y` 标签；关闭 Test Pose 后该标记消失

