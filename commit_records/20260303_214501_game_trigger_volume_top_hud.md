20260303_214501_game_trigger_volume_top_hud

## Summary

- **目标**：在 Game（`Nier2BScene` 主世界）实现“角色靠近/进入某个区域 → 屏幕顶部显示不同文案”的触发机制。
- **方案**：方案5（数据驱动触发区域：`TRG_*` 约定 loader）+ 方案2（ECS 组件 + `TriggerSystem` 统一检测）。
- **范围**：仅修改 Game 相关代码；不涉及 Motion Editor。

## 变更文件

- **修改**
  - `GameEngine_Ver_1/GameApp/Simulation/World/World.swift`
  - `GameEngine_Ver_1/GameApp/Runtime/Nier2BScene.swift`
- **新增**
  - `GameEngine_Ver_1/GameApp/Simulation/World/TriggerStore.swift`
  - `GameEngine_Ver_1/GameApp/Simulation/Systems/TriggerSystem.swift`
  - `GameEngine_Ver_1/SharedHost/Gltf/GltfTriggerVolumeLoader.swift`

---

## 1) World 增加 Trigger 组件存储（ECS 化落点）

### Before

```swift
// Path: GameEngine_Ver_1/GameApp/Simulation/World/World.swift
// Type: World
// Function: destroyEntity(_:)
// Purpose: World 只包含 physics/lighting/...，没有 trigger 组件存储与生命周期清理。
struct World {
    // ...
    var physics: PhysicsStore = .init()
    var animations: AnimationStore = .init()
    var ragdolls: RagdollStore = .init()

    mutating func destroyEntity(_ id: EntityId) {
        // ...
        // Physics components (best-effort cleanup).
        physics.staticColliders[id] = nil
        physics.sphereBodies[id] = nil
        physics.capsuleBodies[id] = nil
        physics.collisionProxyCharacters[id] = nil
        physics.thirdPersonControllers[id] = nil
        physics.groundedPrev[id] = nil

        // (no trigger components)
        physics.xpbdBallSocketJoints[id] = nil
        // ...
    }
}
```

### After

```swift
// Path: GameEngine_Ver_1/GameApp/Simulation/World/World.swift
// Type: World
// Function: destroyEntity(_:)
// Purpose:
// - 新增 triggers 存储，使“触发器”成为 World 的一等组件
// - destroyEntity 时做 best-effort 清理，避免残留 states
struct World {
    // ...
    var physics: PhysicsStore = .init()
    var triggers: TriggerStore = .init()
    var animations: AnimationStore = .init()
    var ragdolls: RagdollStore = .init()

    mutating func destroyEntity(_ id: EntityId) {
        // ...
        physics.groundedPrev[id] = nil

        // Trigger components (best-effort cleanup).
        triggers.volumes[id] = nil
        triggers.states[id] = nil

        physics.xpbdBallSocketJoints[id] = nil
        // ...
    }
}
```

---

## 2) 新增 Trigger 组件形状（方案2：ECS 组件）

### Before

```swift
// Path: GameEngine_Ver_1/GameApp/Simulation/World/TriggerStore.swift
// Type: (N/A)
// Function: (N/A)
// Before: 文件不存在；World 没有 trigger 组件的数据形状。
// Before: File did not exist.
```

### After

```swift
// Path: GameEngine_Ver_1/GameApp/Simulation/World/TriggerStore.swift
// Type: TriggerVolumeComponent / TriggerState / TriggerStore
// Purpose:
// - TriggerVolumeComponent: world-space AABB + nearDistance + 两段 HUD 文案 + priority
// - TriggerState: 每帧运行态（near/inside）
import simd

struct TriggerVolumeComponent: Equatable {
    var aabbWorld: PhysicsAABB
    var nearDistance: Float
    var nearTextTopHud: String
    var enterTextTopHud: String
    var priority: Int
}

struct TriggerState: Equatable {
    var isNear: Bool
    var isInside: Bool
}

struct TriggerStore {
    var volumes: [EntityId: TriggerVolumeComponent] = [:]
    var states: [EntityId: TriggerState] = [:]
}
```

---

## 3) 新增 TriggerSystem：统一“靠近/进入”判定与文案选择（方案2：System）

### Before

```swift
// Path: GameEngine_Ver_1/GameApp/Simulation/Systems/TriggerSystem.swift
// Type: (N/A)
// Function: (N/A)
// Before: 文件不存在；靠近/进入逻辑只能散落在 Scene if/else。
// Before: File did not exist.
```

### After

```swift
// Path: GameEngine_Ver_1/GameApp/Simulation/Systems/TriggerSystem.swift
// Type: TriggerSystem
// Function: step(world:characterEntity:)
// Purpose:
// - 读取 authoritative 角色位置：world.transforms[characterEntity].position
// - 计算 inside（点在 AABB 内）与 near（点到 AABB 距离 <= nearDistance，且不 inside）
// - 文案决策：enter 优先于 near；多触发器按 priority 选取（同 priority 按 world.entities 顺序稳定）
enum TriggerSystem {
    static func step(world: inout World, characterEntity: EntityId) -> String? {
        // ...
    }
}
```

