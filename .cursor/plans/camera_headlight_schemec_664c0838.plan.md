---
name: camera_headlight_schemeC
overview: 按方案 C 系统性加入 LightingSystem：支持多灯（方向光/点光），并实现“相机头灯”作为 camera-attached light，通过统一的 lighting rig -> GPU light buffer 管线喂给 Metal shader。
todos:
  - id: lighting-core
    content: 新增 `RenderLightingRig`/`RenderLight`/`HeadlightConfig` 与 GPU struct（kMaxLights=8），并提供 view-space 解析函数
    status: pending
  - id: shader-multi-light
    content: 更新 `Shaders.metal`：加入 `LightGPU`/`LightingUniforms`，`vertex_lit` 输出 `posVS`，`fragment_lit` 循环多灯（directional+point）
    status: pending
  - id: renderer-wire-lighting
    content: 更新 `Renderer.drawFrame` 签名与绑定逻辑：移除硬编码光源，改为消费 lighting rig 并上传 lighting uniforms
    status: pending
  - id: scene-runtime-plumb
    content: 让 `CubeDemoScene`/`Nier2BScene` 提供 `renderLighting`，并在 `EngineRuntime.tickRenderFrame()` 透传到 renderer
    status: pending
  - id: commit-record
    content: 新增一份 `commit_records/<timestamp>_headlight_schemeC_lighting_system.md`，用 before/after 代码块记录实现
    status: pending
isProject: false
---

# 方案C：LightingSystem + 相机头灯（多灯/Buffer）

## 目标

- **系统性引入光照模块**：像你现在的 `RenderCamera` 一样，新增一套可复用的“渲染光照输入”。
- **实现相机头灯**：光源随相机移动/旋转（默认实现为 *point headlight*，位置在 view space 原点）。
- **支持多灯**：最小可用集先支持 **Directional + Point**（后续可扩展 Spot）。
- **保持现有行为**：XYZ 轴与 X/Y/Z 标签继续 **Unlit**；主 Mesh 继续支持 `MeshShadingMode`，Lit 模式下才吃光照。

## 当前代码入口（将被改造）

- 渲染调用链目前只传相机与模型矩阵：
  - `EngineRuntime.tickRenderFrame()` 调 `renderer.drawFrame(camera:modelMatrix:)`（`[GameEngine_Ver_1/Runtime/EngineRuntime.swift](/Users/shaun/Library/Mobile%20Documents/com~apple~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/Runtime/EngineRuntime.swift)`）
  - `Renderer.drawFrame(...)` 内部硬编码了一盏方向光（`[GameEngine_Ver_1/Rendering/Renderer.swift](/Users/shaun/Library/Mobile%20Documents/com~apple~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/Rendering/Renderer.swift)`）

## 方案C的核心设计（不“塞”代码，而是建立稳定的输入管线）

### 1) 新增 CPU 侧 Lighting Rig（Scene 拥有）

新增一个渲染输入类型（建议新文件）：

- `[GameEngine_Ver_1/Rendering/LightingSystem.swift](/Users/shaun/Library/Mobile%20Documents/com~apple~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/Rendering/LightingSystem.swift)`（或新建 `Lighting/` 目录也可；此工程使用 file-system synchronized group，新增文件会自动进 target）

内容包括：

- `RenderLightingRig`：
  - `ambientIntensity: Float`
  - `lights: [RenderLight]`（世界空间定义）
  - `headlight: HeadlightConfig?`（相机绑定灯）
- `RenderLight`（先做两种）：
  - `.directional(directionWorld:, color:, intensity:)`
  - `.point(positionWorld:, color:, intensity:, range:)`
- `HeadlightConfig`（默认落地 point headlight）：
  - `.point(color:, intensity:, range:)`（在 view space 解析时位置恒为 (0,0,0)）
  - 可选：`.directional(...)`（在 view space 解析时方向恒为 (0,0,±1)）

### 2) LightingSystem：把 rig 解析成 GPU 用的 view-space Light Buffer

