20260219_011724_schemeA_glb_walk_animation_sampling_and_fix_print_error

## Summary

- **Goal (Scheme A)**: 如果角色使用的是 `.glb`（skinned mesh），在角色移动时让模型“走起来”。实现方式是：**从 GLB 的 `animations[]` 采样骨骼 TRS**，生成 GPU skinning palette（`jointMatricesModel`），并复用现有渲染管线将其发送到 `Renderer`。\n
  - 角色世界位移仍由“角色控制碰撞”（sphere/COL 模式）决定；动画仅摆腿（**in-place**，抑制 root motion 的平移）。\n
  - ragdoll 开启时不覆盖 ragdoll 的 palette。\n
- **Also fixed**: Swift 编译错误 `Unterminated string literal`（来源于一条包含复杂插值/转义的 debug `print`）。

## Architecture (data flow)

```text
ThirdPersonController/COLCollision -> velocityAfter -> speedXY
                              |
                              v
LocomotionAnimationSystem (sample GLB clip) -> world.ragdolls.jointMatricesModel[character]
                              |
                              v
RenderGatherSystem -> RenderItem.jointMatricesModel -> Renderer -> GPU skinning
```

## Changes (before/after)

### 1) 新增：GLB 动画读取与采样（TRS channels）

- **File**: `GameEngine_Ver_1/Gltf/GltfAnimationLoader.swift` (new)
- **Type**: `GltfAnimationLoader`
- **Functions**:
  - `listAnimations(resourceName:)`：列出 `animations[]`（用于 DEBUG 打印 clip 列表）
  - `findFirstClipIndex(resourceName:nameContains:)`：按名称匹配 clip（如 \"walk\"/\"idle\"/\"stand\"）
  - `sampleTRSByNode(resourceName:clipIndex:tSec:)`：按时间采样，返回 `nodeIndex -> TRS` 覆盖

**Key code (new)**

```27:77:GameEngine_Ver_1/Gltf/GltfAnimationLoader.swift
static func listAnimations(resourceName: String) -> [AnimationInfo] { /* ... */ }

static func sampleTRSByNode(resourceName: String, clipIndex: Int, tSec: Float) -> [Int: TRS] {
    // Loop time by clip duration.
    // For each channel: sample translation / rotation(quat) / scale.
}
```

### 2) 新增：动画组件存储（World 组件）

- **File**: `GameEngine_Ver_1/World/AnimationStore.swift` (new)
- **Types**:
  - `LocomotionAnimatorComponent`：存储 walk/idle clip index、状态机、速度阈值、in-place 开关等
  - `AnimationStore`：`locomotionAnimators: [EntityId: LocomotionAnimatorComponent]`

**Key code (new)**

```1:47:GameEngine_Ver_1/World/AnimationStore.swift
struct LocomotionAnimatorComponent: Equatable {
    var glbResourceName: String
    var walkClipIndex: Int?
    var idleClipIndex: Int?
    var t: Float
    var state: LocomotionAnimState
    var moveSpeedStart: Float
    var moveSpeedStop: Float
    var inPlace: Bool
    var enabled: Bool
}
```

- **File**: `GameEngine_Ver_1/World/World.swift`
- **Changes**:
  - World 增加 `animations: AnimationStore`
  - `destroyEntity(_:)` 时清理 animator 组件

**After**

```80:106:GameEngine_Ver_1/World/World.swift
struct World {
    // ...
    var physics: PhysicsStore = .init()
    var animations: AnimationStore = .init()
    var ragdolls: RagdollStore = .init()
    // ...
    mutating func destroyEntity(_ id: EntityId) {
        transforms[id] = nil
        renderables[id] = nil
        animations.locomotionAnimators[id] = nil
        ragdolls.ragdolls[id] = nil
        // ...
    }
}
```

### 3) 新增：LocomotionAnimationSystem（移动时输出 jointMatricesModel）

- **File**: `GameEngine_Ver_1/Systems/LocomotionAnimationSystem.swift` (new)
- **Function**: `LocomotionAnimationSystem.step(world:entity:dt:speedXY:)`
- **Behavior**:
  - 根据 `speedXY`（带 hysteresis）切换 `rest`/`walk`
  - 采样 GLB clip 的 node TRS，并映射到 joint（用 `GltfSkinningLoader.SkinningData.jointNodes`）
  - **in-place**：root joints 的 local translation 强制回到 rest（避免 root motion 平移导致滑步/漂移）
  - 生成 palette：`jointMatrix[j] = jointGlobalModel[j] * inverseBind[j]`
  - 写入 `world.ragdolls.jointMatricesModel[entity]`（复用渲染通道）
  - ragdoll 开启时不覆盖 palette

