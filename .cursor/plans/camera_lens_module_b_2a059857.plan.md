---
name: camera_lens_module_B
overview: Move projection (FOV/near/far) out of Renderer into a camera/lens module, so Renderer only consumes view+projection from camera state (方案B).
todos:
  - id: add-lens-types
    content: 新增 `GameEngine_Ver_1/Camera/PerspectiveLens.swift`，实现 `PerspectiveLens` 与 `RenderCamera`（封装 projectionMatrix/viewProjectionMatrix）
    status: pending
  - id: wire-scene-camera
    content: 在 `CubeDemoScene` 中持有 lens，并提供 `RenderCamera`（或等价输出）
    status: pending
  - id: update-renderer-signature
    content: 更新 `Renderer.drawFrame`：移除 fov/near/far，改为从 `RenderCamera.lens` 获取 proj 并计算 MVP
    status: pending
  - id: update-runtime-callsite
    content: 更新 `EngineRuntime.tickRenderFrame()` 调用，把 camera/lens 传给 renderer，确保编译与运行一致
    status: pending
isProject: false
---

# 方案B：把 Lens/Projection 抽到 Camera 模块

## 目标

- **Renderer 不再持有投影参数**（`fovYRadians/nearZ/farZ`），只负责绘制。
- **Camera 模块负责 view + projection**：投影矩阵由 Lens 根据 viewport 的 aspect 生成。

## 现状（关键耦合点）

- `[GameEngine_Ver_1/Rendering/Renderer.swift](GameEngine_Ver_1/Rendering/Renderer.swift)`：当前在 `Renderer` 内部保存并使用投影参数（FOV/near/far），每个 viewport 里计算：
  - `proj = simd_float4x4.perspectiveRH_ZO(...)`
  - `mvp = proj * viewMatrix * modelMatrix`
- `[GameEngine_Ver_1/Runtime/CubeDemoScene.swift](GameEngine_Ver_1/Runtime/CubeDemoScene.swift)` / `[GameEngine_Ver_1/Runtime/OrbitCamera.swift](GameEngine_Ver_1/Runtime/OrbitCamera.swift)`：已经能产出稳定的 `viewMatrix`。
- `[GameEngine_Ver_1/SimdMath.swift](GameEngine_Ver_1/SimdMath.swift)`：已有 `simd_float4x4.perspectiveRH_ZO(...)`，可以作为 Lens 的实现基础。

## 设计（新增类型）

- `**PerspectiveLens`（新文件）**
  - 字段：`fovYRadians`, `nearZ`, `farZ`
  - 方法：`projectionMatrix(aspect:) -> simd_float4x4`（内部调用 `simd_float4x4.perspectiveRH_ZO`）
- `**RenderCamera`（新文件或同文件）**
  - 字段：`viewMatrix: simd_float4x4`, `lens: PerspectiveLens`
  - 方法：`projectionMatrix(aspect:)` / `viewProjectionMatrix(aspect:)`

> 约束：Renderer 仍然负责 viewport loop（因为它掌握 viewport rect 与 aspect）；但 Renderer 只“调用 lens 取投影”，不再拥有投影参数。

## 改动点（按文件）

- `[GameEngine_Ver_1/Camera/PerspectiveLens.swift](GameEngine_Ver_1/Camera/PerspectiveLens.swift)`（新增）
  - 添加 `PerspectiveLens` 与 `RenderCamera`。
- `[GameEngine_Ver_1/Runtime/CubeDemoScene.swift](GameEngine_Ver_1/Runtime/CubeDemoScene.swift)`
  - 增加一个 lens 实例（例如默认 `fovY=60°`, `near=0.1`, `far=100`），并提供 `renderCamera`（或把 lens 暴露给 runtime）。
- `[GameEngine_Ver_1/Runtime/EngineRuntime.swift](GameEngine_Ver_1/Runtime/EngineRuntime.swift)`
  - 调整渲染调用：把 `RenderCamera`（或 `lens`）一起传给 renderer。
- `[GameEngine_Ver_1/Rendering/Renderer.swift](GameEngine_Ver_1/Rendering/Renderer.swift)`
  - **删除** `fovYRadians/nearZ/farZ`。
  - 修改 `drawFrame(...)` 签名，改为接收 `RenderCamera`（或 `PerspectiveLens`）。
  - 在 viewport loop 内：
    - `aspect = width/height`
    - `proj = camera.lens.projectionMatrix(aspect:)`
    - `mvp = proj * camera.viewMatrix * modelMatrix`

## 校验点

- 编译通过（接口变更的调用点只有 `EngineRuntime.tickRenderFrame()` 这一处）。
- 运行行为应与当前一致（只是在代码归属/依赖方向上更合理）。

## 后续可扩展（不在本次必做）

- 增加 `OrthographicLens`（同接口），Renderer 无需改动。
- 每 viewport 使用不同 lens/camera（为 split-screen 或 editor 多视图做准备）。

