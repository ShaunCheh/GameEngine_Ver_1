20260306_175206_fbx_phase3_debug_skeleton_space_align_and_missing_bind_fill

## 目的 / 问题

在 Phase3 stay_preview 的 FBX skinning 预览中，用户反馈：

- **FBX 的绿色骨架线与 mesh 不一致**：最初表现为“往后倒”，修正后变成“往前倾”，连线也不贴合。
- **选中某些 mesh（例如 `A2/2A#5` = `0-Body-0`）会发生 mesh 偏离**。

为从根因定位并修复，先通过日志把空间约定与数据缺失确认清楚，再做针对性修改。

---

## 日志定位：确认空间不一致（model-space 被当成 world-space 绘制）

### 关键观察（来自 import/selection 日志）

`A2/2A#5` 的 `modelGlobal` 不是 identity，而是一个绕 X 轴约 -90° 的轴交换矩阵（basis 中 y/z 互换且 z 取负）：

```text
[FBXModelXformDbg] res=A2/2A#5 geoId=3092681403568 modelGlobal {t=(0.000,0.000,0.000) x=(1.000,0.000,0.000) y=(0.000,0.000,1.000) z=(0.000,-1.000,0.000)} centerModel=(0.000,72.017,3.954) centerWorld=(0.000,-3.953,72.017)
```

同一关节 bind 位置在 model/world 下也满足该轴交换：

```text
[FBXSkinDbg] res=A2/2A#5 geoId=3092681403568 bindPosModel[j1]=(31.869,176.490,60.815) bindPosWorld(j1)=(31.869,-60.815,176.490)
```

这说明：**mesh 的顶点会乘 `modelGlobal` 放到 world**，但当时 FBX 骨架线的顶点仍是 model-space，如果直接交给 debugLineBatches（world-space）绘制，就会出现“整体倾倒/错位”。

### 绘制通道的空间约定（渲染侧证据）

`debugLineBatches` 明确按 world-space 画：只使用 `proj * view`（不乘任何 item 的 `modelMatrix`），并将 `RenderLineVertex.positionWorld` 原样作为世界坐标。

```swift
// File: GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift
// Function: drawRectPass(...)
// Purpose: debugLineBatches 是 world-space 线段（mvp = proj * view）
// (摘录关键点，未贴全文件)
// 2) Debug line batches (unlit lines, world-space)
var u = Uniforms(mvp: mvpWorld)
// ...
lineVerts.append(VertexPCN(position: vtx.positionWorld, color: vtx.color, normal: n))
```

---

## 修改 1：将 FBX 绿色骨架线统一转换为 world-space（对齐 mesh 的 placement）

### 修改位置

- 文件：`GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift`
- 函数：`tick(ctx:)`（动态骨架线更新）
- 函数：`runFbxImportA2_2A(tools:assets:)`（导入后立即显示 bind-pose 骨架线）

### 根因

FBX 的骨架点数据来源（`jointPositionsModel` / `globals.columns.3`）处于 **mesh MODEL space**；但 `debugLineBatches` 渲染通道是 **world space**。必须显式把骨架点乘上与 mesh 一致的 `modelMatrix`：

- `modelMatrix = e.modelGlobal * scaleUniform(fbxPreviewMeshScale)`

其中 `scaleUniform(fbxPreviewMeshScale)` 必须包含，否则 slider 缩放后 mesh 与骨架线仍会脱离。

### 修改前（如实代码片段）

导入后立即显示 bind pose 时直接把 `jointPositionsModel` 写入 `positionWorld`（实际还是 model-space）：

```swift
// File: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Function: runFbxImportA2_2A(tools:assets:)
// Purpose (Before): 把 MODEL-space 的 jointPositionsModel 当作 WORLD-space 写入 debugLineBatches
vtx.append(RenderLineVertex(positionWorld: bindLines.jointPositionsModel[p], color: col))
vtx.append(RenderLineVertex(positionWorld: bindLines.jointPositionsModel[j], color: col))
```

tick 每帧更新也直接写入 `pos[p]/pos[j]`：

```swift
// File: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Function: tick(ctx:)
// Purpose (Before): 把 MODEL-space 的 pos 当作 WORLD-space 写入 debugLineBatches
vtx.append(RenderLineVertex(positionWorld: pos[p], color: col))
vtx.append(RenderLineVertex(positionWorld: pos[j], color: col))
```

### 修改后（如实代码片段）

在写入 `RenderLineVertex.positionWorld` 前，统一将关节点从 model-space 变换到 world-space：

```swift
// File: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Function: tick(ctx:)
// Purpose (After): debugLineBatches 是 WORLD-space；将 joint 位置先乘 mesh 的 modelMatrix 再写入
let e = fbxPreviewMeshes[selectedIdx]
let modelMatrix = e.modelGlobal * simd_float4x4.scaleUniform(fbxPreviewMeshScale)

let wp = fbxMulPoint(modelMatrix, pos[p])
let wj = fbxMulPoint(modelMatrix, pos[j])
vtx.append(RenderLineVertex(positionWorld: wp, color: col))
vtx.append(RenderLineVertex(positionWorld: wj, color: col))
```

```swift
// File: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Function: runFbxImportA2_2A(tools:assets:)
// Purpose (After): bind pose 的 jointPositionsModel 是 MODEL-space；乘 modelMatrix 后写入 WORLD-space
let modelMatrix = e.modelGlobal * simd_float4x4.scaleUniform(fbxPreviewMeshScale)
let wp = fbxMulPoint(modelMatrix, bindLines.jointPositionsModel[p])
let wj = fbxMulPoint(modelMatrix, bindLines.jointPositionsModel[j])
vtx.append(RenderLineVertex(positionWorld: wp, color: col))
vtx.append(RenderLineVertex(positionWorld: wj, color: col))
```

