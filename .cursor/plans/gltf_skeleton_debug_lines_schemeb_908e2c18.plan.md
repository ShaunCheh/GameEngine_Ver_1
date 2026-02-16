---
name: gltf_skeleton_debug_lines_schemeB
overview: 实现 glTF(.glb) 骨骼线条渲染（像 Blender 一样）：网格仍按现有 RenderItem 绘制；新增一个轻量 GLB skeleton 解析器（nodes/skins），把 joint 父子关系转换为线段顶点，复用 Renderer 现有的 line pass 绘制。通过 RenderItem 新增 `debugDrawSkeleton` 开关逐 item 控制。
todos:
  - id: add-glb-parser
    content: 新增 `GlbParser`：读取 bundle 中 .glb 并解析 JSON/BIN chunk。
    status: pending
  - id: add-gltf-skeleton-loader
    content: 新增 `GltfSkeletonLoader`：从 nodes/skins 生成 parents + jointPositionsModel 的 SkeletonLines。
    status: pending
  - id: extend-renderitem-flag
    content: 扩展 `RenderItem` 增加 `debugDrawSkeleton` 开关（默认 false）。
    status: pending
  - id: renderer-skeleton-cache-and-draw
    content: 在 `Renderer` 增加 skeletonCache + getOrLoadSkeleton + makeSkeletonLineVertices，并在 drawFrame 中绘制 skeleton lines。
    status: pending
  - id: add-render-meshresource-glb
    content: 扩展 `RenderMeshResource` 增加 `.glb(name:)`（并决定是否同步实现 glb mesh 加载以同屏展示）。
    status: pending
  - id: scene-smoke-test
    content: 在 `Nier2BScene`（或新 scene）里加一个 `.glb` item 并开启 debugDrawSkeleton 验证效果。
    status: pending
isProject: false
---

# glTF 骨骼线条（方案B）：GLB 解析 joints 并画线

## 目标

- 支持 `.glb`（单文件）里的 skeleton：读取 `nodes`/`skins`，得到 joint 层级与 joint 位置。
- 像 Blender 一样把骨骼画成线段（父关节 → 子关节）。
- 复用现有 `Renderer` 的 `.line` 渲染通道（`pipelineUnlit + depthStateLines`）。
- 通过 `RenderItem` 新增 `debugDrawSkeleton` 开关逐 item 控制（类似 `debugDrawAxes`）。

## 关键接线点（现有代码）

- `Renderer` 已能画线：world grid 与 debug axes 都走 `enc.drawPrimitives(type: .line, ...)`。
  - 文件：`[GameEngine_Ver_1/Rendering/Renderer.swift](GameEngine_Ver_1/Rendering/Renderer.swift)`
- `RenderItem` 目前只有 `debugDrawAxes`：需要扩展一个 `debugDrawSkeleton`。

## 实施方案（方案B：自解析 GLB skeleton）

### 1) 新增 GLB + skeleton 解析器（只做骨骼所需字段）

新增文件（建议放在 `GameEngine_Ver_1/Gltf/` 或根目录）：

- `GameEngine_Ver_1/Gltf/GlbParser.swift`
  - 读取 bundle 内 `name.glb`（沿用 Renderer 现有的 bundle 查找策略：root + `GameEngine_Ver_1/` 子目录）
  - 解析 GLB header + JSON chunk + BIN chunk
- `GameEngine_Ver_1/Gltf/GltfSkeletonLoader.swift`
  - `loadSkeleton(resourceName: String) -> Skeleton?`
  - JSON 只解析：
    - `nodes[]`: `matrix` 或 `translation/rotation/scale` + `children[]`
    - `skins[]`: `joints[]`（先支持第 0 个 skin）
  - 建 parent 数组（由 children 反推 parent）
  - 计算 joint 的 model-space 变换：`global = parentGlobal * local`
  - 导出 `jointPositionsModel: [SIMD3<Float>]` + `jointParents: [Int]`

Skeleton 数据结构（新增类型）：

- `struct SkeletonLines { var parents: [Int]; var jointPositionsModel: [SIMD3<Float>] }`

### 2) 扩展 `RenderItem` 加开关

修改 `[GameEngine_Ver_1/Rendering/Renderer.swift](GameEngine_Ver_1/Rendering/Renderer.swift)`：

- `RenderItem` 增加字段：`var debugDrawSkeleton: Bool`
- init 增加默认参数 `debugDrawSkeleton: Bool = false`

### 3) 在 Renderer 里缓存 skeleton，并绘制 skeleton lines

修改 `[GameEngine_Ver_1/Rendering/Renderer.swift](GameEngine_Ver_1/Rendering/Renderer.swift)`：

- 新增 `private var skeletonCache: [RenderMeshResource: SkeletonLines] = [:]`（CPU cache）
- 新增函数：
  - `private func getOrLoadSkeleton(_ res: RenderMeshResource) -> SkeletonLines?`
    - 仅对 `.glb(name:)` 生效；其它资源返回 nil
    - 调用 `GltfSkeletonLoader` 读取并缓存
- 新增函数：
  - `private static func makeSkeletonLineVertices(skel: SkeletonLines, color: SIMD3<Float>) -> [VertexPCN]`
    - 遍历 joint i：若 `parent>=0`，append 两个 `VertexPCN(position: parentPos/childPos, color: c, normal: n)`
- 在 `drawFrame` 的 per-item 渲染里，在 axes 之后加：
  - `if item.debugDrawSkeleton, let skel = getOrLoadSkeleton(item.mesh) {`
    - `let verts = makeSkeletonLineVertices(...)`
    - 用同一个 `mvp`（`proj * view * item.modelMatrix`）画 `.line`
  - `}`

### 4) 扩展 `RenderMeshResource` 支持 `.glb(name:)`

修改 `[GameEngine_Ver_1/Rendering/Renderer.swift](GameEngine_Ver_1/Rendering/Renderer.swift)`：

- `enum RenderMeshResource` 增加：`case glb(name: String)`
- mesh 加载分支：
  - **第一阶段**可以先不实现 glb mesh（三角面）加载，只要骨骼线能画；或
  - 同步加一个最小 `makeGlbMesh`（可用 Model I/O/MTKMesh）让 mesh 与骨骼同屏（推荐）

### 5) 场景侧验证

- 在 `Nier2BScene.renderItems` 里新增/改一个 item：
  - `mesh: .glb(name: "xxx")`
  - `debugDrawSkeleton: true`
  - 保持 `debugDrawAxes` 选开，便于对齐

## 风险与对齐策略

- glTF 坐标系与引擎 world 坐标系可能不同，但我们画的是 **model-space skeleton** 并乘 `item.modelMatrix`，会与同一资源的 mesh 保持一致。
- 初期只支持单 skin（`skins[0]`）和关节节点位置（不做动画 pose）。

## 验收点

- 给定 `xxx.glb`（含 skin/joints），开启 `debugDrawSkeleton` 后可看到父子关节连线。
- 线条随 `modelMatrix` 平移/旋转/缩放同步。
- 不影响现有 STL/OBJ 渲染。

