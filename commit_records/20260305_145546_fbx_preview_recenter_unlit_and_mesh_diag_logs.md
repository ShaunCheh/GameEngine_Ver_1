# 20260305_145546_fbx_preview_recenter_unlit_and_mesh_diag_logs

## 目的 / 现象

在 MotionEditor 的 FBX Phase 1 预览里，出现“**坐标轴在一处、网格看起来像一团黑块/不知道在哪**”的情况。

结合导入日志可见 mesh 的 bounds 中心 \(y\) 明显远离原点（例如 \(y≈132\)），因此需要：

- **把预览网格 recenter 到原点**，避免“轴在原点、网格跑远”导致误判。
- 在确认几何正确前，先用 **unlit** 排除光照/法线 mapping 造成的“发黑”干扰。
- 增加最小诊断日志，快速判定是否存在 **NaN/Inf** 或 **退化三角形**。
- 清理 Geometry 名称中的 `NUL/控制字符`，避免日志输出被污染（例如 `8-Hair-0\0\01Geometry`）。

---

## 变更文件

- `GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift`
  - 预览渲染：使用 bounds center 做 recenter，并把 shading 改成 `unlitVertexColor`
  - 导入日志：输出 `[FBXMesh] center=...` + `[FBXMeshDiag] ...`
  - 新增 `makeMeshDiag(mesh:)`：统计 NaN/Inf 与退化三角形
- `GameEngine_Ver_1/SharedHost/Importers/FBX/FBXMeshExtractor.swift`
  - 日志用的 `geometryDisplayName` 增加 `sanitizeDisplayString`：去掉 NUL/控制字符

---

## 修改细节（前/后对照）

### 1) 预览网格移动到中心（recenter）并切换为 unlit

#### Before

```590:626:GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Path: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Function: makeFrame(viewportLayout:skeletonStyleMode:)
// Purpose: Phase1 预览网格（未 recenter，使用 litLambert）
let previewItems: [RenderItem] = {
    guard let name = fbxPreviewMeshName else { return [] }
    var m = matrix_identity_float4x4
    m.columns.3.x = 1.8 // offset to the right of the skeleton viewer
    return [
        RenderItem(
            mesh: .fbxTemp(name: name),
            shading: .litLambert,
            modelMatrix: m,
            skinningMode: .none,
            jointMatricesModel: nil,
            debugDrawAxes: true,
            debugDrawSkeleton: false,
            // ...
        )
    ]
}()
```

#### After

```590:632:GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Path: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Function: makeFrame(viewportLayout:skeletonStyleMode:)
// Purpose:
// - 用 bounds center 让预览网格回到原点附近（避免“轴在这，网格在远处”）
// - 用 unlit 先验证几何，不让光照/法线映射干扰判断
let previewItems: [RenderItem] = {
    guard let name = fbxPreviewMeshName else { return [] }
    // Recenter imported mesh around origin to avoid "axis here, mesh far away".
    let offset = SIMD3<Float>(1.8, 0, 0) // keep it to the right of the skeleton viewer
    let m = simd_float4x4.translation(offset - fbxPreviewMeshCenter)
    return [
        RenderItem(
            mesh: .fbxTemp(name: name),
            // Use unlit first to validate geometry independent of normal mapping.
            shading: .unlitVertexColor,
            modelMatrix: m,
            skinningMode: .none,
            jointMatricesModel: nil,
            debugDrawAxes: true,
            debugDrawSkeleton: false,
            // ...
        )
    ]
}()
```

---

### 2) 导入时记录 center + 增加 Mesh 诊断日志

#### Before

```675:690:GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Path: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Function: runFbxImportA2_2A(tools:assets:)
// Purpose: 仅输出 selected/bounds 等摘要，不输出 center/诊断统计
let extracted = try FBXMeshExtractor.extractBestMesh(doc: doc)
let sum = extracted.summary
tools.appendFbxImportLogLine("[FBXMesh] selected id=\\(sum.geometryId) name=\\(sum.geometryName) tris=\\(sum.triangleCount) verts=\\(sum.vertexCount) normals=\\(sum.hasNormals) uvs=\\(sum.hasUVs)")
tools.appendFbxImportLogLine("[FBXMesh] bounds min=\\(sum.boundsMin) max=\\(sum.boundsMax)")
```

#### After

