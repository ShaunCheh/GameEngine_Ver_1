20260217_114053_restore_grid_depth_occlusion

## Summary

- **恢复网格被模型遮挡**：将世界 XY 网格从“debug overlay（depth compare = `.always`）”改回“正常深度测试（`.lessEqual`）”，使网格在模型后方的部分不再被绘制出来（不再穿模）。
- **保留动态线条 ring-buffer 修复**：仅调整网格 pass 的 depth state（不会影响之前修复的线条顶点覆盖问题）。

---

## 1) 问题定位：网格之所以“被挡住的部分也画出来”，是因为使用了 overlay 深度状态

在上一轮排查“网格是否被覆盖/遮挡”时，我们临时引入了一个用于验证的 depth state：

- `compare = .always`（永远通过）
- `writeEnabled = false`（不写 depth）

这会让网格线段永远画在最上层，因此必然出现“模型挡住的网格也显示”的现象。

---

## 2) Renderer：把网格从 overlay 改回正常深度测试

### 2.1 字段：`depthStateGridOverlay` → `depthStateGrid`

#### Before（overlay：永远通过）

```swift
// Path: GameEngine_Ver_1/Rendering/Renderer.swift
// Type: Renderer
// Purpose (before): debug overlay 深度状态，用于排查“是否被覆盖/遮挡”。
private let depthStateLines: MTLDepthStencilState
/// Debug overlay depth state: always pass, no depth writes.
/// Used to test whether the world grid is being overwritten/occluded.
private let depthStateGridOverlay: MTLDepthStencilState
```

#### After（grid：开启深度测试，不写 depth）

```swift
// Path: GameEngine_Ver_1/Rendering/Renderer.swift
// Type: Renderer
// Purpose (after): 世界网格使用正常深度测试，确保被 mesh 遮挡。
private let depthStateLines: MTLDepthStencilState
/// World grid depth state: depth test enabled, no depth writes.
/// This ensures the grid is occluded by the mesh where appropriate.
private let depthStateGrid: MTLDepthStencilState
```

### 2.2 初始化：`.always` → `.lessEqual`

#### Before（overlay：`.always`）

```swift
// Path: GameEngine_Ver_1/Rendering/Renderer.swift
// Function: init(mtkView:viewports:)
// Purpose (before): 网格 overlay 禁用深度测试（永远通过），因此会穿模。
self.depthStateLines = Self.makeDepthState(device: device, compare: .lessEqual, writeEnabled: false)
// Grid overlay: disable depth testing so it can't be occluded by later draws.
self.depthStateGridOverlay = Self.makeDepthState(device: device, compare: .always, writeEnabled: false)
```

#### After（grid：`.lessEqual`）

```swift
// Path: GameEngine_Ver_1/Rendering/Renderer.swift
// Function: init(mtkView:viewports:)
// Purpose (after): 网格启用深度测试（lessEqual），但不写深度，保证与其它线段兼容。
self.depthStateLines = Self.makeDepthState(device: device, compare: .lessEqual, writeEnabled: false)
// Grid: keep depth testing, but do not write depth.
self.depthStateGrid = Self.makeDepthState(device: device, compare: .lessEqual, writeEnabled: false)
```

### 2.3 绘制 pass：`setDepthStencilState(depthStateGridOverlay)` → `depthStateGrid`

#### Before（overlay：永远画在最上层）

```swift
// Path: GameEngine_Ver_1/Rendering/Renderer.swift
// Function: drawFrame(camera:lighting:items:)
// Purpose (before):
// - triangles 先画\n
// - 网格用 depth compare = ALWAYS 画 overlay（用于排查遮挡问题）
enc.setRenderPipelineState(pipelineUnlit)
enc.setDepthStencilState(depthStateGridOverlay)
enc.drawPrimitives(type: .line, vertexStart: 0, vertexCount: vc)
```

#### After（正常深度测试：mesh 会遮挡网格）

```swift
// Path: GameEngine_Ver_1/Rendering/Renderer.swift
// Function: drawFrame(camera:lighting:items:)
// Purpose (after): triangles 先写 depth；网格用 lessEqual 测试，因此模型会正确遮挡网格。
enc.setRenderPipelineState(pipelineUnlit)
enc.setDepthStencilState(depthStateGrid)
enc.drawPrimitives(type: .line, vertexStart: 0, vertexCount: vc)
```

---

## Files changed

- **Updated**: `GameEngine_Ver_1/Rendering/Renderer.swift`
- **Added**: `commit_records/20260217_114053_restore_grid_depth_occlusion.md`

---

## Test plan（手工验证）

1. 运行 `Nier2BScene`。\n
2. 观察画面：模型遮挡处的网格线应不可见（不再穿模）。\n
3. 控制台日志：应出现类似 `grid depthTest: ...` 的输出（仅用于确认网格 pass 仍然执行）。\n
