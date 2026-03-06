20260306_224721_fbx_global_skeleton_lines_stable_across_mesh_selection

## 现象

在 MotionEditor 的 FBX 预览中：

- 点击列表里不同的 mesh（例如 `A2/2A#1/#2/#5/#7/#0`），**绿色骨架的位置会变化**（同一套骨架在世界中“跳来跳去”）。
- 同时确认：骨架已经“完整”，不再出现大量骨骼在原点被拉伸的异常（missing bind 已被补全）。

目标期望（用户选择）：**骨架是角色级别的“全局唯一”骨架**，不应随选中 mesh 改变位置；点击 mesh 只影响 mesh 高亮/outline 与 skinned 渲染目标。

---

## 日志分析（定性：骨架被 per-Geometry 重新定基准）

### 1) 所有 mesh 的 `modelGlobal` 都相同

例如多次选择时都打印同一 `modelGlobal`（仅 X 轴 -90° 轴交换，且 `t=0`）：

```text
[FBXModelXformDbg] res=A2/2A#1 ... modelGlobal {t=(0.000,0.000,0.000) x=(1.000,0.000,0.000) y=(0.000,0.000,1.000) z=(0.000,-1.000,0.000)} ...
[FBXModelXformDbg] res=A2/2A#5 ... modelGlobal {t=(0.000,0.000,0.000) x=(1.000,0.000,0.000) y=(0.000,0.000,1.000) z=(0.000,-1.000,0.000)} ...
```

说明：**骨架位置随 mesh 变化**不可能由 `modelGlobal` 引起（因为它没变）。

### 2) 但同一 joint 的 `bindPosWorld` 会随 mesh 变化

例如（摘录 `j0/j1`）：

```text
[FBXSkinDbg] res=A2/2A#1 ... bindPosWorld(j0)=(-0.000,-99.287,139.845)
[FBXSkinDbg] res=A2/2A#5 ... bindPosWorld(j0)=(31.869,-60.815,176.490)
[FBXSkinDbg] res=A2/2A#0 ... bindPosWorld(j0)=(-15.000,-93.600,160.000)
```

这表明：骨架的“bind/global”坐标 **并不是一个全局唯一的坐标系**，而是被跟着 Geometry（mesh）去重建/重定基准了。

### 3) `missingBind` 在不同 mesh 上差异巨大

例如：

```text
[FBXSkinDbg] res=A2/2A#1 ... missingBind=131
[FBXSkinDbg] res=A2/2A#5 ... missingBind=70
```

说明：大量 joint 的 bind 并非来自 Cluster，而是 fallback（Phase2 rest）补全；如果补全基准依赖每个 Geometry 的 `meshInvBase`（Cluster.Transform 逆），就会导致不同 mesh 的骨架整体偏移不同。

---

## 根因

当前 FBX 绿色骨架线的数据来源是“每个 mesh 自己的一套骨架数据”（Phase3 per-Geometry skinning 产物 + fallback 补全），因此会随着选中 mesh 切换而改变骨架的参考系/位置。

但用户需求是：**骨架作为角色级别全局参考**，在 world 中应稳定一致，不能因选中 mesh 改变。

---

## 修改：用 Phase2 `skeleton.jointGlobalRest` 生成“全局唯一骨架线”，替代 per-mesh 骨架线渲染

### 修改位置

- 文件：`GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift`
- 函数：`runFbxImportA2_2A(tools:assets:)`（缓存 Phase2 skeleton 的全局骨架线）
- 函数：`makeFrame(viewportLayout:skeletonStyleMode:)`（渲染时使用全局骨架线）

### 修改前（如实代码片段）

渲染 debugLineBatches 使用的是 `fbxPreviewSkeletonLines`（其内容由“当前选中 mesh”的 Phase3 数据驱动，因此会随 mesh 切换）：

```swift
// File: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Function: makeFrame(viewportLayout:skeletonStyleMode:)
// Purpose (Before): debugLineBatches 绑定 per-mesh 的 fbxPreviewSkeletonLines，导致骨架随 mesh 选择跳变
debugLineBatches: fbxPreviewSkeletonLines.isEmpty
    ? []
    : [RenderLineBatch(vertices: fbxPreviewSkeletonLines, depthMode: .overlay)]
```

### 修改后（如实代码片段）

1) 在导入时缓存 Phase2 的全局骨架（`jointGlobalRest` 的平移）：

```swift
// File: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Function: runFbxImportA2_2A(tools:assets:)
// Purpose (After): 基于 Phase2 skeleton.jointGlobalRest 缓存“全局唯一”的骨架线（不依赖选中 mesh）
if let skel = skelPhase2,
   !skel.jointGlobalRest.isEmpty,
   skel.jointGlobalRest.count == skel.jointParents.count {
    let bindPos: [SIMD3<Float>] = skel.jointGlobalRest.map { m in
        SIMD3<Float>(m.columns.3.x, m.columns.3.y, m.columns.3.z)
    }
    fbxGlobalSkeletonLinesModel = GltfSkeletonLoader.SkeletonLines(
        jointParents: skel.jointParents,
        jointPositionsModel: bindPos
    )
}
```

2) 渲染时生成稳定的 world-space 线段，并应用同一个预览缩放（与 mesh slider 一致），然后写入 debugLineBatches：

```swift
// File: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Function: makeFrame(viewportLayout:skeletonStyleMode:)
// Purpose (After): debugLineBatches 使用全局骨架线（Phase2），不随 mesh 选择跳变；仅随 previewScale 缩放
let s = fbxPreviewMeshScale
let posW: [SIMD3<Float>] = skel.jointPositionsModel.map { $0 * s }
// ... parent->child 生成 RenderLineVertex(positionWorld: ...)

debugLineBatches: fbxGlobalSkeletonLinesWorld.isEmpty
    ? []
    : [RenderLineBatch(vertices: fbxGlobalSkeletonLinesWorld, depthMode: .overlay)]
```

---

## 结果预期

- 绿色骨架线在 world 中**稳定**，不再因点击不同 `A2/2A#i` 而改变位置。
- mesh 的选中、outline、skinned 渲染仍然按所选 mesh 工作；骨架线作为角色级全局参考不受影响。

