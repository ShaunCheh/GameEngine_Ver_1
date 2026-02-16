---
name: glb_mesh_loader
overview: 为 `RenderMeshResource.glb` 实现真实三角网格解析与 GPU buffer 构建：从 `.glb` 提取 JSON/BIN，解析默认 scene 的 node->mesh/primitive，合并所有 triangle primitives（应用 node 全局变换），生成 `VertexPCN` + indices，交给 `Renderer` 绘制（不再 fallback cube）。
todos:
  - id: add-gltf-mesh-loader
    content: 新增 `GltfMeshLoader.swift`：解析 GLB 的 scenes/nodes/meshes/accessors/bufferViews，并合并 triangle primitives（应用 node 全局变换）输出 VertexPCN+indices。
    status: pending
  - id: wire-into-renderer
    content: 在 `Renderer.getOrLoadMesh` 的 `.glb` 分支调用 `GltfMeshLoader` 并创建 MTLBuffer；失败回退 fallbackMesh 并打印 debug 信息。
    status: pending
  - id: run-scene-smoke-test
    content: 运行 `Nier2BScene`：确认 glb 模型可见、skeleton lines 不再触发 fallback cube 的误导；记录若存在坐标系方向问题。
    status: pending
isProject: false
---

# GLB mesh 解析并返回真实 Mesh

## 目标与约束

- **目标**：让 `.glb(name:)` 不再走 `fallbackMesh`，而是解析并返回真实三角网格（合并所有 primitives），在 `Nier2BScene` 里能看到 `fbx-nier.glb` 的模型本体。
- **范围（按你选择）**：
  - 遍历 **默认 scene** 的所有 `node`，找到 `node.mesh`，对其所有 **triangle primitives** 合并成一个大 mesh。
  - **应用 node 的全局 transform** 到顶点位置/法线（确保与 skeleton lines 的 node 空间一致）。
  - **颜色/材质**：统一中性灰 albedo（不解析材质/贴图/顶点色）。
- **暂不做**（后续可扩展）：skin GPU 蒙皮、动画、纹理采样、多材质分 draw call、morph targets。

## 现状定位（为什么现在会画 cube）

- `Renderer.getOrLoadMesh(.glb)` 目前直接 `return nil`，导致落到 `fallbackMesh`：

```173:197:/Users/shaun/Library/Mobile Documents/com~apple~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/Rendering/Renderer.swift
case .glb:
    // Mesh loading for glb is not implemented yet; we can still draw debug skeleton lines.
    return nil
// ...
return fallbackMesh
```

## 实施方案

### 1) 新增 `GltfMeshLoader`（纯 Swift 解析 glTF JSON + BIN）

- **新增文件**：[.../GameEngine_Ver_1/GameEngine_Ver_1/Gltf/GltfMeshLoader.swift](/Users/shaun/Library/Mobile%20Documents/com~apple~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/Gltf/GltfMeshLoader.swift)
- **输入**：`resourceName: String`（与 `GltfSkeletonLoader` 一样的 bundle 查找策略）
- **内部流程**：
  - 用现有 `[.../Gltf/GlbParser.swift](/Users/shaun/Library/Mobile%20Documents/com~apple~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/Gltf/GlbParser.swift)` 解析 `.glb`，拿到 `json` + `bin`。
  - `Decodable` 解析最小 glTF JSON：
    - `scenes`, `scene`(default scene index), `nodes[]`（children + mesh + matrix/TRS）
    - `meshes[].primitives[]`（attributes + indices + mode）
    - `accessors[]`, `bufferViews[]`, `buffers[]`
  - **计算 node 全局矩阵**（与 `GltfSkeletonLoader` 同思路：由 children 反推 parent，再 memoized `global = parentGlobal * local`）。
  - **遍历默认 scene 根节点**，DFS 收集所有 node。
  - 对每个 node：若有 `mesh`，遍历该 mesh 的 primitives：
    - 仅处理 `mode == 4`（TRIANGLES）或 `mode == nil`（默认 triangles）。
    - 读取 accessor：
      - `POSITION`：必须，`VEC3` + `FLOAT`。
      - `NORMAL`：可选，`VEC3` + `FLOAT`；缺失时生成平滑法线（基于 indices）。
      - `indices`：可选，支持 `UNSIGNED_SHORT(5123)` / `UNSIGNED_INT(5125)`；缺失则生成顺序 indices。
    - 将 primitive 顶点变换到**模型空间**：
      - `pos = (nodeGlobal * float4(pos,1)).xyz`
      - `normal = normalize((nodeGlobal3x3InverseTranspose) * normal)`（或若 node 无缩放/剪切，可用 3x3 旋转部分；计划中会按稳妥做法实现）。
    - `VertexPCN.color` 全部写为中性灰（例如 `SIMD3<Float>(0.78,0.78,0.82)`，与 STL path 一致）。
    - 合并策略：追加到总 `vertices`/`indices`，对 indices 加 `baseVertex` 偏移。
- **输出**：`(vertices: [VertexPCN], indices: [UInt32])`，并可选返回统计信息用于 debug log（vertexCount/indexCount/ignoredPrimitiveCount）。

### 2) 在 `Renderer` 接入 `.glb` mesh 加载

- **修改文件**：[.../Rendering/Renderer.swift](/Users/shaun/Library/Mobile%20Documents/com~apple~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/Rendering/Renderer.swift)
- **改动点**：在 `getOrLoadMesh` 的 `.glb(let name)` 分支调用 `GltfMeshLoader`，并用现有 `makeMeshBuffers(device:vertices:indices:)` 创建 `MTLBuffer`。
- **失败策略**：若解析失败/不支持，则打印一次性 debug 信息并回退 `fallbackMesh`（保持现有容错）。

### 3) 验证与对齐

- **Nier2BScene**：保持 `objectMesh = .glb(name: "fbx-nier")`，运行应看到模型本体，不再只有 cube。
- **骨骼线条**：`debugDrawSkeleton=true` 时，线条应与模型大体重合（若不重合，优先检查 nodeGlobal 的应用是否一致）。
- **坐标系风险（先不强行修）**：glTF 常见 Y-up/Z-forward，而你引擎多处使用 worldUp=(0,0,1)。如果模型“躺倒/朝向不对”，建议在 `Nier2BScene.objectModelMatrix` 里叠加一个 import 旋转矩阵统一修正（这样 mesh 与 skeleton 会一起转，不会错位）。

## 具体交付物

- **新增**：`GameEngine_Ver_1/Gltf/GltfMeshLoader.swift`
- **更新**：`GameEngine_Ver_1/Rendering/Renderer.swift`（实现 `.glb` mesh 分支）

## Test plan

- 运行 `Nier2BScene`：确认不再出现 fallback cube（或仅在解析失败时才出现）。
- 打开/关闭 `debugDrawSkeleton`：确认 skeleton 线条可见且与模型相对位置合理。
- 控制台：无 glTF 解析错误日志；若有，日志应指出缺失字段（比如无 BIN chunk / 缺 POSITION）。

