20260213_164304_camera_lens_module_B

## 目的

按“方案 B”把 **投影（FOV / near / far）从 `Renderer` 中抽离**，归属到 Camera/Lens 模块：

- `Renderer` 只负责绘制（消费 `viewMatrix` + `lens` 来计算投影）
- Camera 模块负责“相机视图（view）+ 镜头参数（lens）”

## 修改文件清单

- 新增：`GameEngine_Ver_1/Camera/PerspectiveLens.swift`
- 修改：`GameEngine_Ver_1/Rendering/Renderer.swift`
- 修改：`GameEngine_Ver_1/Runtime/CubeDemoScene.swift`
- 修改：`GameEngine_Ver_1/Runtime/EngineRuntime.swift`

---

## 1) 新增 Lens/RenderCamera（Camera 模块）

### 修改前

无（文件不存在）。

### 修改后

```swift
// Path: GameEngine_Ver_1/Camera/PerspectiveLens.swift
// Types: PerspectiveLens / RenderCamera
// Purpose:
// - PerspectiveLens 负责根据 aspect 生成投影矩阵（内部复用 simd_float4x4.perspectiveRH_ZO）
// - RenderCamera 将 viewMatrix 与 lens 组合，作为 Renderer 的输入

import simd

struct PerspectiveLens: Equatable {
    var fovYRadians: Float
    var nearZ: Float
    var farZ: Float

    init(
        fovYRadians: Float = (60.0 * .pi) / 180.0,
        nearZ: Float = 0.1,
        farZ: Float = 100.0
    ) { /* ... */ }

    func projectionMatrix(aspect: Float) -> simd_float4x4 {
        simd_float4x4.perspectiveRH_ZO(
            fovyRadians: fovYRadians,
            aspect: aspect,
            nearZ: nearZ,
            farZ: farZ
        )
    }
}

struct RenderCamera: Equatable {
    var viewMatrix: simd_float4x4
    var lens: PerspectiveLens

    func projectionMatrix(aspect: Float) -> simd_float4x4 { lens.projectionMatrix(aspect: aspect) }
    func viewProjectionMatrix(aspect: Float) -> simd_float4x4 { projectionMatrix(aspect: aspect) * viewMatrix }
}
```

---

## 2) `CubeDemoScene`：持有 lens 并导出 RenderCamera

### 修改前

```swift
// Path: GameEngine_Ver_1/Runtime/CubeDemoScene.swift
// Type: CubeDemoScene
// Purpose (before): Scene 只产出 viewMatrix/modelMatrix；没有 lens/renderCamera 概念。

private let camera = OrbitCamera(target: SIMD3<Float>(0, 0, 0), distance: 3.0)

private func updateViewMatrix() {
    frameState.viewMatrix = camera.viewMatrix
    frameState.modelMatrix = matrix_identity_float4x4
}
```

### 修改后

```swift
// Path: GameEngine_Ver_1/Runtime/CubeDemoScene.swift
// Type: CubeDemoScene
// Purpose (after):
// - Scene 内持有一个默认 PerspectiveLens（FOV/near/far）
// - 对外提供 renderCamera（viewMatrix + lens）给 Renderer 使用

private let camera = OrbitCamera(target: SIMD3<Float>(0, 0, 0), distance: 3.0)
private let lens = PerspectiveLens()

private func updateViewMatrix() {
    frameState.viewMatrix = camera.viewMatrix
    frameState.modelMatrix = matrix_identity_float4x4
}

var renderCamera: RenderCamera {
    RenderCamera(viewMatrix: frameState.viewMatrix, lens: lens)
}
```

---

## 3) `EngineRuntime`：渲染调用改为传 RenderCamera

### 修改前

```swift
// Path: GameEngine_Ver_1/Runtime/EngineRuntime.swift
// Function: EngineRuntime.tickRenderFrame()
// Purpose (before): Renderer 直接接收 viewMatrix/modelMatrix。

func tickRenderFrame() {
    events.drain()
    presentation.flushControlCommands()
    demoScene.update(input: input.current)
    renderer.drawFrame(viewMatrix: demoScene.frameState.viewMatrix,
                       modelMatrix: demoScene.frameState.modelMatrix)
}
```

### 修改后

```swift
// Path: GameEngine_Ver_1/Runtime/EngineRuntime.swift
// Function: EngineRuntime.tickRenderFrame()
// Purpose (after): Renderer 接收 RenderCamera（view + lens），modelMatrix 仍由 scene 输出。

func tickRenderFrame() {
    events.drain()
    presentation.flushControlCommands()
    demoScene.update(input: input.current)
    renderer.drawFrame(camera: demoScene.renderCamera,
                       modelMatrix: demoScene.frameState.modelMatrix)
}
```

---

## 4) `Renderer`：移除投影参数，改由 lens 生成 proj

### 修改前（Renderer 自己持有 FOV/near/far）

```swift
// Path: GameEngine_Ver_1/Rendering/Renderer.swift
// Type: Renderer
// Function: drawFrame(viewMatrix:modelMatrix:)
// Purpose (before):
// - Renderer 内部保存 fov/near/far
// - 在 viewport loop 里用 aspect 生成 proj

private let fovYRadians: Float = (60.0 * .pi) / 180.0
private let nearZ: Float = 0.1
private let farZ: Float = 100.0

func drawFrame(viewMatrix: simd_float4x4, modelMatrix: simd_float4x4) {
    let viewModel = viewMatrix * modelMatrix
    // ...
    for vp in layout.viewports {
        let aspect = Float(r.size.width / r.size.height)
        let proj = simd_float4x4.perspectiveRH_ZO(
            fovyRadians: fovYRadians,
            aspect: aspect,
            nearZ: nearZ,
            farZ: farZ
        )
        var uniforms = Uniforms(mvp: proj * viewModel)
        // ...
    }
}
```

### 修改后（Renderer 只消费 RenderCamera）

```swift
// Path: GameEngine_Ver_1/Rendering/Renderer.swift
// Type: Renderer
// Function: drawFrame(camera:modelMatrix:)
// Purpose (after):
// - 删除 Renderer 内部的 fov/near/far
// - per-viewport 仍计算 aspect，但投影矩阵由 camera.lens 生成

func drawFrame(camera: RenderCamera, modelMatrix: simd_float4x4) {
    let viewModel = camera.viewMatrix * modelMatrix
    // ...
    for vp in layout.viewports {
        let aspect = Float(r.size.width / r.size.height)
        let proj = camera.projectionMatrix(aspect: aspect)
        var uniforms = Uniforms(mvp: proj * viewModel)
        // ...
    }
}
```

---

## 结果 / 收益

- `Renderer` 变成纯绘制模块：**不再决定镜头参数**，只根据 `RenderCamera` 计算 per-viewport 的投影。
- 未来扩展更直接：\n
  - 多 viewport 不同镜头：每个 viewport 传不同 `RenderCamera.lens`（Renderer 无需改动）\n
  - 正交投影：新增 `OrthographicLens`（同样提供 `projectionMatrix(aspect:)`）即可替换\n

