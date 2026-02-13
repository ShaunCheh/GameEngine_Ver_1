---
name: lit_shading_mode_scheme2
overview: Implement a real lighting render mode (方案2) using vertex normals, while keeping the existing unlit vertex-color mode for axes/labels and optional mesh debug.
todos:
  - id: shaders-add-lit
    content: 更新 `Shaders.metal`：增加 normal attribute、UniformsLit、vertex_lit/fragment_lit（Lambert+ambient），保留现有 unlit 函数用于轴线
    status: pending
  - id: renderer-vertex-upgrade
    content: 更新 `Renderer.swift`：引入 VertexPCN，创建 unlit+lit 两个 pipeline，按 MeshShadingMode 绘制 mesh，轴线始终 unlit
    status: pending
  - id: mesh-loaders-normals
    content: 更新 OBJ/STL/cube mesh 构建：输出法线；STL albedo 改常量灰（去掉 normal 伪彩色）
    status: pending
  - id: runtime-default-lit
    content: 更新 `EngineRuntime` 创建 Renderer 时默认启用 `.litLambert`（至少对 nier_2b 默认场景）
    status: pending
isProject: false
---

# 方案2：基于法线的真实光照渲染模式

## 目标

- 为 mesh 增加 **真实光照（Lambert + ambient，可扩展 specular）** 渲染模式。
- **保留当前 unlit vertex-color** 管线用于 XYZ 轴/文字标注（避免轴被打光变暗/变色）。
- 让 STL / OBJ / procedural cube 都能提供 **normal** 并参与光照。

## 现状（关键代码点）

- 顶点目前只有 position+color：`VertexPC` 在 `[GameEngine_Ver_1/Rendering/Renderer.swift](GameEngine_Ver_1/Rendering/Renderer.swift)`。
- shader 直接输出顶点色：`fragment_main` 在 `[GameEngine_Ver_1/Rendering/Shaders.metal](GameEngine_Ver_1/Rendering/Shaders.metal)`。
- STL 当前“红绿蓝”来自导入器把 normal 做伪彩色塞进 `color`：`parseBinaryStlToFaceColoredMesh` 在 `[GameEngine_Ver_1/Rendering/Renderer.swift](GameEngine_Ver_1/Rendering/Renderer.swift)`。

## 设计

- 统一 mesh 顶点为 `VertexPCN { position, albedo(color), normal }`。
- 新增 **lit pipeline**：`vertex_lit` / `fragment_lit`（Lambert）。
- 保留 **unlit pipeline**：继续用 `vertex_main` / `fragment_main` 画轴线与字母（必要时也可用于 mesh 调试）。
- `Renderer` 增加 `MeshShadingMode`：
  - `.unlitVertexColor`
  - `.litLambert`
  默认对 `nier_2b.stl` 使用 `.litLambert`。

## 主要改动（按文件）

- `[GameEngine_Ver_1/Rendering/Shaders.metal](GameEngine_Ver_1/Rendering/Shaders.metal)`
  - 扩展 `VertexIn` 支持 `normal [[attribute(2)]]`。
  - 新增 `UniformsLit`（`mvp` + `normalMatrix` + `lightDirVS` + `ambient`）。
  - 新增 `vertex_lit` / `fragment_lit`：
    - vertex：输出 `normalVS`（用 `normalMatrix` 变换并 normalize）和 `albedo`。
    - fragment：`color = albedo * (ambient + max(dot(N,L),0))`。
- `[GameEngine_Ver_1/Rendering/Renderer.swift](GameEngine_Ver_1/Rendering/Renderer.swift)`
  - 将 `VertexPC` 替换为 `VertexPCN`（stride/offset：pos=0, color=16, normal=32, stride=48）。
  - 新增 `MeshShadingMode` 与 `meshShadingMode` 属性（构造参数）。
  - 初始化时创建 **两个 pipeline state**：unlit 与 lit（相同 color/depth 格式）。
  - `drawFrame(...)`：
    - 先按 `meshShadingMode` 绘制 mesh（lit 或 unlit）。
    - 再切换到 unlit pipeline 绘制 XYZ 轴/标注。
  - 更新 mesh 构建函数输出 `VertexPCN`：
    - `makeCubeMesh`: 为每个面填正确 normal。
    - `parseObjToFaceColoredMesh`: 读取/计算 normal，并写入顶点。
    - `parseBinaryStlToFaceColoredMesh`: 使用 STL normal（无效则用 cross 计算），**albedo 设常量灰**，不再用 normal 伪彩色。
- `[GameEngine_Ver_1/Runtime/EngineRuntime.swift](GameEngine_Ver_1/Runtime/EngineRuntime.swift)`
  - Renderer 初始化增加 `meshShadingMode: .litLambert`（至少对默认 `nier_2b.stl` 生效）。

## 校验点

- STL 模型不再出现“normal 伪彩色”红绿蓝块，而是灰色材质 + 方向光阴影明暗。
- XYZ 轴/字母仍保持原本 RGB 纯色（unlit）。
- OBJ/cube fallback 仍可正常绘制。

## 可选扩展（不在本次必做）

- 在 `fragment_lit` 中增加 Blinn-Phong specular（需要传 `posVS` 或固定 viewDir）。
- 通过输入（按键）切换 `MeshShadingMode`。

