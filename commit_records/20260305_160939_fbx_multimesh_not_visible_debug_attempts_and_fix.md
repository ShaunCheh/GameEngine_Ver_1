# 20260305_160939_fbx_multimesh_not_visible_debug_attempts_and_fix

## 目的 / 背景

在 Phase 1 已实现“从 `2A.fbx` 抽取全部 `Objects/Geometry`（13 个）并注册为 `.fbxTemp(name:)` 阵列预览”之后，出现了 **多 mesh 无法显示/只能看到一个 mesh** 的问题。

本记录覆盖 **从上次总结（`20260305_153747_fbx_phase1_extract_all_meshes_and_grid_preview.md`）到本次最终可见多个 mesh** 之间的调试尝试与最终修复。

---

## 现象与关键日志（来自面板可复制日志）

- 初始：`[FBXMesh] extractedMeshes=13` 但 **画面完全看不见 mesh**
- 随后出现异常：`maxExtent=inf`（导致布局/变换出现 `inf`）
- 修复后：能看到 **1 个 mesh**，其余 mesh 仍不可见（实际原因是被摆到视锥外）
- 最终：**能看到多个 mesh**

---

## 根因收敛（按时间线）

### A) “完全看不见 mesh” 的根因：`maxExtent=inf` 污染布局与 modelMatrix

多 mesh 版本的预览布局最初使用 `maxExtent` 推导 `spacing`，当某个 Geometry 的 bounds/positions 非有限（Inf/NaN）时：

- `maxExtent` → `inf`
- `spacing` → `inf`
- `offset` → `inf`
- `modelMatrix` 平移列含 `inf`
- MVP 变换非有限 → GPU 裁剪/不可渲染 → 看起来“什么都没画”

对应日志里也出现了 `SKIP nonFiniteBounds ... nanPos=...`（后续加的诊断）。

---

### B) “只能看到一个 mesh” 的根因：布局 spacing 使用原始世界尺度，其他格子落到视锥外

MotionEditor 的相机初始化（Orbit）是：

- `distance ≈ 3.2`
- `fovY ≈ 60°`

在这个距离与 FOV 下，目标附近能看到的世界宽度只有几个单位量级；而原始 mesh extent 往往是几十到上百，因此用原始 extent 作为 `spacing` 会把除第一个格子以外的 mesh 直接摆到视锥外——于是“只能看到一个”。

---

## 代码修改（前/后对照，包含几次尝试）

> 说明：以下“Before”取自多 mesh 初版（`20260305_153747` 版本），“After”取自本次最终修复版本。\n

### 1) 预览布局：从“原始 extent 推 spacing”到“视锥内紧凑网格 + 固定可视尺寸归一化”

#### Before（原始 extent 推 spacing，容易把 mesh 摆飞）

```swift
// Path: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Function: makeFrame(viewportLayout:skeletonStyleMode:)
// Purpose: 多 mesh 初版布局（spacing 由 raw maxExtent 推导）
let cols = 4
let maxExtent: Float = {
    var m: Float = 1
    for e in fbxPreviewMeshes {
        let d = e.boundsMax - e.boundsMin
        m = max(m, max(d.x, max(d.y, d.z)))
    }
    return m
}()
let spacing = max(0.5, maxExtent * 1.35) * max(0.25, fbxPreviewMeshScale)
let base = SIMD3<Float>(1.8, 0, 0)
let s = simd_float4x4.scaleUniform(fbxPreviewMeshScale)

for (i, e) in fbxPreviewMeshes.enumerated() {
    let col = i % cols
    let row = i / cols
    let offset = base + SIMD3<Float>(Float(col) * spacing, 0, Float(row) * spacing)
    let m = simd_float4x4.translation(offset) * s * simd_float4x4.translation(-e.center)
    items.append(RenderItem(mesh: .fbxTemp(name: e.name), modelMatrix: m, /* ... */))
}
```

#### After（紧凑网格 + 每个 mesh 归一化到固定可视尺寸，避免视锥外/大小悬殊）

```swift
// Path: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Function: makeFrame(viewportLayout:skeletonStyleMode:)
// Purpose:
// - 在当前 Orbit 相机 FOV 内做紧凑网格布局
// - 每个 mesh 根据自身 extent 归一化到固定可视尺寸（targetExtentWorld）
let cols = 4
let rows = Int(ceil(Double(fbxPreviewMeshes.count) / Double(cols)))
let targetExtentWorld: Float = 0.9
let spacing = max(0.6, targetExtentWorld * 1.35) * max(0.25, fbxPreviewMeshScale)
let base = SIMD3<Float>(0.9, 0, 0)

for (i, e) in fbxPreviewMeshes.enumerated() {
    let col = i % cols
    let row = i / cols

    // Center the grid around `base` so meshes stay inside the view frustum.
    let col0 = Float(col) - Float(cols - 1) * 0.5
    let row0 = Float(row) - Float(max(0, rows - 1)) * 0.5
    let offset = base + SIMD3<Float>(col0 * spacing, 0, row0 * spacing)

    // Normalize each mesh to a fixed extent in world units, then apply the user scale.
    let d = e.boundsMax - e.boundsMin
    let extent = max(d.x, max(d.y, d.z))
    let normalize: Float = (extent.isFinite && extent > 1e-3) ? (targetExtentWorld / extent) : 1.0
    let s = simd_float4x4.scaleUniform(fbxPreviewMeshScale * normalize)

    let m = simd_float4x4.translation(offset) * s * simd_float4x4.translation(-e.center)
    items.append(RenderItem(mesh: .fbxTemp(name: e.name), modelMatrix: m, /* ... */))
}
```

---

