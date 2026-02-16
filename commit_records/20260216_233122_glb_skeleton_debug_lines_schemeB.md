20260216_233122_glb_skeleton_debug_lines_schemeB

## Summary

- **实现 glTF(GLB) 骨骼线条绘制（像 Blender 一样）**：新增一个轻量 GLB skeleton 解析器（只读 `nodes/skins`），将 joint 的父子关系转换为 line segments，并复用 `Renderer` 现有的 `.line` 绘制通道渲染。\n
- **逐 item 开关**：在 `RenderItem` 新增 `debugDrawSkeleton`，类似 `debugDrawAxes`。\n
- **Mesh 三角面暂不支持 GLB**：`RenderMeshResource.glb` 目前只用于骨骼线条；mesh 本体仍回退到 fallback cube（后续可再补 glb mesh loader）。\n

---

## 1) 新增 GLB 解析器：提取 JSON/BIN chunk

```swift
// Path: GameEngine_Ver_1/Gltf/GlbParser.swift
// Type: GlbParser
// Function: parse(_:)
// Purpose:
// - 解析 GLB header + chunks\n
// - 提取 JSON chunk（必须）与 BIN chunk（可选）
enum GlbParser {
    struct Glb { let json: Data; let bin: Data? }
    static func parse(_ data: Data) throws -> Glb { /* ... */ }
}
```

---

## 2) 新增 glTF skeleton loader：从 nodes/skins 生成骨骼线条数据

```swift
// Path: GameEngine_Ver_1/Gltf/GltfSkeletonLoader.swift
// Type: GltfSkeletonLoader
// Function: loadSkeletonLinesFromGlb(resourceName:)
// Purpose:
// - JSON 只解析：nodes(matrix或TRS, children) + skins[0].joints\n
// - children 反推 parent\n
// - 计算 node global transform（parent * local）\n
// - joints nodeIndex -> jointIndex 映射，并把 parent 规约到 joint-space\n
// - 输出 jointPositionsModel + jointParents，用于画线
struct GltfSkeletonLoader {
    struct SkeletonLines {
        var jointParents: [Int]
        var jointPositionsModel: [SIMD3<Float>]
    }
}
```

---

## 3) RenderItem：新增 debugDrawSkeleton 开关（逐 item 控制）

### Before

```swift
// Path: GameEngine_Ver_1/Rendering/Renderer.swift
// Type: RenderItem
// Purpose (before): 只有 debugDrawAxes。
struct RenderItem {
    var debugDrawAxes: Bool
}
```

### After

```swift
// Path: GameEngine_Ver_1/Rendering/Renderer.swift
// Type: RenderItem
// Purpose (after): 新增 debugDrawSkeleton。
struct RenderItem {
    var debugDrawAxes: Bool
    var debugDrawSkeleton: Bool
}
```

---

## 4) Renderer：缓存 skeleton 并画线（复用 pipelineUnlit + depthStateLines）

### After（新增 RenderMeshResource.glb + skeletonCache + draw pass）

```swift
// Path: GameEngine_Ver_1/Rendering/Renderer.swift
// Types: RenderMeshResource.glb / skeletonCache
// Purpose:
// - glb 资源目前仅用于 skeleton lines\n
// - skeletonCache: CPU cache
enum RenderMeshResource: Hashable {
    case obj(name: String)
    case stl(name: String)
    case glb(name: String)
}

private var skeletonCache: [RenderMeshResource: GltfSkeletonLoader.SkeletonLines] = [:]

private func getOrLoadSkeletonLines(_ resource: RenderMeshResource) -> GltfSkeletonLoader.SkeletonLines? {
    guard case .glb(let name) = resource else { return nil }
    return GltfSkeletonLoader.loadSkeletonLinesFromGlb(resourceName: name)
}
```

```swift
// Path: GameEngine_Ver_1/Rendering/Renderer.swift
// Function: drawFrame(...)
// Purpose (after):
// - 在每个 item 的 axes 之后，若 debugDrawSkeleton=true 则画 skeleton line vertices\n
// - 使用同一个 mvp = proj * view * modelMatrix，使骨骼线条与模型变换一致
if item.debugDrawSkeleton, let skel = getOrLoadSkeletonLines(item.mesh) {
    let verts = Self.makeSkeletonLineVertices(skeleton: skel, color: SIMD3<Float>(1, 1, 0.2))
    enc.setRenderPipelineState(pipelineUnlit)
    enc.setDepthStencilState(depthStateLines)
    enc.drawPrimitives(type: .line, vertexStart: 0, vertexCount: verts.count)
}
```

---

## 5) Scene：打开 debugDrawSkeleton（非 glb 时无效果）

```swift
// Path: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Property: renderItems
// Purpose (after): 打开 debugDrawSkeleton；只有当 mesh 是 .glb 且包含 joints 才会画线。
RenderItem(mesh: objectMesh,
           shading: objectShading,
           modelMatrix: objectModelMatrix,
           debugDrawAxes: true,
           debugDrawSkeleton: true)
```

---

## Files changed

- **Added**: `GameEngine_Ver_1/Gltf/GlbParser.swift`
- **Added**: `GameEngine_Ver_1/Gltf/GltfSkeletonLoader.swift`
- **Updated**: `GameEngine_Ver_1/Rendering/Renderer.swift`
- **Updated**: `GameEngine_Ver_1/Runtime/Nier2BScene.swift`

---

## Test plan（手工验证）

1. 在 app bundle 中放入 `xxx.glb`（包含 `skins[0].joints` 与对应 `nodes`）。\n
2. 在 scene 中把 mesh 改为：`RenderMeshResource.glb(name: \"xxx\")`。\n
3. 运行后应看到黄色骨骼线段（父 joint -> 子 joint）。\n

