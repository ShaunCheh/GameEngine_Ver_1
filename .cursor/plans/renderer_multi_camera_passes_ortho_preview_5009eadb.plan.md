---
name: renderer_multi_camera_passes_ortho_preview
overview: 扩展渲染契约从“单个 RenderCamera”升级为“每帧可选多个渲染 Pass（每个 Pass 自带 rect+camera+lens）”，并引入正交投影支持，用于在全屏菜单的某个栏目中实现模型三视图预览。
todos:
  - id: add-ortho-lens
    content: 新增 OrthographicLens + orthographicRH_ZO 投影矩阵；RenderCamera 支持 CameraLens(enum) 透视/正交
    status: pending
  - id: add-renderpass
    content: 扩展 RenderFrame：新增 RenderPass/extraPasses 字段，保持旧初始化方式兼容
    status: pending
  - id: renderer-multipass
    content: Renderer 支持绘制 extraPasses（每Pass自带 camera/rect），并把 lighting uniforms 改为按Pass更新
    status: pending
  - id: debugmenu-preview-section
    content: 在 Nier2BScene 增加“预览 / Preview”section/page 用于触发三视图预览模式
    status: pending
  - id: engine-runtime-preview-wiring
    content: EngineRuntime 根据 debugMenuState.path 构建三视图 RenderPass（正交前/侧/俯视），菜单预览模式下主场景 items 置空、UI 使用左侧面板布局
    status: pending
  - id: typecheck
    content: swiftc typecheck 验证通过
    status: pending
isProject: false
---

# Renderer 多相机 Pass + 正交三视图预览

## 目标

- **Renderer** 支持在同一帧内渲染多个子区域（rectPxTopLeft），且 **每个子区域可以有不同的 `RenderCamera`**（从而实现三视图/画中画/菜单内预览）。
- **RenderCamera** 支持 **透视 + 正交** 两种 lens（你选择了“严格三视图”）。
- 在 **Debug 菜单**中新加一个“模型预览 / 三视图”栏目作为落地示例：菜单打开时不渲染主 3D 场景，只渲染三视图预览窗口 + UI。

## 现状约束（为什么必须扩展）

- `RenderFrame` 只有一个 `camera`，`Renderer.drawFrame(...)` 也只接收一个 `RenderCamera`，`[GameEngine_Ver_1/Rendering/RenderFrame.swift](GameEngine_Ver_1/Rendering/RenderFrame.swift)`。
- `Renderer` 虽然遍历 `ViewportSystem.layout.viewports`，但所有 viewport 复用同一个 camera，因此无法实现“同一帧多相机”。
- `LightingSystem.writeGPUUniforms(...)` 依赖 `viewMatrix`（WORLD→VIEW），因此 **多相机必须按 Pass 重写 lighting uniforms**，`[GameEngine_Ver_1/Rendering/LightingSystem.swift](GameEngine_Ver_1/Rendering/LightingSystem.swift)`。

## 设计（最小但系统化）

- 在 renderer-facing 层新增 **RenderPass**：`rectPxTopLeft + camera + lighting + items + debugLineBatches`。
- `RenderFrame` 增加 `passes`（或 `extraPasses`）字段：
  - 兼容旧路径：仍保留 `RenderFrame(camera:lighting:items:...)` 作为“主 Pass”。
  - 新增字段用于菜单/预览等“附加 Pass”。
- `Renderer.drawFrame`：
  - 把“绘制一个 viewport 的流程”抽成私有函数 `drawPass(...)`。
  - 先画主 Pass（仍按 `ViewportSystem.layout.viewports` 循环；**每个 viewport 都用主 Pass 的 camera**）。
  - 再画附加 Pass（每个 Pass 自带 rect + camera）。
  - UI overlay 保持最后绘制。
- 正交投影：
  - 新增 `OrthographicLens`（支持 `projectionMatrix(aspect:)`）。
  - 将 `RenderCamera.lens` 从单一 `PerspectiveLens` 升级为 `CameraLens` enum（`perspective/orthographic`），但保留 `init(viewMatrix:lens: PerspectiveLens)` 以避免改动大量 call sites。