---

## 4) 在 Game 主世界场景接入：默认触发区域 + 顶部 HUD 绘制

### Before

```swift
// Path: GameEngine_Ver_1/GameApp/Runtime/Nier2BScene.swift
// Type: Nier2BScene
// Function: init() / update(...)
// Purpose: Scene 没有触发器状态与 HUD 顶部文案；update 中也没有触发检测调用。
private var didInitDerivedAssets: Bool = false

init() {
    // ...
}

func update(input: InputSystem.InputSnapshot, viewportRectPxTopLeft: CGRect, assets: AssetManager) {
    // ...
    switch cameraMode {
    case .orbit:      updateOrbit(...)
    case .fly:        updateFly(...)
    case .thirdPerson:updateThirdPerson(...)
    }
    // (no TriggerSystem call)
    // ...
}
```

### After

```swift
// Path: GameEngine_Ver_1/GameApp/Runtime/Nier2BScene.swift
// Type: Nier2BScene
// Function: init()
// Purpose:
// - v1 先用代码定义一个默认触发区域（用于验证管线）
// - 文案：near=“靠近区域”；enter=“进入区域”
// - nearDistance 默认 1.2m
private var hudTopMessage: String? = nil

init() {
    // ...
    // Trigger volumes (v1): code-defined default for validating the pipeline.
    do {
        let trig = w.createEntity()
        w.triggers.volumes[trig] = TriggerVolumeComponent(
            aabbWorld: PhysicsAABB(
                min: SIMD3<Float>(0.9, -0.6, 0.0),
                max: SIMD3<Float>(1.7, 0.6, 1.2)
            ),
            nearDistance: 1.2,
            nearTextTopHud: "靠近区域",
            enterTextTopHud: "进入区域",
            priority: 0
        )
    }
    // ...
}
```

```swift
// Path: GameEngine_Ver_1/GameApp/Runtime/Nier2BScene.swift
// Type: Nier2BScene
// Function: update(...)
// Purpose: 每帧在 cameraMode 更新后，基于 authoritative transform 位置计算触发状态并输出顶部文案。
switch cameraMode {
case .orbit:
    updateOrbit(input: input, viewportRectPxTopLeft: viewportRectPxTopLeft)
case .fly:
    updateFly(input: input, dt: dt)
case .thirdPerson:
    updateThirdPerson(input: input, dt: dt, assets: assets)
}

// Triggers (v1): evaluate using authoritative character transform position.
hudTopMessage = TriggerSystem.step(world: &world, characterEntity: characterEntity)
```

```swift
// Path: GameEngine_Ver_1/GameApp/Runtime/Nier2BScene.swift
// Type: Nier2BScene
// Function: buildOverlayUI(ctx:)
// Purpose:
// - 用 RenderUIBuilder 在屏幕顶部安全区下方绘制提示（半透明背景 + 居中文本）
// - 由 SceneStackGameInstance 合并到 RenderFrame.ui（不影响菜单/虚拟按键管线）
func buildOverlayUI(ctx: SceneOverlayUIContext) -> RenderUIDrawList? {
    guard let text = hudTopMessage, !text.isEmpty else { return nil }
    // ...
}
```

---

## 5) 数据驱动入口（方案5）：新增 `TRG_*` glb loader（本次未强绑定到具体资源）

### Before

```swift
// Path: GameEngine_Ver_1/SharedHost/Gltf/GltfTriggerVolumeLoader.swift
// Type: (N/A)
// Function: (N/A)
// Before: 文件不存在；没有 TRG_* 约定的触发区域解析能力。
// Before: File did not exist.
```

### After

```swift
// Path: GameEngine_Ver_1/SharedHost/Gltf/GltfTriggerVolumeLoader.swift
// Type: GltfTriggerVolumeLoader
// Function: loadTriggerVolumesFromGlb(resourceName:namePrefix:)
// Purpose:
// - 约定：节点名以 TRG_ 开头且绑定 mesh，则把 mesh POSITION bounds + node globalMatrix 转成 AABB
// - 输出：TriggerVolumeProxy(name, aabbModel)，供 Game 在载入关卡时生成触发器实体
struct GltfTriggerVolumeLoader {
    struct TriggerVolumeProxy: Equatable {
        var name: String
        var aabbModel: PhysicsAABB
    }

    static func loadTriggerVolumesFromGlb(resourceName: String, namePrefix: String = "TRG_") -> [TriggerVolumeProxy] {
        // ...
    }
}
```

---

## Test plan（手动）

- 运行 Game 主世界：`Nier2BGameInstance` -> `Nier2BScene`
- 移动角色接近/进入默认 AABB（在主世界里靠近 x≈1.3 的区域盒子）：
  - 靠近：顶部显示“靠近区域”
  - 进入：顶部显示“进入区域”

