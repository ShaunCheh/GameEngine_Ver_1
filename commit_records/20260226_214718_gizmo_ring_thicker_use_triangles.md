20260226_214718_gizmo_ring_thicker_use_triangles

## 目标

让 skeleton rotation gizmo 的三环“**视觉上更粗**”，并且粗细是可控的、跨平台一致的（而不是依赖 Metal 的 line 宽度实现细节）。

## 修改前 / 修改后（如实说明）

- **修改前**
  - Gizmo 三环使用 `MTLPrimitiveType.line`（线段）绘制。
  - 线段在 Metal 中基本是固定的 1px-ish 宽度（即使在不同 GPU/驱动下也可能行为不同），导致“想变粗”没有可靠手段。

- **修改后**
  - Gizmo 三环改为使用 `MTLPrimitiveType.triangle` 绘制“**有厚度的环**”（annulus：内外两个半径之间的面片）。
  - 环的粗细由 `ringHalfWidth`（MODEL space 的半宽）控制，能稳定调节粗细。

## 根因与方案选择

根因是：`line` primitive 的线宽在 Metal 渲染管线中不可像传统 OpenGL 那样随意设置；因此若需求是“环更粗”，正确做法是把“线”升级成“几何体”（三角形带/小管子）。

本次选择 annulus（三角形带）：

- **优点**：实现简单、性能稳定、可直接控制厚度
- **代价**：顶点数增加（但 gizmo 只在选中关节时绘制，可接受）

## 关键改动点（代码）

### 1) gizmo 绘制 primitive 从 `.line` → `.triangle`

- **文件路径**：`GameEngine_Ver_1/Rendering/Renderer.swift`
- **函数/位置**：`drawRectPass(...)` 内 gizmo overlay 段 + overlay pass 的 `drawOverlayGizmoRectPass(...)`

```swift
// GameEngine_Ver_1/Rendering/Renderer.swift
// drawRectPass(...) / drawOverlayGizmoRectPass(...): gizmo 从 line 改为 triangle（厚环）
let gizmoVerts = Self.makeSkeletonRotationGizmoRingTriangleVertices(
    skeleton: skel,
    jointMatricesModel: skinMats,
    jointIndex: selected,
    hotAxis: item.debugGizmoHotAxis,
    activeAxis: item.debugGizmoActiveAxis
)

// 关键：由 line primitive 改为 triangle primitive，厚度由几何决定
enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: vc)
```

### 2) 新增厚环几何生成函数（annulus）

- **文件路径**：`GameEngine_Ver_1/Rendering/Renderer.swift`
- **函数名**：`makeSkeletonRotationGizmoRingTriangleVertices(...)`
- **功能要点**
  - 使用与原先一致的 joint-local 正交基 `x/y/z` 与 `radius`
  - 为每个轴生成一个环（XY/XZ/YZ 平面），每段用 2 个三角形拼出 annulus
  - 新增 `ringHalfWidth`：控制环半宽（MODEL space），即“看起来粗多少”

```swift
// GameEngine_Ver_1/Rendering/Renderer.swift
// makeSkeletonRotationGizmoRingTriangleVertices(...): 生成有厚度的三环（annulus），可控粗细
private static func makeSkeletonRotationGizmoRingTriangleVertices(
    skeleton: GltfSkeletonDebugLoader.SkeletonDebugData,
    jointMatricesModel: [simd_float4x4]?,
    jointIndex: Int,
    hotAxis: RenderGizmoAxis?,
    activeAxis: RenderGizmoAxis?
) -> [VertexPCN] {
    // ... basis + radius 计算 ...

    // 环厚度（MODEL space 半宽）。原先 line 无法可靠变粗，所以改用三角形面片控制厚度。
    let ringHalfWidth: Float = {
        let minW: Float = 0.010
        let w = radius * 0.12
        return min(0.06, max(minW, w.isFinite ? w : minW))
    }()

    // 每段：annulus = 2 triangles（6 verts）
    func addRing(color: SIMD3<Float>, u: SIMD3<Float>, v: SIMD3<Float>) {
        let rOuter = radius + ringHalfWidth
        let rInner = max(0, radius - ringHalfWidth)
        // ... append triangles ...
    }

    // 三个轴环：YZ / XZ / XY
    addRing(color: colX, u: y, v: z)
    addRing(color: colY, u: x, v: z)
    addRing(color: colZ, u: x, v: y)

    return out
}
```

## 可调参数

当前厚度策略在 `ringHalfWidth`：

- `w = radius * 0.12`：随 gizmo 尺寸比例增长（更大的骨骼环更粗）
- `minW = 0.010`：短骨骼也保证可见厚度
- `cap max = 0.06`：避免环厚度过度膨胀

如果还要更粗，优先调大 `0.12`（例如 0.16 / 0.20），其次再调 `minW`。

