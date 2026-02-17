20260217_150142

## 变更目标（Stage C：灯光系统化）

把灯光从 Scene 的私有常量 `RenderLightingRig.headlightPoint()` 迁移到 **World + Systems（ECS-lite）**：

- World 里保存 **ambient** 与 **world lights**（Directional / Point）。
- **Headlight** 作为 “绑定在 active camera 的组件” 存在于 `world.cameras`。
- 每帧由 `WorldLightingSystem` 生成 Renderer 需要的 `RenderLightingRig`（不修改 Renderer / Shader 协议）。

> 时间戳来自系统命令：`date +"%Y%m%d_%H%M%S"` → `20260217_150142`

## 文件变更清单

- **修改**
  - `GameEngine_Ver_1/World/World.swift`
  - `GameEngine_Ver_1/World/CameraStore.swift`
  - `GameEngine_Ver_1/Runtime/CubeDemoScene.swift`
  - `GameEngine_Ver_1/Runtime/Nier2BScene.swift`
- **新增**
  - `GameEngine_Ver_1/World/LightingStore.swift`
  - `GameEngine_Ver_1/Systems/WorldLightingSystem.swift`

---

## 1) World 增加 lighting store（组件存储 + 系统输出）

### Before

```swift
// File: GameEngine_Ver_1/World/World.swift
// Type: World
// Before: World 只有 transforms/renderables/cameras。
var transforms: [EntityId: Transform] = [:]
var renderables: [EntityId: RenderableComponent] = [:]
var cameras: CameraStore = .init()
```

### After

```swift
// File: GameEngine_Ver_1/World/World.swift
// Type: World
// After: 增加 `world.lighting`（Stage C 基础设施）。
var transforms: [EntityId: Transform] = [:]
var renderables: [EntityId: RenderableComponent] = [:]
var cameras: CameraStore = .init()
var lighting: LightingStore = .init()
```

---

## 2) 新增 LightingStore：Ambient / Light 组件 + renderRig（系统输出）

### Before

```swift
// File: GameEngine_Ver_1/World/LightingStore.swift
// Before: （文件不存在）
```

### After

```swift
// File: GameEngine_Ver_1/World/LightingStore.swift
// Types: AmbientComponent / LightComponent / LightingStore
// Purpose:
// - world 中存储 ambient 与 lights（Directional/Point）
// - WorldLightingSystem 每帧把它们组装成 `renderRig: RenderLightingRig` 给 Renderer 消费

struct AmbientComponent: Equatable {
    var intensity: Float
}

enum LightComponent: Equatable {
    case directional(directionWorld: SIMD3<Float>, color: SIMD3<Float>, intensity: Float)
    case point(positionWorld: SIMD3<Float>, color: SIMD3<Float>, intensity: Float, range: Float)
}

struct LightingStore {
    var ambients: [EntityId: AmbientComponent] = [:]
    var lights: [EntityId: LightComponent] = [:]
    var renderRig: RenderLightingRig = RenderLightingRig(ambientIntensity: 0.12, worldLights: [], headlight: nil)
}
```

---

## 3) CameraStore 增加 HeadlightComponent（绑定 active camera）

### Before

```swift
// File: GameEngine_Ver_1/World/CameraStore.swift
// Type: CameraStore
// Before: camera store 没有 headlight 组件。

struct CameraStore {
    var active: EntityId? = nil
    var modes: [EntityId: CameraMode] = [:]
    var pointerCaptureWantsLockedCenter: [EntityId: Bool] = [:]
    var lenses: [EntityId: PerspectiveLens] = [:]

    var orbitRigs: [EntityId: OrbitCameraRig] = [:]
    var orbitInput: [EntityId: OrbitCameraInputState] = [:]
    var flyCameras: [EntityId: FlyCamera] = [:]
    var thirdPersonRigs: [EntityId: ThirdPersonCameraRig] = [:]
}
```

### After

```swift
// File: GameEngine_Ver_1/World/CameraStore.swift
// Types: HeadlightComponent + CameraStore.headlights
// Purpose:
// - headlight 是 camera-attached light（VIEW space）
// - active camera 读取自身 headlight 来生成 RenderLightingRig.headlight

struct HeadlightComponent: Equatable {
    var enabled: Bool
    var config: HeadlightConfig

    static func point(/* default matches RenderLightingRig.headlightPoint() */) -> HeadlightComponent { /* ... */ }
}

struct CameraStore {
    /* ... */
    var lenses: [EntityId: PerspectiveLens] = [:]
    var headlights: [EntityId: HeadlightComponent] = [:]
    /* ... */
}
```

