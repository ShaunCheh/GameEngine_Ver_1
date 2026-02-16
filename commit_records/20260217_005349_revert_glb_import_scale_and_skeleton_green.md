20260217_005349_revert_glb_import_scale_and_skeleton_green

## Summary

- **骨骼线条改为绿色**：将 skeleton debug lines 的颜色从黄色改为纯绿色，便于区分网格/坐标轴等其它调试元素。
- **撤销 GLB 自动 importScale**：移除 `.glb` 在 `Renderer` 内按 bounds 自动计算并缓存 `importScale` 的逻辑；mesh 顶点与 skeleton lines 不再做额外缩放，保持 **raw glTF 单位**如实渲染。

---

## 1) Renderer：骨骼线条颜色从黄色改为绿色

### Before（黄色）

```swift
// Path: GameEngine_Ver_1/Rendering/Renderer.swift
// Function: drawFrame(camera:lighting:items:)
// Purpose (before): skeleton debug lines 使用黄色。
let skelLineVertices = Self.makeSkeletonLineVertices(
    skeleton: skel,
    color: SIMD3<Float>(1, 1, 0.2)
)
```

### After（纯绿色）

```swift
// Path: GameEngine_Ver_1/Rendering/Renderer.swift
// Function: drawFrame(camera:lighting:items:)
// Purpose (after): skeleton debug lines 使用纯绿色。
let skelLineVertices = Self.makeSkeletonLineVertices(
    skeleton: skel,
    color: SIMD3<Float>(0, 1, 0)
)
```

---

## 2) Renderer：撤销 `.glb` 自动 importScale（mesh + skeleton 不再缩放）

> 背景：此前为了“模型太小肉眼不可见”做过一次临时的自动缩放（按 bounds 把最大边缩放到约 2.0 world units）。\n
> 这次按要求 **撤销**该缩放，让渲染保持 glTF 原始单位。

### 2.1 删除 `glbImportScaleCache`

#### Before（存在缓存字段）

```swift
// Path: GameEngine_Ver_1/Rendering/Renderer.swift
// Type: Renderer
// Purpose (before): 缓存每个 `.glb` 资源的 importScale，供 mesh 与 skeleton 同步缩放。
private var glbImportScaleCache: [RenderMeshResource: Float] = [:]
```

#### After（移除该字段）

```swift
// Path: GameEngine_Ver_1/Rendering/Renderer.swift
// Type: Renderer
// Purpose (after): 不再缓存/使用 importScale。
private var meshCache: [RenderMeshResource: MeshGPU] = [:]
private var skeletonCache: [RenderMeshResource: GltfSkeletonLoader.SkeletonLines] = [:]
```

### 2.2 `getOrLoadMesh(.glb)`：不再计算 glbScale、也不再缩放顶点

#### Before（计算 bounds→glbScale，并对 position 乘缩放）

```swift
// Path: GameEngine_Ver_1/Rendering/Renderer.swift
// Function: getOrLoadMesh(_:)
// Purpose (before): 按 bounds 计算 glbScale，并对 mesh 顶点 position 乘缩放。
let glbScale: Float = {
    var minV = SIMD3<Float>(repeating: .greatestFiniteMagnitude)
    var maxV = SIMD3<Float>(repeating: -.greatestFiniteMagnitude)
    for p in data.positions {
        minV = simd_min(minV, p)
        maxV = simd_max(maxV, p)
    }
    let ext = maxV - minV
    let maxExtent = max(ext.x, max(ext.y, ext.z))
    let targetMaxExtent: Float = 2.0
    if maxExtent > 1e-9 {
        return targetMaxExtent / maxExtent
    }
    return 1.0
}()
glbImportScaleCache[resource] = glbScale

print("[Renderer] loadMesh .glb(\\(name)) ok ... importScale=\\(glbScale)")

vertices.append(VertexPCN(position: data.positions[i] * glbScale,
                          color: albedo,
                          normal: data.normals[i]))
```

#### After（保留 raw 单位，不做缩放）

```swift
// Path: GameEngine_Ver_1/Rendering/Renderer.swift
// Function: getOrLoadMesh(_:)
// Purpose (after): 保持 glTF 原始单位，直接写入 position。
print("[Renderer] loadMesh .glb(\\(name)) ok verts=\\(data.positions.count) idx=\\(data.indices.count)")

vertices.append(VertexPCN(position: data.positions[i],
                          color: albedo,
                          normal: data.normals[i]))
```

### 2.3 Skeleton lines：不再读取 cache，也不再传 scale

#### Before（从 cache 取 scale，并传入 makeSkeletonLineVertices）

```swift
// Path: GameEngine_Ver_1/Rendering/Renderer.swift
// Function: drawFrame(camera:lighting:items:)
// Purpose (before): skeleton lines 与 mesh 同步乘 importScale。
let scale = glbImportScaleCache[item.mesh] ?? 1.0
let skelLineVertices = Self.makeSkeletonLineVertices(
    skeleton: skel,
    color: SIMD3<Float>(0, 1, 0),
    scale: scale
)
```

#### After（直接使用原始 jointPositionsModel）

```swift
// Path: GameEngine_Ver_1/Rendering/Renderer.swift
// Function: drawFrame(camera:lighting:items:)
// Purpose (after): skeleton lines 不再做额外缩放。
let skelLineVertices = Self.makeSkeletonLineVertices(
    skeleton: skel,
    color: SIMD3<Float>(0, 1, 0)
)
```

### 2.4 `makeSkeletonLineVertices`：删除 scale 参数与乘法

#### Before（带 scale 参数，并对 joint position 乘 scale）

```swift
// Path: GameEngine_Ver_1/Rendering/Renderer.swift
// Function: makeSkeletonLineVertices(skeleton:color:scale:)
// Purpose (before): 缩放 jointPositionsModel 以匹配 mesh importScale。
private static func makeSkeletonLineVertices(
    skeleton: GltfSkeletonLoader.SkeletonLines,
    color: SIMD3<Float>,
    scale: Float = 1.0
) -> [VertexPCN] {
    // ...
    out.append(VertexPCN(position: pos[p] * scale, color: color, normal: n))
    out.append(VertexPCN(position: pos[i] * scale, color: color, normal: n))
    // ...
}
```

#### After（移除 scale 参数，直接使用 jointPositionsModel）

```swift
// Path: GameEngine_Ver_1/Rendering/Renderer.swift
// Function: makeSkeletonLineVertices(skeleton:color:)
// Purpose (after): 保持 glTF 原始单位输出骨骼线条顶点。
private static func makeSkeletonLineVertices(
    skeleton: GltfSkeletonLoader.SkeletonLines,
    color: SIMD3<Float>
) -> [VertexPCN] {
    // ...
    out.append(VertexPCN(position: pos[p], color: color, normal: n))
    out.append(VertexPCN(position: pos[i], color: color, normal: n))
    // ...
}
```

---

## Files changed

- **Updated**: `GameEngine_Ver_1/Rendering/Renderer.swift`
- **Added**: `commit_records/20260217_005349_revert_glb_import_scale_and_skeleton_green.md`

---

## Test plan（手工验证）

1. 运行 `Nier2BScene`。\n
2. 控制台应不再出现 `importScale=` 的日志字段；骨骼线条应为绿色。\n
3. 注意：由于撤销 importScale，若 glb 原始尺寸非常小，模型可能再次“肉眼不可见”（这是符合本次撤销目标的表现）。\n
