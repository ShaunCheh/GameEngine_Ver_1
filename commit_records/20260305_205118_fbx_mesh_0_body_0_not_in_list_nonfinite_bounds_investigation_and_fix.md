20260305_205118_fbx_mesh_0_body_0_not_in_list_nonfinite_bounds_investigation_and_fix

## 问题现象

FBX 导入后，日志显示 `0-Body-0`（Geometry #5）被提取到了，但：

- 左侧 FBX 面板的 mesh 列表里 **没有** `0-Body-0`
- 画面里也 **看不到** `0-Body-0`

对应日志片段（用户反馈）：

```text
[FBXMesh] #5 SKIP nonFiniteBounds min=SIMD3<Float>(-inf, -inf, -inf) max=SIMD3<Float>(inf, inf, inf) center=SIMD3<Float>(nan, nan, nan) nanPos=5573 nanNrm=0 ...
[FBXMesh] #5 id=3092681403568 name=0-Body-0 tris=8209 verts=24627 normals=true uvs=true model=0-Body-0:Mesh(...) ...
```

## 根因（为什么“不在列表里、也不显示”）

根因发生在 MotionEditor 的导入流程中：当某个 mesh 的 AABB（`boundsMin/boundsMax/center`）含 NaN/Inf 时，运行时会执行 `SKIP nonFiniteBounds` 分支。

这个分支会导致：

- **不会**调用 `assets.setFbxTempMesh(...)` 注册可渲染资源
- **不会** append 到 `fbxPreviewMeshes`
- 列表 UI 的数据源来自 `fbxPreviewMeshes` → **所以列表里没有**
- 渲染也遍历 `fbxPreviewMeshes` → **所以画面里也没有**

> 注意：日志里仍然会打印 `[FBXMesh] #5 id=... name=0-Body-0 ...`，因为那行是循环末尾的“摘要日志”，不代表该 mesh 已进入预览列表。

对应代码（修改前后同位置，行为不变，只增强日志）：

```swift
// Path: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Function: runFbxImportA2_2A(tools:assets:)
// Purpose: 对 bounds 非有限的 mesh 直接跳过（导致不进列表/不渲染）
let localCenter = (sum.boundsMin + sum.boundsMax) * 0.5
let boundsFinite = isFinite3(sum.boundsMin) && isFinite3(sum.boundsMax) && isFinite3(localCenter)
if !boundsFinite {
    // SKIP：不 setFbxTempMesh、不 append 到 fbxPreviewMeshes
    // ... log ...
} else {
    assets.setFbxTempMesh(name: tempName, mesh: one.mesh)
    fbxPreviewMeshes.append(...)
}
```

## 排查过程与多次修改（按时间线）

### 第 0 步：确认 SKIP 的触发条件

通过导入日志确认 `#5` 触发了 `SKIP nonFiniteBounds`，其 `min/max/center` 出现 `±inf/nan`。

问题因此被定位为：**positions/bounds 被非有限值污染**。

---

### 第 1 次修改：在提取阶段收集 non-finite 控制点，并丢弃引用坏点的三角形

动机：

- FBX 的 `Vertices`（control points）里可能混入少量 NaN/Inf
- 不应该因为少量坏点导致整个 mesh 无法预览

实现：

- 在 `FBXMeshExtractor` 三角化时，若三角形任意顶点控制点（Double）非有限，则：
  - 记录 `nonFiniteControlPointCount/sample`
  - `droppedTrianglesNonFinitePos += 1`
  - 跳过该三角形

并把诊断字段放进 `MeshSummary`，Runtime 导入日志里输出这些字段。

核心代码（修改后）：

```swift
// Path: GameEngine_Ver_1/SharedHost/Importers/FBX/FBXMeshExtractor.swift
// Function: extractMeshFromGeometryNode(_:)
// Purpose: 丢弃引用 non-finite control point 的三角形，避免 inf/nan 污染 positions/bounds
let p0d = try readControlPointD(cpIndex: v0.cp)
let p1d = try readControlPointD(cpIndex: v1.cp)
let p2d = try readControlPointD(cpIndex: v2.cp)
let f0 = isFinite3D(p0d)
let f1 = isFinite3D(p1d)
let f2 = isFinite3D(p2d)
if !(f0 && f1 && f2) {
    droppedTrisNonFinitePos += 1
    continue
}
```

新增日志字段（Runtime）：

