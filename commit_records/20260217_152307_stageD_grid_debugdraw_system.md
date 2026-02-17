20260217_152307

## 变更目标（Stage D：网格系统化 / DebugDrawSystem）

把“世界 XY 网格”从 `Renderer` 内部的硬编码 pass 中移出，改为：

- World 存在 `GridComponent`（可配置：halfExtent/spacing/colors/depthMode/zOffset）。
- `DebugDrawSystem` 每帧从 World 组件生成 **renderer-facing** 的 `RenderLineBatch`（WORLD space）。
- `Renderer` 不再自己生成网格，只消费 `RenderFrame.debugLineBatches` 并绘制。

> 时间戳来自系统命令：`date +"%Y%m%d_%H%M%S"` → `20260217_152307`

## 文件变更清单

- **新增**
  - `GameEngine_Ver_1/Rendering/RenderLines.swift`
  - `GameEngine_Ver_1/World/DebugDrawStore.swift`
  - `GameEngine_Ver_1/Systems/DebugDrawSystem.swift`
- **修改**
  - `GameEngine_Ver_1/World/World.swift`
  - `GameEngine_Ver_1/Rendering/RenderFrame.swift`
  - `GameEngine_Ver_1/Rendering/Renderer.swift`
  - `GameEngine_Ver_1/Runtime/CubeDemoScene.swift`
  - `GameEngine_Ver_1/Runtime/Nier2BScene.swift`
  - `GameEngine_Ver_1/Runtime/EngineRuntime.swift`

---

## 1) 新增 renderer-facing 线段类型：RenderLineVertex / RenderLineBatch

### Before

```swift
// File: GameEngine_Ver_1/Rendering/RenderLines.swift
// Before: （文件不存在）
```

### After

```swift
// File: GameEngine_Ver_1/Rendering/RenderLines.swift
// Types: RenderLineVertex / RenderLineBatch / RenderLineDepthMode
// Purpose:
// - 提供 Renderer 可消费的“世界空间线段顶点”数据模型
// - depthMode 用于控制 debug line 的深度行为（被 mesh 遮挡 / 覆盖在最上层）

enum RenderLineDepthMode: Equatable {
    case depthTest   // depth test enabled, no depth writes
    case overlay     // always pass depth test, no depth writes
}

struct RenderLineVertex: Equatable {
    var positionWorld: SIMD3<Float>
    var color: SIMD3<Float>
}

struct RenderLineBatch: Equatable {
    var vertices: [RenderLineVertex]   // flat list for .line primitives: (0,1), (2,3)...
    var depthMode: RenderLineDepthMode
}
```

---

## 2) 新增 DebugDrawStore + GridComponent，并挂到 World

### 2.1 新增 DebugDrawStore / GridComponent

#### Before

```swift
// File: GameEngine_Ver_1/World/DebugDrawStore.swift
// Before: （文件不存在）
```

#### After

```swift
// File: GameEngine_Ver_1/World/DebugDrawStore.swift
// Types: GridComponent / DebugDrawStore
// Purpose:
// - GridComponent：描述 world XY 网格的参数与渲染深度模式
// - DebugDrawStore：保存 debug 组件 + 系统输出 line batches

struct GridComponent: Equatable {
    var enabled: Bool
    var halfExtent: Float
    var spacing: Float
    var majorEvery: Int

    var minorColor: SIMD3<Float>
    var majorColor: SIMD3<Float>

    var depthMode: RenderLineDepthMode
    var zOffset: Float   // +Z 轻微抬升，减少与 z=0 几何的 z-fighting
}

struct DebugDrawStore {
    var grids: [EntityId: GridComponent] = [:]
    var lineBatches: [RenderLineBatch] = []   // system output
}
```

### 2.2 World.swift 增加 debugDraw

#### Before

```swift
// File: GameEngine_Ver_1/World/World.swift
// Type: World
// Before: World 没有 debugDraw 存储。
var cameras: CameraStore = .init()
var lighting: LightingStore = .init()
```

#### After

```swift
// File: GameEngine_Ver_1/World/World.swift
// Type: World
// After: 增加 debugDraw store（Stage D 基础设施）。
var cameras: CameraStore = .init()
var lighting: LightingStore = .init()
var debugDraw: DebugDrawStore = .init()
```

---

## 3) 新增 DebugDrawSystem：GridComponent → RenderLineBatch

### Before

```swift
// File: GameEngine_Ver_1/Systems/DebugDrawSystem.swift
// Before: （文件不存在）
```

### After

