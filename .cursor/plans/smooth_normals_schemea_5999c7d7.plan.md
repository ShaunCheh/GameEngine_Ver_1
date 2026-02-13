---
name: smooth_normals_schemeA
overview: 为 STL 模型生成平滑顶点法线（可选 crease angle），把当前的 flat shading（三角面明暗跳变）升级为 smooth shading；不改渲染管线，只改 mesh 导入阶段写入的 Vertex normal。
todos:
  - id: stl-smooth-normals
    content: 在 `Renderer.parseBinaryStlToFaceColoredMesh` 归一化后增加 smooth normals（quantize key + crease clustering）并写回 `VertexPCN.normal`
    status: pending
  - id: optional-orientation-fix
    content: （可选）用 STL 提供的 normal 对齐几何法线方向，减少法线抵消风险
    status: pending
  - id: record-commit
    content: 新增 `commit_records/<timestamp>_smooth_normals_schemeA_stl.md` 记录 flat→smooth 的实现与参数说明
    status: pending
isProject: false
---

# 方案A：生成平滑顶点法线（Smooth Normals）让表面更光滑

## 背景与根因（你现在看到“三角形一块块”的原因）

- 目前 `nier_2b.stl` 的每个三角形都给 3 个顶点写入同一条法线（flat shading），导致光照在三角形内部是常量、跨三角形跳变。
- 位置：`[GameEngine_Ver_1/Rendering/Renderer.swift](/Users/shaun/Library/Mobile%20Documents/com~apple~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/Rendering/Renderer.swift)` → `parseBinaryStlToFaceColoredMesh(...)`（每 tri append 3 个顶点，normal = `nn`）。

## 目标

- **对 STL 生成 smooth vertex normals**：在共享顶点处对相邻三角形面法线做加权平均，让明暗连续。
- **保留硬边（可选）**：引入 **crease angle 阈值**（默认 60°），避免把 90° 等锐边也“抹平”。
- **保持现有渲染结构**：不改 `VertexPCN`、不改 lit shader；只改变导入阶段写入的 `VertexPCN.normal`。

## 设计（系统性落点）

- 只改 STL 导入函数 `Renderer.parseBinaryStlToFaceColoredMesh(...)`，在“归一化/缩放到目标尺寸”之后新增一段 **smooth normals 后处理**：
  - 输入：最终的顶点 positions（已 centered & uniform scale）
  - 输出：覆盖写回 `vertices[i].normal`

### 关键参数（默认值，可后续调）

- **positionQuantizeEps**：把 position 量化成 key（避免 float 误差导致的“本应共享却不共享”）。默认 `1e-4`（在 normalizeToMaxExtent=2.0 的坐标范围内足够稳）。
- **creaseAngleDeg**：默认 `60`。
  - `60°`：保留多数锐边（例如 90°），同时平滑曲面
  - `180°`：完全平滑（不保留硬边）

## 实施步骤

1. **在 STL 解析末尾增加 smooth normals 后处理**（同文件内实现 helper，避免到处塞代码）
  - 文件：`[GameEngine_Ver_1/Rendering/Renderer.swift](/Users/shaun/Library/Mobile%20Documents/com~apple~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/Rendering/Renderer.swift)`
  - 位置：`parseBinaryStlToFaceColoredMesh(...)` 在归一化之后、`return` 之前
  - 做法：
    - 计算每个三角形的几何面法线（用 `cross(p1-p0, p2-p0)`，用未归一化向量作为面积权重）
    - 为每个顶点计算 quantized key（`(round(x/eps), round(y/eps), round(z/eps))`）
    - 对同 key 的所有“顶点使用次数”（因为 STL 目前是三角形汤）按 creaseAngle 聚类：
      - 若 `dot(faceN_unit, cluster.repN_unit) >= cos(crease)` → 同簇累加
      - 否则新建簇
    - 每簇的 `sumNormal` 归一化后写回簇内的所有顶点 `normal`
2. **保证法线方向一致（可选增强）**
  - 若 STL 文件提供 normal，且与几何法线方向相反，使用其符号去 flip 几何法线，避免平均时相互抵消。
3. **保持 OBJ / Cube 行为不变**
  - 本次只处理 STL 路径，避免影响 cube 的“纯色面 + 硬边”展示。
4. **验证**
  - 运行默认 `nier_2b.stl` 场景：表面明暗应连续，三角面边界不再那么明显。
  - 如发现硬边被抹平：降低 `creaseAngleDeg`（例如 45°）。
  - 如发现仍然偏“碎”：提高 `creaseAngleDeg`（例如 80°）或减小 `positionQuantizeEps`。
5. **记录**
  - 新增 `commit_records/<timestamp>_smooth_normals_schemeA_stl.md`，记录：
    - flat → smooth 的 before/after 代码片段
    - 参数（eps/crease）的默认值与调参说明

## 影响面

- 只影响 **Lit 模式**下的观感（因为 unlit 不用 normal）。
- 对性能影响仅发生在加载 STL 时（一次性计算），不增加每帧成本。

