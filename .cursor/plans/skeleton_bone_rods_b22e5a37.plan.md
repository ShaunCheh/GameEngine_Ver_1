---
name: Skeleton Bone Rods
overview: 把“角色骨架”从 Metal 线段改为真正的 3D 骨棒（圆柱/胶囊风格），并保留线段模式作为可切换的 debug 渲染样式。
todos:
  - id: add-skeleton-style-model
    content: 在 `RenderableComponent`/`RenderItem` 增加 `debugSkeletonStyle`（默认 lines）与可选 depthMode，并在 `RenderGatherSystem` 透传
    status: pending
  - id: renderer-rods-geometry
    content: 在 `Renderer` 实现 3D 骨棒（三角形）几何生成，并在 draw 阶段按 style 选择 line vs rods 绘制
    status: pending
  - id: skeleton-viewer-default-and-toggles
    content: 让 `Nier2BSkeletonViewerScene` 默认启用 rods3D，并在 debug menu 增加“线段/骨棒”（以及可选 overlay/depthTest）切换
    status: pending
  - id: compile-and-verify
    content: 修正受影响的初始化点、通过编译；运行进入 Skeleton Viewer 验证效果与切换
    status: pending
isProject: false
---

## 目标效果

- **骨架显示为 3D 骨棒**：每根父子关节连线渲染为“有体积”的骨棒（默认用带端盖的圆柱近似胶囊）。
- **不破坏现有行为**：其他场景当前的骨架线段仍可保持（默认样式仍是 lines），只有显式开启骨棒样式的 Renderable 才画骨棒。
- **可在菜单里切换（Skeleton Viewer）**：在 `Nier2BSkeletonViewerScene` 的 debug menu 里增加开关，能在“线段/骨棒”之间切换（必要时再加 overlay/depthTest 切换）。

## 设计落点（根因）

- 线段（`.line`）无法表达“粗/体积/端盖”等样式；根因解法是把骨架 debug 渲染抽象成 **style**，并让 renderer 在 style=rods 时走 **三角形几何**。

## 具体改动点

- 在渲染数据模型里引入骨架样式（保持默认兼容）
  - 更新 `GameEngine_Ver_1/Rendering/Renderer.swift` 的 `RenderItem`：保留 `debugDrawSkeleton`，新增 `debugSkeletonStyle`（默认 `.lines`），以及可选的 `debugSkeletonDepthMode`（默认 `.overlay`）。
  - 更新 `GameEngine_Ver_1/World/World.swift` 的 `RenderableComponent`：新增同名字段并提供默认值。
  - 更新 `GameEngine_Ver_1/Systems/RenderGatherSystem.swift`：把 `RenderableComponent` 的新字段透传到 `RenderItem`。
- 在 `Renderer` 中实现 3D 骨棒几何生成 + 绘制
  - 读取骨架数据：沿用现有 `getOrLoadSkeletonLines` + `makeSkeletonLineVertices` 的输入（`jointParents` + `jointPositionsModel`，以及可选 `jointMatricesModel` 做“当前姿态”对齐）。
  - 新增几何构建函数（放在 `Renderer.swift` 靠近 `makeSkeletonLineVertices`）：
    - 输入：`skeleton`、`jointMatricesModel?`、`radiusModel`、`sides`（如 8/10/12）。
    - 输出：`[VertexPCN]`（按三角形列表展开），每根 bone 生成“带端盖圆柱”的三角形。
    - 关键细节：
      - 对每条 parent→child：
        - 计算轴向 `axis = normalize(b-a)`；
        - 选一个不与 axis 平行的参考向量生成正交基（避免数值不稳定）；
        - 生成环形截面点（cos/sin）；
        - 拼侧面两三角 + 两端盖扇形三角；
        - `radius` 对短骨做 clamp（例如 `min(radius, len*0.4)`）避免“短骨半径>长度”的爆形。
      - 法线：侧面用环向法线，端盖用 ±axis（这样可用 `pipelineLit` 得到体积感）。
  - 绘制分支：在现有 skeleton 分支（`if item.debugDrawSkeleton, let skel = ...`）里改为 `switch item.debugSkeletonStyle`：
    - `.lines`：保留现有 `.line` 绘制。
    - `.rods3D(radiusModel:sides:)`：
      - 生成三角形顶点；
      - 用 `pipelineLit` 绘制（复用现有 `MeshUniformsLit` 计算与 lighting 绑定），深度状态根据 `debugSkeletonDepthMode` 选择 overlay 或 depthTest；
      - `enc.setCullMode(.none)` 防止端盖/绕序导致的偶发裁切，再恢复默认 `.back`。
- 让“角色骨架”场景默认启用骨棒
  - 更新 `GameEngine_Ver_1/Runtime/Scenes/Nier2BSkeletonViewerScene.swift`：创建 `RenderableComponent` 时设置 `debugSkeletonStyle = .rods3D(radiusModel: <默认值>, sides: <默认值>)`。
  - 在该场景的 `debugMenuSections()` 增加一个 `toggleBool`：
    - 开：`debugSkeletonStyle = .rods3D(...)`
    - 关：`debugSkeletonStyle = .lines`
  - （可选）再加一个 `toggleBool` 控制 `debugSkeletonDepthMode` 在 `.overlay` / `.depthTest` 之间切换。
- 兼容性检查
  - 更新所有 `RenderableComponent(...)` 的创建点（目前在 `Nier2BScene.swift`、`CubeDemoScene.swift`、`Nier2BSkeletonViewerScene.swift`）以通过编译，但保持默认行为不变（除 skeleton viewer）。

## 验证方式（实现后执行）

- 运行工程进入：`菜单 → 场景 → 角色骨架`，确认骨架为 3D 骨棒。
- 在该场景 debug menu 中切换“线段/骨棒”，观察切换即时生效。
- 观察旋转相机时骨棒有体积感（lit shading 正常），且不会出现某些骨棒消失/翻面的问题（cull none 生效）。

## 预期改动文件

- `GameEngine_Ver_1/Rendering/Renderer.swift`
- `GameEngine_Ver_1/World/World.swift`
- `GameEngine_Ver_1/Systems/RenderGatherSystem.swift`
- `GameEngine_Ver_1/Runtime/Scenes/Nier2BSkeletonViewerScene.swift`
- （可能）`GameEngine_Ver_1/Runtime/Nier2BScene.swift`、`GameEngine_Ver_1/Runtime/CubeDemoScene.swift`（仅因初始化参数/默认字段适配）

