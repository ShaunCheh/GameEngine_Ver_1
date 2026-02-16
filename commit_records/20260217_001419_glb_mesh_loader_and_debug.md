20260217_001419_glb_mesh_loader_and_debug

## Summary

- **实现 `.glb` 三角网格解析并绘制**：新增 `GltfMeshLoader` 从 GLB(JSON+BIN) 解析默认 scene 的 node→mesh→primitives，合并所有 TRIANGLES primitive，返回真实 mesh（不再 fallback cube）。
- **为“看不到模型/看不到立方体”加调试日志**：在 `Renderer.drawFrame(...)` 添加分段 guard 日志、viewport 0 尺寸跳过日志、item 绘制日志、glb 加载日志；在 `GltfMeshLoader` 输出合并统计 + bounds/extent。
- **修复“模型太小看不见”的可视性问题**：在 Renderer 里按 glb bounds 自动计算 `importScale`（把最大边缩放到约 2.0 世界单位），并同步应用到 **mesh 顶点** 与 **skeleton lines**，避免骨骼与模型错位。

---

## 1) Renderer：`.glb` 从“未实现→fallback cube”改为“解析并返回真实 mesh”

### Before（`.glb` 不支持 mesh，本体回退到 `fallbackMesh`）

```swift
// Path: GameEngine_Ver_1/Rendering/Renderer.swift
// Function: getOrLoadMesh(_:)
// Purpose (before): `.glb` 仅用于 skeleton debug lines；mesh 本体未实现，直接返回 nil -> fallback cube。
case .glb:
    // Mesh loading for glb is not implemented yet; we can still draw debug skeleton lines.
    return nil
```

### After（`.glb(name:)` 调用 `GltfMeshLoader`，创建 GPU vertex/index buffer）

```swift
// Path: GameEngine_Ver_1/Rendering/Renderer.swift
// Function: getOrLoadMesh(_:)
// Purpose (after):
// - `.glb(name:)` 解析并合并 TRIANGLES primitives，构建 VertexPCN + indices
// - 失败时仍可 fallback（并打印原因）
case .glb(let name):
    guard let data = GltfMeshLoader.loadMergedTriangleMeshFromGlb(resourceName: name) else {
        print("[Renderer] GLB mesh load failed; fallback cube will be used: \(name).glb")
        return nil
    }

    let albedo = SIMD3<Float>(0.78, 0.78, 0.82) // neutral gray
    var vertices: [VertexPCN] = []
    vertices.reserveCapacity(data.positions.count)
    for i in 0..<data.positions.count {
        vertices.append(VertexPCN(position: data.positions[i],
                                  color: albedo,
                                  normal: data.normals[i]))
    }
    return Self.makeMeshBuffers(device: device,
                                vertices: vertices,
                                indices: data.indices,
                                vertexLabel: "Mesh.GLB.Vertices",
                                indexLabel: "Mesh.GLB.Indices")
```

---

## 2) 新增 `GltfMeshLoader`：GLB → 合并后的三角 mesh（positions/normals/indices）

### After（新增文件）

```swift
// Path: GameEngine_Ver_1/Gltf/GltfMeshLoader.swift
// Type: GltfMeshLoader
// Function: loadMergedTriangleMeshFromGlb(resourceName:)
// Purpose:
// - 读取 bundle 中 `name.glb`（root + `GameEngine_Ver_1/` 子目录 fallback）
// - 使用 `GlbParser` 提取 JSON/BIN
// - 解析 glTF JSON 的最小字段：scenes/nodes/meshes/primitives/accessors/bufferViews
// - 计算 node global matrix（parent * local）
// - 遍历默认 scene 的 node graph：合并所有 TRIANGLES primitive
// - 对 positions/normals 应用 node global transform
static func loadMergedTriangleMeshFromGlb(resourceName: String) -> MeshData? { /* ... */ }
```

### 解析范围（如实说明当前支持/不支持）

- **支持**：
  - primitive `mode == TRIANGLES`（或 mode 缺省）
  - `POSITION` accessor：`componentType == FLOAT(5126)` + `type == VEC3`
  - `NORMAL` accessor：同上；缺失则基于 indices 生成平滑法线
  - indices accessor：`UNSIGNED_BYTE(5121)` / `UNSIGNED_SHORT(5123)` / `UNSIGNED_INT(5125)`
  - `bufferView.byteStride`（interleaved 顶点）与 `accessor.byteOffset`
  - node 变换：`matrix` 或 TRS（translation/rotation/scale）
- **暂不支持**（因此没有做多 drawcall）：
  - 材质/贴图（PBR）、顶点色、UV
  - skin GPU 蒙皮、动画、morph targets

---

## 3) Renderer：添加渲染链路与 viewport 的调试日志（定位“完全没画出来”）

### Before（单个大 guard，失败时无信息）

