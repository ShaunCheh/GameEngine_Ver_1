20260217_130813_stageA_world_rendergather_renderframe

## Summary

- **阶段A落地（World/ECS-lite）**：新增最小 `World`/`EntityId`/`Transform`/`RenderableComponent`，把“场景里手写 renderItems 数组”的职责抽到可复用的 `RenderGatherSystem`。\n
- **引入 RenderFrame 容器（后续 B/C/D 的承载体）**：新增 `RenderFrame(camera, lighting, items)`，暂不强制接入 Renderer，仅作为后续系统化改造的统一输出结构。\n
- **迁移验证点**：`CubeDemoScene.renderItems` 从“手写数组”改为“World -> gather -> [RenderItem]”。\n

---

## 1) 新增：World（ECS-lite）基础类型

### After（新增文件）

```swift
// Path: GameEngine_Ver_1/World/World.swift
// Types: EntityId / Transform / RenderableComponent / World
// Purpose:
// - EntityId：稳定实体 ID（后续用于挂载更多组件）\n
// - Transform：TRS，并提供 matrix(T*R*S) 供渲染使用\n
// - RenderableComponent：镜像 RenderItem 所需字段\n
// - World：保存实体创建顺序（稳定渲染顺序），并存放 transforms/renderables 组件字典
struct World { /* ... */ }
```

关键点：`Transform.matrix` 的组合顺序是 \(T * R * S\)，用于直接映射到 `RenderItem.modelMatrix`。

---

## 2) 新增：RenderGatherSystem（World -> [RenderItem] 桥接）

### After（新增文件）

```swift
// Path: GameEngine_Ver_1/Systems/RenderGatherSystem.swift
// Type: RenderGatherSystem
// Function: gatherRenderItems(from:)
// Purpose:
// - 在不修改 Renderer API 的前提下，把 world 中的 (Transform + RenderableComponent)\n
//   转换为 Renderer 消费的 [RenderItem]\n
// - 使用 world.entities 的创建顺序保证渲染顺序稳定
enum RenderGatherSystem {
    static func gatherRenderItems(from world: World) -> [RenderItem] { /* ... */ }
}
```

---

## 3) 新增：RenderFrame（统一输出结构，后续阶段扩展）

### After（新增文件）

```swift
// Path: GameEngine_Ver_1/Rendering/RenderFrame.swift
// Type: RenderFrame
// Purpose:
// - 统一承载 camera/lighting/items（后续可扩展 debugLines 等）\n
// - 阶段A暂不强制接入 Renderer（仍可沿用现有 drawFrame(camera:lighting:items:)）
struct RenderFrame: Equatable {
    var camera: RenderCamera
    var lighting: RenderLightingRig
    var items: [RenderItem]
}
```

---

## 4) CubeDemoScene：renderItems 从“手写数组”迁移到 World gather

### Before（直接手写 renderItems 数组）

```swift
// Path: GameEngine_Ver_1/Runtime/CubeDemoScene.swift
// Property: renderItems
// Purpose (before): 直接在 scene 内手写 RenderItem 数组。
var renderItems: [RenderItem] {
    [
        RenderItem(
            mesh: .obj(name: "cube"),
            shading: .unlitVertexColor,
            modelMatrix: frameState.modelMatrix,
            debugDrawAxes: true
        )
    ]
}
```

### After（World -> RenderGatherSystem -> [RenderItem]）

```swift
// Path: GameEngine_Ver_1/Runtime/CubeDemoScene.swift
// Properties: world / cubeEntity / renderItems
// Purpose (after):
// - init 时创建一个 cubeEntity，并挂载 Transform + RenderableComponent\n
// - renderItems 通过 RenderGatherSystem 从 world 汇总生成
private var world: World
private let cubeEntity: EntityId

var renderItems: [RenderItem] {
    RenderGatherSystem.gatherRenderItems(from: world)
}
```

---

## Files changed

- **Added**: `GameEngine_Ver_1/World/World.swift`
- **Added**: `GameEngine_Ver_1/Systems/RenderGatherSystem.swift`
- **Added**: `GameEngine_Ver_1/Rendering/RenderFrame.swift`
- **Updated**: `GameEngine_Ver_1/Runtime/CubeDemoScene.swift`
- **Added**: `commit_records/20260217_130813_stageA_world_rendergather_renderframe.md`

---

## Test plan（手工验证）

1. 运行 `CubeDemoScene`（如需临时切换 scene：将 `EngineRuntime` 的 `demoScene` 改为 `CubeDemoScene()`）。\n
2. 画面应仍显示 cube，并保持原有 orbit camera 交互。\n
3. 验证 `renderItems` 不再手写数组，而是由 `RenderGatherSystem` 从 world 生成。\n
