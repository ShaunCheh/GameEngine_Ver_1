20260213_181307_smooth_normals_schemeA_stl

## Summary

- **问题原因**：STL 导入时对每个三角形的 3 个顶点写入同一条法线（flat shading），导致光照在三角形之间跳变，看起来“棱角分明的多边形块”。\n+- **方案A实施**：在 STL 网格归一化后，对三角形汤做 **smooth normals** 后处理：按“共享顶点位置”聚合相邻三角面法线并平均（面积加权），并引入 **crease angle**（默认 60°）保留硬边。\n+- **渲染管线不变**：不改 shader / pipeline，只提升 `VertexPCN.normal` 的质量（Lit 模式下表面更光滑）。\n+
## 1) Before：STL 每个三角形是 flat normal（明暗按三角形分块）

```swift
// Path: GameEngine_Ver_1/Rendering/Renderer.swift
// Function: parseBinaryStlToFaceColoredMesh(data:normalizeToMaxExtent:)
// Purpose (before): 每个三角形写入同一个 nn -> flat shading，表面会呈现三角分块明暗。
let nn = (chosenLen2 > 1e-10) ? (chosenN / sqrt(chosenLen2)) : SIMD3<Float>(0, 1, 0)

let baseIndex = UInt32(vertices.count)
vertices.append(VertexPCN(position: v0, color: albedo, normal: nn))
vertices.append(VertexPCN(position: v1, color: albedo, normal: nn))
vertices.append(VertexPCN(position: v2, color: albedo, normal: nn))
```

## 2) After：增加 smooth normals 后处理（共享顶点平均 + crease angle）

### 改动点：在归一化后、return 之前调用 smooth normals

```swift
// Path: GameEngine_Ver_1/Rendering/Renderer.swift
// Function: parseBinaryStlToFaceColoredMesh(data:normalizeToMaxExtent:)
// Purpose (after):
// - 归一化完成后，对三角形汤计算 per-vertex smooth normals
// - positionQuantizeEps：用量化解决 float 误差导致“本应共享但不共享”
// - creaseAngleDeg：保留硬边（60° 默认；180° 表示完全平滑）
Self.applySmoothNormalsForTriSoup(
    vertices: &vertices,
    indices: indices,
    positionQuantizeEps: 1e-4,
    creaseAngleDeg: 60
)
```

### 核心实现：按顶点位置分组 + 按 crease 角度聚类

```swift
// Path: GameEngine_Ver_1/Rendering/Renderer.swift
// Function: applySmoothNormalsForTriSoup(vertices:indices:positionQuantizeEps:creaseAngleDeg:)
// Purpose:
// - 先为每个顶点索引计算其所属三角面的“面积加权面法线”（cross(p1-p0, p2-p0)）
// - 用 positionQuantizeEps 把 position 量化成 key，聚合“共享顶点”
// - 在同一 key 下，用 creaseAngleCos 做聚类：夹角过大则分簇（保留硬边）
// - 对每簇累加的法线归一化后写回簇内所有顶点 normal
private static func applySmoothNormalsForTriSoup(
    vertices: inout [VertexPCN],
    indices: [UInt32],
    positionQuantizeEps: Float,
    creaseAngleDeg: Float
) {
    // ...
}
```

### 细节：法线方向对齐（减少平均时相互抵消）

```swift
// Path: GameEngine_Ver_1/Rendering/Renderer.swift
// Function: applySmoothNormalsForTriSoup(...)
// Purpose: 某些 STL 可能三角形绕序不一致；用导入时保存的 normal 做参考，必要时翻转几何面法线。
var fn = simd_cross(p1 - p0, p2 - p0) // area-weighted
let ref = vertices[i0].normal
if simd_dot(fn, ref) < 0 { fn = -fn }
```

## Notes（调参建议）

- **仍然会看到轮廓的“几何折线”**：smooth normals 主要改善“光照分块”；如果想让轮廓也更圆，需要更高面数/细分（几何层面）。\n+- **`creaseAngleDeg`**：\n+  - 60°：默认，兼顾曲面平滑与保留锐边\n+  - 180°：完全平滑（硬边也会被抹平）\n+- **`positionQuantizeEps`**：\n+  - 若仍显得“碎”：可以适当增大 eps（更容易把顶点归为同一组）\n+  - 若硬边被过度平滑：可以减小 eps 或降低 creaseAngleDeg\n+