**Key code (new)**

```8:38:GameEngine_Ver_1/Systems/LocomotionAnimationSystem.swift
// Ragdoll owns the palette when enabled; don't overwrite.
if world.ragdolls.ragdolls[entity]?.state == .ragdoll { return }

// No clip => clear override (renderer falls back to restPose).
guard let clipIndex else {
    world.ragdolls.jointMatricesModel[entity] = nil
    return
}
```

```86:112:GameEngine_Ver_1/Systems/LocomotionAnimationSystem.swift
let trsByNode = GltfAnimationLoader.sampleTRSByNode(resourceName: name, clipIndex: clipIndex, tSec: anim.t)
for j in 0..<jointCount {
    let nodeIdx = skin.jointNodes[j]
    guard let o = trsByNode[nodeIdx] else { continue }
    // override T/R/S, then:
    // In-place: clamp root joint translation to rest.
    if anim.inPlace, skel.jointParents[j] < 0 { t = rest.t }
    localMats[j] = T * R * S
}
```

### 4) 集成到 Nier2BScene：启动时打印 clip 列表并自动选择 walk/idle；fixed-step 时按速度驱动动画

- **File**: `GameEngine_Ver_1/Runtime/Nier2BScene.swift`
- **Function**: `init()`

**After**

```234:288:GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Scheme A (walk animation from GLB): attach a locomotion animator.
var anim = LocomotionAnimatorComponent(glbResourceName: "fbx-nier")
#if DEBUG
let infos = GltfAnimationLoader.listAnimations(resourceName: "fbx-nier")
// print clip list (index/name/duration/channels)
#endif
anim.walkClipIndex = GltfAnimationLoader.findFirstClipIndex(resourceName: "fbx-nier", nameContains: "walk") ?? 0
anim.idleClipIndex = GltfAnimationLoader.findFirstClipIndex(resourceName: "fbx-nier", nameContains: "idle")
    ?? GltfAnimationLoader.findFirstClipIndex(resourceName: "fbx-nier", nameContains: "stand")
w.animations.locomotionAnimators[character] = anim
```

- **File**: `GameEngine_Ver_1/Runtime/Nier2BScene.swift`
- **Function**: `updateThirdPerson(input:dt:)`（fixed-step 循环内部）

**After**

```855:879:GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Walk animation (Scheme A): drive skinning palette from GLB animation when moving.
let speedXY = sqrt(velocityAfter.x * velocityAfter.x + velocityAfter.y * velocityAfter.y)
LocomotionAnimationSystem.step(world: &world, entity: characterEntity, dt: fixedDt, speedXY: speedXY)
```

### 5) 编译错误修复：复杂插值的 debug print 导致 Unterminated string literal

- **File**: `GameEngine_Ver_1/Gltf/GltfAnimationLoader.swift`
- **Location**: `CUBICSPLINE` fallback 的 DEBUG warn log
- **Error**: `Unterminated string literal`

**Before**（包含 `a.name ?? \"(unnamed)\"` 的嵌套转义）

```swift
print("... anim=\\(a.name ?? \"(unnamed)\") ...")
```

**After**（拆成局部变量，避免解析器误判）

```179:187:GameEngine_Ver_1/Gltf/GltfAnimationLoader.swift
case "CUBICSPLINE":
#if DEBUG
    let animName = a.name ?? "(unnamed)"
    print("[GltfAnimationLoader] WARN: CUBICSPLINE not supported; falling back to LINEAR (resource=\\(resourceName) anim=\\(animName) node=\\(nodeIndex) path=\\(pathStr))")
#endif
    return .linear
```

## How to verify

1) 运行 `Nier2BScene`，在 DEBUG 控制台确认出现 `fbx-nier` 的动画 clip 列表。\n
2) 进入 third-person 模式移动角色（WASD）。\n
   - **Expected**: 速度超过阈值时播放 walk（摆腿）。\n
   - 停止移动时回到 rest pose（若存在 idle/stand clip 可扩展为 idle）。\n
3) 按 `R` 开启 ragdoll。\n
   - **Expected**: locomotion 不覆盖 ragdoll 的 skinning palette（ragdoll 优先生效）。\n