```swift
// Path: GameEngine_Ver_1/Rendering/Renderer.swift
// Function: drawFrame(camera:lighting:items:)
// Purpose (before): 任意一步失败直接 return，无法区分 drawable/rpd/commandBuffer 等失败原因。
guard let v = view,
      let drawable = v.currentDrawable,
      let rpd = v.currentRenderPassDescriptor,
      let cmd = queue.makeCommandBuffer(),
      let enc = cmd.makeRenderCommandEncoder(descriptor: rpd) else { return }
```

### After（分段 guard + 节流日志 + viewport 0 尺寸跳过日志）

```swift
// Path: GameEngine_Ver_1/Rendering/Renderer.swift
// Function: drawFrame(camera:lighting:items:)
// Purpose (after):
// - 逐段打印 early-exit 原因（view/drawable/rpd/cmd/encoder）
// - 打印一次首帧成功信息（drawableSize、pixelFormat）
// - 打印 viewport layout（windowPx / viewportCount），以及 0 尺寸 viewport 的跳过原因
guard let v = view else { print("[Renderer] drawFrame early-exit: view == nil"); return }
guard let drawable = v.currentDrawable else { print("[Renderer] drawFrame early-exit: currentDrawable == nil"); return }
guard let rpd = v.currentRenderPassDescriptor else { print("[Renderer] drawFrame early-exit: currentRenderPassDescriptor == nil"); return }
guard let cmd = queue.makeCommandBuffer() else { print("[Renderer] drawFrame early-exit: makeCommandBuffer failed"); return }
guard let enc = cmd.makeRenderCommandEncoder(descriptor: rpd) else { print("[Renderer] drawFrame early-exit: makeRenderCommandEncoder failed"); return }
```

---

## 4) 调试结论：mesh 实际被画了，但模型尺寸太小导致肉眼不可见

运行时日志（节选，来源于新增日志输出）：

```text
[GltfMeshLoader] fbx-nier.glb ... mergedPrims=25 ... verts=60595 idx=280713 ... extent=SIMD3<Float>(0.0101382, 0.0170323, 0.0060409065)
```

解释：

- mesh **成功解析/合并**（6 万顶点、28 万索引，skipped=0），说明 loader 与 `.glb` 数据是通的。
- 但 **extent 只有 0.017 个世界单位量级**，而 OrbitCamera 初始距离是 3，导致模型在屏幕上几乎是“像素级小点”，肉眼看不到。
- 同时还观察到首帧 viewport `windowPx=(0,0)` 导致一次跳过（后续恢复为 `1920x1080`），但并非主要原因。

---

## 5) 可视性修复：为 `.glb` 自动计算 `importScale`，同步放大 mesh 与 skeleton lines

### After（根据 bounds 计算缩放，并缓存到 `glbImportScaleCache`）

```swift
// Path: GameEngine_Ver_1/Rendering/Renderer.swift
// Function: getOrLoadMesh(_:)
// Purpose:
// - 将 glb 最大边缩放到 targetMaxExtent（当前为 2.0 world units）
// - 缩放 cache keyed by RenderMeshResource，供 skeleton lines 同步使用
let glbScale: Float = {
    // compute bounds + maxExtent...
    let targetMaxExtent: Float = 2.0
    return targetMaxExtent / maxExtent
}()
glbImportScaleCache[resource] = glbScale
```

### After（mesh 顶点 position 乘 `glbScale`）

```swift
// Path: GameEngine_Ver_1/Rendering/Renderer.swift
// Function: getOrLoadMesh(_:)
// Purpose: 将 tiny GLB 放大到可见尺度（normal 保持单位向量）。
vertices.append(VertexPCN(position: data.positions[i] * glbScale,
                          color: albedo,
                          normal: data.normals[i]))
```

### After（skeleton lines 同步乘 `glbScale`，避免与 mesh 错位）

```swift
// Path: GameEngine_Ver_1/Rendering/Renderer.swift
// Function: makeSkeletonLineVertices(skeleton:color:scale:)
// Purpose: GLB mesh 使用 importScale 后，骨骼线条必须一致缩放才能保持重合。
out.append(VertexPCN(position: pos[parent] * scale, color: color, normal: n))
out.append(VertexPCN(position: pos[i] * scale, color: color, normal: n))
```

---

## Files changed

- **Added**: `GameEngine_Ver_1/Gltf/GltfMeshLoader.swift`
- **Updated**: `GameEngine_Ver_1/Rendering/Renderer.swift`

---

## Test plan（手工验证）

1. 运行 `Nier2BScene`（`objectMesh = .glb(name: "fbx-nier")`）。\n
2. 观察控制台：应看到 `loadMesh .glb(fbx-nier) ok ... importScale=...` 与 `[GltfMeshLoader] ... extent=...`。\n
3. 画面应能看到：灰网格、XYZ 轴、放大后的模型本体；打开 `debugDrawSkeleton` 时骨骼线条应与模型大体重合。\n