```swift
// Path: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Function: runFbxImportA2_2A(tools:assets:)
// Purpose: SKIP 日志中输出 nonFiniteCP/dropTriNFPos/sampleCP
tools.appendFbxImportLogLine(
  "[FBXMesh] #\\(i) SKIP nonFiniteBounds ..."
  + " nonFiniteCP=\\(sum.nonFiniteControlPointCount)"
  + " dropTriNFPos=\\(sum.droppedTrianglesNonFinitePos)"
  + " sampleCP=\\(sum.nonFiniteControlPointSample)"
)
```

用户反馈的新日志（第 1 次修改后）显示：

```text
nonFiniteCP=2 dropTriNFPos=11 sampleCP=[189, 1210]
nanPos=5573
```

结论：

- **确实**存在少量 non-finite control points（2 个），并丢弃了 11 个三角形（tris 也从 8220 变成 8209）
- 但 positions 里仍然有大量“非有限”（`nanPos=5573`，注意此字段统计的是 `!isFinite`，包含 Inf）
- 说明污染来源 **不止** “Double 本身非有限”

---

### 第 2 次修改：定位并阻断 Double→Float 溢出导致的 inf

动机：

- 出现 “`nonFiniteCP` 很小，但 positions 非有限数量很大、bounds 直接 ±inf/nan” 的典型原因是：
  - **Double 值有限，但数值过大**
  - 在 `Double -> Float` 转换时溢出成 `±inf`
  - 继而污染 positions/bounds，触发 SKIP

实现：

- 在提取阶段新增 “是否可安全转 Float” 判定：
  - `abs(p) <= Float.greatestFiniteMagnitude` 且 `Float(p).isFinite`
- 若 Double 有限但不可转换，则归类为 overflow：
  - 记录 `overflowControlPointCount/sample`
  - `droppedTrianglesOverflowPos += 1`
  - 丢弃引用这些 overflow 控制点的三角形

核心代码（修改后）：

```swift
// Path: GameEngine_Ver_1/SharedHost/Importers/FBX/FBXMeshExtractor.swift
// Function: extractMeshFromGeometryNode(_:)
// Purpose: 识别 Double->Float overflow，并丢弃引用 overflow 控制点的三角形
func isConvertibleToFloat3D(_ p: SIMD3<Double>) -> Bool {
    let fMax = Double(Float.greatestFiniteMagnitude)
    if abs(p.x) > fMax || abs(p.y) > fMax || abs(p.z) > fMax { return false }
    let fx = Float(p.x), fy = Float(p.y), fz = Float(p.z)
    return fx.isFinite && fy.isFinite && fz.isFinite
}
...
let c0 = f0 && isConvertibleToFloat3D(p0d)
let c1 = f1 && isConvertibleToFloat3D(p1d)
let c2 = f2 && isConvertibleToFloat3D(p2d)
if !(c0 && c1 && c2) {
    droppedTrisOverflowPos += 1
    continue
}
```

新增日志字段（Runtime）：

```swift
// Path: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Function: runFbxImportA2_2A(tools:assets:)
// Purpose: 在摘要日志与 SKIP 日志中输出 overflowCP/dropTriOverflow/sampleOverflowCP
let ovInfo: String = {
    if sum.overflowControlPointCount <= 0 && sum.droppedTrianglesOverflowPos <= 0 { return "" }
    return " overflowCP=\\(sum.overflowControlPointCount) dropTriOverflow=\\(sum.droppedTrianglesOverflowPos) sampleOverflowCP=\\(sum.overflowControlPointSample)"
}()
tools.appendFbxImportLogLine("...\\(ovInfo)")
```

预期结果：

- 如果根因确实是 Double→Float overflow，则 `#5` 的日志应出现 `overflowCP/dropTriOverflow`，且 mesh 不应再被 `SKIP nonFiniteBounds`
- `0-Body-0` 应进入 `fbxPreviewMeshes`，因此出现在列表并可渲染（坏三角形被丢弃，其余保留）

## 附：字段解释（避免误读）

- `nanPos/nanNrm`：历史命名为 nan，但实际统计是 `!(x.isFinite && y.isFinite && z.isFinite)`，**包含 Inf**。
- `nonFiniteCP`：Double 域已经是 NaN/Inf 的 control points 数量。
- `overflowCP`：Double 有限，但转 Float 后变成非有限的 control points 数量（溢出）。