### 2) 导入阶段防护：跳过 non-finite bounds 的 Geometry，避免 `maxExtent=inf` 污染所有 mesh

#### Before（不做 bounds finite 检测，异常 Geometry 会拖垮布局）

```swift
// Path: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Function: runFbxImportA2_2A(tools:assets:)
// Purpose: 多 mesh 初版：全部 Geometry 都加入预览列表（不检查 bounds 是否 finite）
let center = (sum.boundsMin + sum.boundsMax) * 0.5
assets.setFbxTempMesh(name: tempName, mesh: one.mesh)
fbxPreviewMeshes.append(
    FbxPreviewMeshEntry(
        name: tempName,
        center: center,
        boundsMin: sum.boundsMin,
        boundsMax: sum.boundsMax,
        triangleCount: sum.triangleCount
    )
)
```

#### After（加入 `isFinite3` + SKIP 日志，隔离坏 Geometry）

```swift
// Path: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Function: runFbxImportA2_2A(tools:assets:)
// Purpose:
// - 如果 bounds/center 非有限（Inf/NaN），跳过该 Geometry，避免影响布局与变换矩阵
// - 输出可复制诊断日志（包含 nanPos/nanNrm）
private func isFinite3(_ v: SIMD3<Float>) -> Bool {
    v.x.isFinite && v.y.isFinite && v.z.isFinite
}

let center = (sum.boundsMin + sum.boundsMax) * 0.5
let boundsFinite = isFinite3(sum.boundsMin) && isFinite3(sum.boundsMax) && isFinite3(center)
if !boundsFinite {
    let diag = makeMeshDiag(mesh: one.mesh)
    tools.appendFbxImportLogLine(
        "[FBXMesh] #\(i) SKIP nonFiniteBounds min=\(sum.boundsMin) max=\(sum.boundsMax) center=\(center)"
        + " nanPos=\(diag.nanPos) nanNrm=\(diag.nanNrm)"
    )
} else {
    assets.setFbxTempMesh(name: tempName, mesh: one.mesh)
    fbxPreviewMeshes.append(
        FbxPreviewMeshEntry(
            name: tempName,
            center: center,
            boundsMin: sum.boundsMin,
            boundsMax: sum.boundsMax,
            triangleCount: sum.triangleCount
        )
    )
}
```

---

### 3) “selected mesh” 回退：当某些 Geometry 被 SKIP 时避免索引错位

#### Before（假设 `maxTrisIndex` 一定落在 `fbxPreviewMeshes`）

```swift
// Path: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Function: runFbxImportA2_2A(tools:assets:)
// Purpose: 初版：maxTrisIndex 与 preview list 直接同索引
if let idx = maxTrisIndex, idx < fbxPreviewMeshes.count {
    fbxPreviewMeshName = fbxPreviewMeshes[idx].name
    fbxPreviewMeshCenter = fbxPreviewMeshes[idx].center
}
```

#### After（提供 fallback0/none，避免 selected 指向空）

```swift
// Path: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Function: runFbxImportA2_2A(tools:assets:)
// Purpose: 有 SKIP 时不再保证 index 对齐，提供可见列表回退
if let idx = maxTrisIndex {
    if idx < fbxPreviewMeshes.count {
        fbxPreviewMeshName = fbxPreviewMeshes[idx].name
        fbxPreviewMeshCenter = fbxPreviewMeshes[idx].center
        tools.appendFbxImportLogLine("[FBXMesh] selectedPreviewIndex=\(idx) resource=.fbxTemp(name: \"\(fbxPreviewMeshes[idx].name)\")")
    } else if !fbxPreviewMeshes.isEmpty {
        fbxPreviewMeshName = fbxPreviewMeshes[0].name
        fbxPreviewMeshCenter = fbxPreviewMeshes[0].center
        tools.appendFbxImportLogLine("[FBXMesh] selectedPreviewIndex=fallback0 resource=.fbxTemp(name: \"\(fbxPreviewMeshes[0].name)\")")
    } else {
        tools.appendFbxImportLogLine("[FBXMesh] selectedPreviewIndex=none (no visible meshes)")
    }
}
```

---

### 4) autoFit 策略调整：gridPreview 采用 normalization 后禁用 raw-extent autoFit

#### Before（尝试 raw-extent autoFit，容易被异常/大尺度拖到极小）

```swift
// Path: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Function: runFbxImportA2_2A(tools:assets:)
// Purpose: 早期尝试：用 maxExtent 推 fitScale（在 maxExtent=inf 时无意义）
let fitScale = min(10.0, max(0.01, (2.0 / max(1e-3, maxExtent))))
tools.setFbxPreviewScale(fitScale)
tools.appendFbxImportLogLine("[FBXMesh] autoFit scale=\(fitScale) maxExtent=\(maxExtent)")
```

#### After（gridPreview 已 normalization，禁用 autoFit 并留日志）

```swift
// Path: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Function: runFbxImportA2_2A(tools:assets:)
// Purpose:
// - gridPreview 用“固定可视尺寸 normalization”，不再依赖 raw maxExtent
// - 避免 autoFit 把 scale 压得过小导致“只能看到一个”
tools.appendFbxImportLogLine("[FBXMesh] autoFit disabled (gridPreview uses normalization)")
```

---

## 验收方式（结果）

1. MotionEditor → FBX 面板 → Run
2. 日志出现：
   - `[FBXMesh] extractedMeshes=13`
   - 若某 Geometry 异常：`SKIP nonFiniteBounds ... nanPos=...`
   - `autoFit disabled (gridPreview uses normalization)`
3. 画面右侧能看到 **多个 mesh** 的紧凑阵列预览，Scale 滑条对整体生效。