```swift
// File: GameEngine_Ver_1/Systems/DebugDrawSystem.swift
// Type: DebugDrawSystem
// Function: step(world:)
// Purpose:
// - 按 entity 创建顺序确定性 gather grids
// - 生成 world-space 线段顶点，输出 world.debugDraw.lineBatches

enum DebugDrawSystem {
    static func step(world: inout World) {
        var out: [RenderLineBatch] = []
        for id in world.entities {
            if let grid = world.debugDraw.grids[id], grid.enabled {
                if let batch = makeWorldXYGridBatch(grid: grid) {
                    out.append(batch)
                }
            }
        }
        world.debugDraw.lineBatches = out
    }

    // makeWorldXYGridBatch(grid:)：生成 XY 平面网格线段（可配置 zOffset / colors / depthMode）
}
```

---

## 4) RenderFrame 扩展 debugLineBatches（作为 Renderer 输入的一部分）

### Before

```swift
// File: GameEngine_Ver_1/Rendering/RenderFrame.swift
// Type: RenderFrame
// Before: 仅包含 camera/lighting/items。
struct RenderFrame {
    var camera: RenderCamera
    var lighting: RenderLightingRig
    var items: [RenderItem]
}
```

### After

```swift
// File: GameEngine_Ver_1/Rendering/RenderFrame.swift
// Type: RenderFrame
// After: 增加 debugLineBatches（WORLD space），默认空数组。
struct RenderFrame {
    var camera: RenderCamera
    var lighting: RenderLightingRig
    var items: [RenderItem]
    var debugLineBatches: [RenderLineBatch]

    init(camera: RenderCamera,
         lighting: RenderLightingRig,
         items: [RenderItem],
         debugLineBatches: [RenderLineBatch] = []) { /* ... */ }
}
```

---

## 5) Renderer：移除“固定网格 pass”，改为消费 debugLineBatches

### 5.1 API：新增 drawFrame(frame:) 与 debugLineBatches 参数

#### Before

```swift
// File: GameEngine_Ver_1/Rendering/Renderer.swift
// Type: Renderer
// Function: drawFrame(camera:lighting:items:)
func drawFrame(camera: RenderCamera, lighting: RenderLightingRig, items: [RenderItem]) { /* ... */ }
```

#### After

```swift
// File: GameEngine_Ver_1/Rendering/Renderer.swift
// Type: Renderer
// Function: drawFrame(frame:) / drawFrame(camera:lighting:items:debugLineBatches:)
// Purpose:
// - Renderer 统一消费 RenderFrame（含 debugLineBatches）
// - 仍保留旧调用方式（debugLineBatches 有默认值，3 参数调用不破坏兼容性）

func drawFrame(frame: RenderFrame) { /* wrapper */ }

func drawFrame(camera: RenderCamera,
               lighting: RenderLightingRig,
               items: [RenderItem],
               debugLineBatches: [RenderLineBatch] = []) { /* ... */ }
```

### 5.2 深度状态：新增 overlay lines depthState

#### Before

```swift
// File: GameEngine_Ver_1/Rendering/Renderer.swift
// Before: 只有 depthStateGrid（lessEqual, no write）。
private let depthStateGrid: MTLDepthStencilState
```

#### After

```swift
// File: GameEngine_Ver_1/Rendering/Renderer.swift
// After: 增加 overlay 深度状态（always, no write），支持调试覆盖绘制。
private let depthStateGrid: MTLDepthStencilState
private let depthStateOverlayLines: MTLDepthStencilState
```

### 5.3 删除网格生成与网格 pass，改为绘制 debugLineBatches

#### Before（Renderer 自己生成并绘制世界网格）

```swift
// File: GameEngine_Ver_1/Rendering/Renderer.swift
// Function: drawFrame(...)
// Before: 每帧在 Renderer 内部生成 gridLineVertices 并绘制。

let gridLineVertices = Self.makeWorldXYGridLineVertices()

// 2) World XY grid (unlit lines, world-space)
enc.setRenderPipelineState(pipelineUnlit)
enc.setDepthStencilState(depthStateGrid)
var u = Uniforms(mvp: mvpWorld)
enc.setVertexBytes(&u, length: MemoryLayout<Uniforms>.stride, index: 1)
let vc = bindDynamicLineVertices(gridLineVertices, encoder: enc, at: 0)
enc.drawPrimitives(type: .line, vertexStart: 0, vertexCount: vc)
```

#### After（Renderer 只消费外部提供的 line batches）