```675:702:GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Path: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Function: runFbxImportA2_2A(tools:assets:)
// Purpose:
// - 记录 center，用于预览 recenter
// - 输出最小诊断：NaN/Inf 与退化三角形占比，快速判断“几何是否坏”
let extracted = try FBXMeshExtractor.extractBestMesh(doc: doc)
let sum = extracted.summary
tools.appendFbxImportLogLine("[FBXMesh] selected id=\\(sum.geometryId) name=\\(sum.geometryName) tris=\\(sum.triangleCount) verts=\\(sum.vertexCount) normals=\\(sum.hasNormals) uvs=\\(sum.hasUVs)")
tools.appendFbxImportLogLine("[FBXMesh] bounds min=\\(sum.boundsMin) max=\\(sum.boundsMax)")
let center = (sum.boundsMin + sum.boundsMax) * 0.5
fbxPreviewMeshCenter = center
tools.appendFbxImportLogLine("[FBXMesh] center=\\(center)")

let diag = makeMeshDiag(mesh: extracted.mesh)
tools.appendFbxImportLogLine("[FBXMeshDiag] nanPos=\\(diag.nanPos) nanNrm=\\(diag.nanNrm) degenerateTris=\\(diag.degenerateTris)/\\(max(1, sum.triangleCount))")
```

---

### 3) 新增 Mesh 诊断统计函数（NaN/Inf + 退化三角形）

#### After（新增）

```704:748:GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Path: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Function: makeMeshDiag(mesh:)
// Purpose:
// - nanPos/nanNrm：检测 positions/normals 的 NaN/Inf
// - degenerateTris：检测三角形面积过小/非法索引
private func makeMeshDiag(mesh: FBXMeshExtractor.MeshData) -> MeshDiag {
    func isBad(_ v: SIMD3<Float>) -> Bool {
        !(v.x.isFinite && v.y.isFinite && v.z.isFinite)
    }

    let nanPos = mesh.positions.reduce(0) { $0 + (isBad($1) ? 1 : 0) }
    let nanNrm = mesh.normals.reduce(0) { $0 + (isBad($1) ? 1 : 0) }

    var degenerate = 0
    if mesh.indices.count >= 3 {
        for t in stride(from: 0, to: mesh.indices.count - 2, by: 3) {
            let i0 = Int(mesh.indices[t + 0])
            let i1 = Int(mesh.indices[t + 1])
            let i2 = Int(mesh.indices[t + 2])
            if i0 < 0 || i1 < 0 || i2 < 0 || i0 >= mesh.positions.count || i1 >= mesh.positions.count || i2 >= mesh.positions.count {
                degenerate += 1
                continue
            }
            let p0 = mesh.positions[i0]
            let p1 = mesh.positions[i1]
            let p2 = mesh.positions[i2]
            let e1 = p1 - p0
            let e2 = p2 - p0
            let a2 = simd_length_squared(simd_cross(e1, e2))
            if !a2.isFinite || a2 < 1e-10 {
                degenerate += 1
            }
        }
    }

    return MeshDiag(nanPos: nanPos, nanNrm: nanNrm, degenerateTris: degenerate)
}
```

---

### 4) 清理 Geometry 名称中的 NUL/控制字符（日志可读性）

#### Before

```336:346:GameEngine_Ver_1/SharedHost/Importers/FBX/FBXMeshExtractor.swift
// Path: GameEngine_Ver_1/SharedHost/Importers/FBX/FBXMeshExtractor.swift
// Function: geometryDisplayName(_:)
// Purpose: 直接返回 FBX string 属性，可能包含 NUL/控制字符
private static func geometryDisplayName(_ geo: FBXNode) -> String {
    for p in geo.properties {
        if case .string(let s) = p, !s.isEmpty, s != "Mesh" { return s }
    }
    return "Geometry(\\(geometryId(geo)))"
}
```

#### After

```336:367:GameEngine_Ver_1/SharedHost/Importers/FBX/FBXMeshExtractor.swift
// Path: GameEngine_Ver_1/SharedHost/Importers/FBX/FBXMeshExtractor.swift
// Function: geometryDisplayName(_:) / sanitizeDisplayString(_:)
// Purpose:
// - 用 sanitizeDisplayString 过滤 NUL/控制字符，避免日志出现不可见乱码
private static func geometryDisplayName(_ geo: FBXNode) -> String {
    for p in geo.properties {
        if case .string(let s) = p, !s.isEmpty, s != "Mesh" { return sanitizeDisplayString(s) }
    }
    return "Geometry(\\(geometryId(geo)))"
}

private static func sanitizeDisplayString(_ s: String) -> String {
    let prefix = s.split(separator: "\\0", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? s
    let filtered = prefix.unicodeScalars.filter { u in
        if u.value < 0x20 { return u == "\\n" || u == "\\t" }
        return true
    }
    let cleaned = String(String.UnicodeScalarView(filtered))
    return cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
}
```

---

## 验收方式

1. MotionEditor → 点击 **FBX** → 面板点击 **Run**
2. 日志新增：
   - `[FBXMesh] center=...`
   - `[FBXMeshDiag] nanPos=... nanNrm=... degenerateTris=.../...`
3. 预览画面：
   - 预览网格应出现在坐标轴附近（已 recenter），并且使用 **unlit** 更容易看清几何轮廓