## 需要改动/新增的文件

- **新增**：`GameEngine_Ver_1/Camera/OrthographicLens.swift`
  - `struct OrthographicLens { halfHeightWorld, nearZ, farZ, projectionMatrix(aspect:) }`
- **修改**：`GameEngine_Ver_1/SimdMath.swift`
  - 新增 `simd_float4x4.orthographicRH_ZO(...)`（匹配现有 RH + depth [0,1] 约定）。
- **修改**：`GameEngine_Ver_1/Camera/PerspectiveLens.swift`
  - 新增 `enum CameraLens { case perspective(PerspectiveLens), orthographic(OrthographicLens) }`
  - `RenderCamera.lens` 改为 `CameraLens`
  - 保留 `init(viewMatrix:lens: PerspectiveLens)` 以兼容现有 `Nier2BScene/CubeDemoScene`。
- **修改**：`GameEngine_Ver_1/Rendering/RenderFrame.swift`
  - 新增 `struct RenderPass`（renderer-facing）
  - `RenderFrame` 增加 `extraPasses: [RenderPass]`（默认空数组）
- **修改**：`GameEngine_Ver_1/Rendering/Renderer.swift`
  - 提取 `drawPass(rectPxTopLeft:camera:lighting:items:debugLineBatches:encoder:windowPxH:)`
  - 将 `LightingSystem.writeGPUUniforms(...)` 从“一次”改为“每个 Pass（或每个 camera）一次”。
  - 在绘制完主 viewport loop 后，追加绘制 `frame.extraPasses`。

## 菜单内三视图落地示例（接到你现有 DebugMenu）

- **修改**：`GameEngine_Ver_1/Runtime/Nier2BScene.swift`
  - 在 `debugMenuSections()` 里新增一个 section：
    - `id: "nier2b.preview"`, `title: "预览 / Preview"`
    - 节点包含一个 page 或直接是 action/toggle（先最小：进入该 section 就显示提示文字/返回/关闭）。
- **修改**：`GameEngine_Ver_1/Runtime/EngineRuntime.swift`
  - 当 `debugMenuState.isVisible == true` 且 `debugMenuState.path.first == "nier2b.preview"`：
    - **主场景不渲染**：构建 `RenderFrame(items: [])`（保持 camera/lens 仍可传，但 items 空）。
    - 构建 3 个 `RenderPass`（前/侧/俯视）：
      - `rectPxTopLeft`: 在窗口右侧区域排成 3 个矩形（预留左侧给菜单 UI），rect 使用 top-left 坐标系。
      - `camera`: `RenderCamera(viewMatrix: lookAtRH(...), lens: .orthographic(...))`
      - `items`: 使用 `demoScene.renderItems`（或仅角色实体的 item，后续可优化）
      - `debugLineBatches`: 先置空，避免网格/调试线污染预览
    - UI：该 preview 模式下不调用 `ui.dimBackground()`（避免把预览窗口整体压暗），菜单 panel 改为左侧窄面板。

## 验证

- `swiftc -typecheck -sdk "$(xcrun --sdk macosx --show-sdk-path)" GameEngine_Ver_1/**/*.swift` 确保类型检查通过。
- 手工运行确认：进入“预览 / Preview”栏目时，出现 3 个不同方向的正交视图；退出该栏目回到普通菜单时行为不变。

```mermaid
flowchart TD
  engineRuntime["EngineRuntime.tickRenderFrame()<br/>决定: 主场景/菜单预览"] --> renderFrame["RenderFrame<br/>camera+items+extraPasses"]
  renderFrame --> renderer["Renderer.drawFrame()"]
  renderer --> mainPass["主Pass<br/>for layout.viewports"]
  renderer --> extraPasses["附加Pass<br/>for frame.extraPasses"]
  renderer --> uiOverlay["UI overlay (最后绘制)"]
```