```swift
// File: GameEngine_Ver_1/Rendering/Renderer.swift
// Function: drawFrame(...)
// After: Renderer 不再生成网格；绘制 debugLineBatches（WORLD space）。

if !debugLineBatches.isEmpty {
    enc.setRenderPipelineState(pipelineUnlit)
    var u = Uniforms(mvp: mvpWorld)
    enc.setVertexBytes(&u, length: MemoryLayout<Uniforms>.stride, index: 1)

    for batch in debugLineBatches {
        switch batch.depthMode {
        case .depthTest:
            enc.setDepthStencilState(depthStateGrid)
        case .overlay:
            enc.setDepthStencilState(depthStateOverlayLines)
        }

        // RenderLineVertex(WORLD) -> VertexPCN (streamed to dynamic ring buffer)
        let vc = bindDynamicLineVertices(lineVerts, encoder: enc, at: 0)
        enc.drawPrimitives(type: .line, vertexStart: 0, vertexCount: vc)
    }
}
```

#### Before（Renderer 内部网格顶点生成函数存在）

```swift
// File: GameEngine_Ver_1/Rendering/Renderer.swift
// Before: 内部有 makeWorldXYGridLineVertices(...)，Renderer 负责生成网格线段。
private static func makeWorldXYGridLineVertices(...) -> [VertexPCN] { /* ... */ }
```

#### After（删除 makeWorldXYGridLineVertices）

```swift
// File: GameEngine_Ver_1/Rendering/Renderer.swift
// After: makeWorldXYGridLineVertices 已移除；网格由 DebugDrawSystem 生成。
// （函数不再存在）
```

---

## 6) Scene：为 world 添加 GridComponent；每帧运行 DebugDrawSystem；对外输出 renderDebugLineBatches

### 6.1 CubeDemoScene

#### Before

```swift
// File: GameEngine_Ver_1/Runtime/CubeDemoScene.swift
// Before: Scene 不输出 debug lines；网格由 Renderer 固定 pass 绘制。
```

#### After

```swift
// File: GameEngine_Ver_1/Runtime/CubeDemoScene.swift
// Function: init()
// After: world 内创建 gridEntity，并挂 GridComponent（默认 black + depthTest）。
let gridEntity = w.createEntity()
w.debugDraw.grids[gridEntity] = GridComponent()
```

```swift
// File: GameEngine_Ver_1/Runtime/CubeDemoScene.swift
// Function: update(...)
// After: 每帧生成 debug line batches。
DebugDrawSystem.step(world: &world)
```

```swift
// File: GameEngine_Ver_1/Runtime/CubeDemoScene.swift
// Property: renderDebugLineBatches
// After: 提供给 EngineRuntime/RenderFrame 的 debug lines 输出。
var renderDebugLineBatches: [RenderLineBatch] {
    world.debugDraw.lineBatches
}
```

### 6.2 Nier2BScene

```swift
// File: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Function: init()
// After: 同样创建 gridEntity 并挂 GridComponent。
let gridEntity = w.createEntity()
w.debugDraw.grids[gridEntity] = GridComponent()
```

```swift
// File: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Function: update(...)
// After: 每帧生成 debug line batches。
DebugDrawSystem.step(world: &world)
```

```swift
// File: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Property: renderDebugLineBatches
var renderDebugLineBatches: [RenderLineBatch] {
    world.debugDraw.lineBatches
}
```

---

## 7) EngineRuntime：构建 RenderFrame 并传递 debugLineBatches 给 Renderer

### Before

```swift
// File: GameEngine_Ver_1/Runtime/EngineRuntime.swift
// Function: tickRenderFrame()
renderer.drawFrame(camera: demoScene.renderCamera,
                   lighting: demoScene.renderLighting,
                   items: demoScene.renderItems)
```

### After

```swift
// File: GameEngine_Ver_1/Runtime/EngineRuntime.swift
// Function: tickRenderFrame()
// After: 通过 RenderFrame 统一传入 debugLineBatches。
let frame = RenderFrame(camera: demoScene.renderCamera,
                        lighting: demoScene.renderLighting,
                        items: demoScene.renderItems,
                        debugLineBatches: demoScene.renderDebugLineBatches)
renderer.drawFrame(frame: frame)
```

---

## 行为验收点（本阶段）

- **默认网格仍可见**：因为 `CubeDemoScene/Nier2BScene` 在 init 中默认添加了 `GridComponent()`。
- **网格可被模型遮挡**：默认 `GridComponent.depthMode = .depthTest`，Renderer 使用 `.lessEqual` 深度测试且不写入深度。
- **可切 overlay**：将 `GridComponent(depthMode: .overlay)` 可强制网格始终绘制在最上层（调试用途）。
- **Renderer 不再拥有“网格生成逻辑”**：网格顶点生成从 `Renderer.makeWorldXYGridLineVertices` 迁移到 `DebugDrawSystem`。