并增加边界保护，确保 `selectedIdx` 与 `fbxPreviewMeshes` 对齐（避免越界导致 tick 内无法更新骨架线）。

---

## 修改 2：避免 Phase2 skeleton rest lines 覆盖 Phase3 per-mesh 骨架线

### 问题

导入流程末尾会生成 Phase2 的 `skel.jointGlobalRest` 线段并赋值给 `fbxPreviewSkeletonLines`。这会覆盖掉 Phase3 per-mesh 的骨架线（刚对齐到 mesh placement 的那份），导致用户看到的骨架线“跳变/不一致”。

### 修改前（如实代码片段）

```swift
// File: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Function: runFbxImportA2_2A(tools:assets:)
// Purpose (Before): 无条件用 Phase2 rest lines 覆盖当前的 fbxPreviewSkeletonLines
fbxPreviewSkeletonLines = lines
```

### 修改后（如实代码片段）

只有当 Phase3 没有任何 skinned 数据时，才用 Phase2 线段兜底：

```swift
// File: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Function: runFbxImportA2_2A(tools:assets:)
// Purpose (After): 不覆盖 Phase3 per-mesh skeleton lines；仅在无 skinning 数据时兜底
if fbxPreviewSkinByTempName.isEmpty {
    fbxPreviewSkeletonLines = lines
}
```

---

## 修改 3：补全缺失的关节 bind（解决骨架“倾斜/连线不贴合”的数据根因）

### 问题（由日志揭示）

对 `0-Body-0`，skin 数据显示：

```text
zeroW=0 maxInf=4 dropW=0.000 missingBind=70
```

其中 `missingBind=70` 表示：**70 个 joint 没有对应 Cluster 的 `Transform/TransformLink` 绑定矩阵**。
若这些 joint 的 `jointBindGlobalsModel/inverseBindMatrices` 留为 identity（位置塌到原点），骨架线会出现整体“倾斜/扭曲/连线不贴合”的视觉问题（即便空间已对齐 world）。

### 修改位置

- 文件：`GameEngine_Ver_1/SharedHost/Importers/FBX/FBXSkinningExtractor.swift`
- 函数：`extractSkinning(doc:geometryId:skeleton:rigidMesh:)`

### 修改前（如实代码片段）

缺失 bind 的关节仅被计数，未补全，仍保持 identity：

```swift
// File: GameEngine_Ver_1/SharedHost/Importers/FBX/FBXSkinningExtractor.swift
// Function: extractSkinning(...)
// Purpose (Before): 只统计缺失 bind 的关节数量，不补全 bindGlobals/invBind
for j in 0..<jointCount where !didBind[j] { jointsMissingClusterBind += 1 }
```

### 修改后（如实代码片段）

使用 Phase2 的 `skeleton.jointGlobalRest` 作为一致的 fallback，补全所有缺失的关节 bind，并转换到 mesh MODEL space：

```swift
// File: GameEngine_Ver_1/SharedHost/Importers/FBX/FBXSkinningExtractor.swift
// Function: extractSkinning(...)
// Purpose (After):
// - 对没有 Cluster bind 的关节，用 skeleton.jointGlobalRest 补全 bindGlobals/invBind
// - 使用 meshInvBase（第一条 Cluster.Transform 的逆）把 FBX global -> mesh MODEL space
let meshInvFallback = meshInvBase ?? matrix_identity_float4x4
for j in 0..<jointCount where !didBind[j] {
    let restGlobal = skeleton.jointGlobalRest[j]
    let jointBindModel = meshInvFallback * restGlobal
    bindGlobals[j] = jointBindModel
    invBind[j] = simd_inverse(jointBindModel)
    didBind[j] = true
    jointsFilledFromSkeletonRest += 1
}

// Diagnostics: 记录“被补全的数量”（原 missingBind 的规模）
jointsMissingClusterBind = jointsFilledFromSkeletonRest
```

这一步的目标是：**避免大量 joint 留为 identity（原点），从数据根因上改善骨架线与 mesh 的一致性**。
对没有权重的 joint，这个补全不会影响顶点 skinning，但会显著改善骨架 debug 线。

---

## 编译错误修复（日志插值导致 Swift 字符串未闭合）

### 现象

新增日志时出现：

```text
Unterminated string literal
```

原因是把 `String(format:)` 的格式串写成了 `\"%.3f\"`，破坏了外层 Swift 字符串插值的引号边界。

### 修复（如实代码片段）

```swift
// File: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Function: tick(ctx:) -> event .fbxPreviewSelectMesh
// Purpose: 修复 String(format:) 格式串引号写法，避免 Swift 字符串未闭合
dropW=\(String(format: "%.3f", Double(skin.droppedWeightSum)))
```

---

## 总结

- **骨架线空间对齐**：FBX 绿色骨架线从 mesh MODEL space 显式转换到 WORLD space（与 `debugLineBatches` 约定一致），不再出现整体“倾倒/坐标系错位”。
- **避免覆盖**：导入末尾 Phase2 rest skeleton lines 不再覆盖 Phase3 per-mesh 骨架线。
- **补全缺失 bind**：对缺少 Cluster bind 的关节，用 `skeleton.jointGlobalRest`（通过 `meshInvBase` 转换）补全 `jointBindGlobalsModel/inverseBindMatrices`，从数据根因改善骨架连线的正确性。
- **修复编译错误**：更正日志插值中的 `String(format:)` 写法，修复 `Unterminated string literal`。