- 由 `LightingSystem.resolve(rig:viewMatrix:)` 产生 `LightingUniformsGPU`：
  - 固定 `kMaxLights = 8`（超出截断）
  - 每个 light 被转换到 **view space**：
    - directional：`dirVS = normalize(viewMatrix * float4(dirWorld, 0)).xyz`
    - point：`posVS = (viewMatrix * float4(posWorld, 1)).xyz`
    - headlight point：`posVS = (0,0,0)`（无需算相机世界位置）

### 3) Shader：从单灯变为多灯

改造 `[GameEngine_Ver_1/Rendering/Shaders.metal](/Users/shaun/Library/Mobile%20Documents/com~apple~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/Rendering/Shaders.metal)`：

- 新增 `LightGPU` + `LightingUniforms`（包含 `lightCount`、`ambient`、`lights[kMaxLights]`）
- `vertex_lit` 需要输出 `posVS`（point light 必需）：
  - 因此 `MeshUniformsLit` 增加 `modelView`（或直接传 `viewModel`）
- `fragment_lit`：
  - 先加 `albedo * ambient`
  - 循环 `i < lightCount`，按 `type` 计算：
    - directional：`L = normalize(dirVS)`
    - point：`L = normalize(posVS_light - posVS)`，并做简单衰减（用 `range`）
  - 累加 `albedo * lightColor * intensity * max(dot(N,L),0) * attenuation`

### 4) Renderer：只“消费” lighting，不再硬编码光

改造 `[GameEngine_Ver_1/Rendering/Renderer.swift](/Users/shaun/Library/Mobile%20Documents/com~apple~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/Rendering/Renderer.swift)`：

- `drawFrame` 签名改为：
  - `drawFrame(camera: RenderCamera, lighting: RenderLightingRig, modelMatrix: simd_float4x4)`
- 在 `litLambert` 分支：
  - 调 `LightingSystem.resolve(...)` 得到 `LightingUniformsGPU`
  - 把 lighting uniforms 绑定到 fragment（建议 buffer index=2）
  - 把 mesh uniforms（含 `mvp`、`modelView`、`normalMatrix`）绑定到 vertex（buffer index=1）
- XYZ 轴/标签继续走 `pipelineUnlit`（不读取 lighting buffer）

### 5) Scene / Runtime：由 Scene 提供 lighting（系统性入口）

改造：

- `[GameEngine_Ver_1/Runtime/Nier2BScene.swift](/Users/shaun/Library/Mobile%20Documents/com~apple~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/Runtime/Nier2BScene.swift)`
- `[GameEngine_Ver_1/Runtime/CubeDemoScene.swift](/Users/shaun/Library/Mobile%20Documents/com~apple~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/Runtime/CubeDemoScene.swift)`

新增：

- `var renderLighting: RenderLightingRig { ... }`（默认启用 `headlight: .point(...)`）

改造 `EngineRuntime.tickRenderFrame()`：

- 把 `demoScene.renderLighting` 透传给 renderer。

## 数据流（示意）

```mermaid
flowchart TD
  Scene[Scene(CubeDemoScene_or_Nier2BScene)] -->|renderCamera_renderLighting_modelMatrix| Runtime[EngineRuntime]
  Runtime -->|drawFrame(camera,lighting,model)| Renderer[Renderer]
  Renderer -->|MeshUniformsLit| VS[vertex_lit]
  Renderer -->|LightingUniforms| FS[fragment_lit]
  Renderer -->|Unlit_mvp_only| Axes[axes_labels_unlit]
```



## 风险与约束（提前规避）

- **结构体对齐**：Swift 的 `LightGPU`/`LightingUniformsGPU` 必须用 `UInt32` + `SIMD4<Float>` 等 16B 对齐字段，确保与 MSL 一致。
- **Metal buffer index 规划**：保持目前约定：vertex(0)=vertexBuffer，vertex(1)=mesh uniforms；fragment(2)=lighting uniforms（避免与 unlit 的 `Uniforms` 混用）。
- **先不做 specular**：仍是 Lambert + ambient，保证改动收敛；后续可在同一套 light buffer 上扩展 Blinn-Phong。

## 交付物

- 新的 lighting rig + lighting system（CPU->GPU 解析）
- shader 支持多灯（directional/point）
- camera headlight（默认点光）
- 保持 axes/labels unlit
- 完成后补一份 `commit_records/<timestamp>_headlight_schemeC_lighting_system.md`