---

## 4) 新增 WorldLightingSystem：World → RenderLightingRig（不改 Renderer 合约）

### Before

```swift
// File: GameEngine_Ver_1/Systems/WorldLightingSystem.swift
// Before: （文件不存在）
```

### After

```swift
// File: GameEngine_Ver_1/Systems/WorldLightingSystem.swift
// Type: WorldLightingSystem
// Function: step(world:)
// Purpose:
// - 将 world.lighting.ambients / world.lighting.lights 按 entity 创建顺序确定性 gather
// - 将 active camera 的 headlight 绑定进 RenderLightingRig.headlight
// - 输出到 world.lighting.renderRig，供 Scene.renderLighting 直接返回

enum WorldLightingSystem {
    static func step(world: inout World) {
        // 1) Ambient：取 entity 创建顺序里第一个 AmbientComponent（确定性）
        // 2) World lights：按 entity 创建顺序 gather（确定性）
        // 3) Headlight：读取 active camera 的 HeadlightComponent（enabled 才生效）
        world.lighting.renderRig = RenderLightingRig(/* ... */)
    }
}
```

> 说明：本阶段刻意保持 `RenderLightingRig` 作为 Renderer 输入不变，因此 `Renderer.drawFrame(camera:lighting:items:)` 与 `LightingSystem.writeGPUUniforms(...)` 无需修改。

---

## 5) CubeDemoScene 迁移：Scene 不再持有私有 lighting 常量

### Before

```swift
// File: GameEngine_Ver_1/Runtime/CubeDemoScene.swift
// Before: Scene 自己持有 RenderLightingRig，并在 renderLighting 里返回它。

private let lighting = RenderLightingRig.headlightPoint()

var renderLighting: RenderLightingRig {
    lighting
}
```

### After（初始化 world lighting + 每帧 step system + 输出 renderRig）

```swift
// File: GameEngine_Ver_1/Runtime/CubeDemoScene.swift
// Function: init()
// Purpose: 初始化 headlight(绑定 active camera) + ambient(放在 world.lighting)。

let camera = w.createEntity()
w.cameras.active = camera
/* ... camera rig/lens ... */
w.cameras.headlights[camera] = HeadlightComponent.point()

let lightingEntity = w.createEntity()
w.lighting.ambients[lightingEntity] = AmbientComponent(intensity: 0.12)
```

```swift
// File: GameEngine_Ver_1/Runtime/CubeDemoScene.swift
// Function: update(input:viewportRectPxTopLeft:)
// Purpose: 每帧把 World lighting 组装成 renderer-ready 的 RenderLightingRig。

WorldLightingSystem.step(world: &world)
```

```swift
// File: GameEngine_Ver_1/Runtime/CubeDemoScene.swift
// Property: renderLighting
// Purpose: 直接返回系统输出（renderer 合约仍是 RenderLightingRig）。

var renderLighting: RenderLightingRig {
    world.lighting.renderRig
}
```

---

## 6) Nier2BScene 迁移：同样从 world 输出灯光

### Before

```swift
// File: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Before: Scene 自己持有 RenderLightingRig.headlightPoint()。

private let lighting = RenderLightingRig.headlightPoint()

var renderLighting: RenderLightingRig {
    lighting
}
```

### After

```swift
// File: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Function: init()
// Purpose: 初始化 headlight + ambient（都进入 World）。

w.cameras.headlights[cam] = HeadlightComponent.point()

let lightingEntity = w.createEntity()
w.lighting.ambients[lightingEntity] = AmbientComponent(intensity: 0.12)
```

```swift
// File: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Function: update(input:viewportRectPxTopLeft:)
// Purpose: 每帧更新 lighting system 输出。

WorldLightingSystem.step(world: &world)
```

```swift
// File: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Property: renderLighting
// Purpose: 返回系统输出的 renderRig。

var renderLighting: RenderLightingRig {
    world.lighting.renderRig
}
```

---

## 行为验收点（本阶段）

- 默认视觉与之前一致：**ambient=0.12 + point headlight（强度/范围保持旧默认）**
- Renderer 侧接口保持不变：仍消费 `RenderLightingRig`，因此 shader/packing 逻辑不需要动
- 后续扩展：只需要在 world 创建 light entity 并设置 `world.lighting.lights[id] = .directional(...) / .point(...)` 即可加灯

