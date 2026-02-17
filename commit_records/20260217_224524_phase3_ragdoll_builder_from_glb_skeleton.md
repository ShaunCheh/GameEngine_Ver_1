20260217_224524_phase3_ragdoll_builder_from_glb_skeleton

## Summary

- **Goal (Phase 3)**: 从 `glb` 的 skeleton/skin 数据组装 ragdoll：批量创建 **胶囊刚体** 与 **ball-socket 关节约束**，并通过 debug draw 能看到“人形骨架”。
- **Approach**:
  - 复用 `GltfSkeletonLoader.SkeletonLines`（`jointParents` + `jointPositionsModel`）作为骨架输入。
  - 新增 `RagdollComponent/RagdollStore` 存储 ragdoll 组装结果（joint→body 映射、body/constraint 实体列表）。
  - 新增 `RagdollBuildSystem`：从骨段（parent→child）生成 **oriented capsule**，并在关节处创建 `XPBDBallSocketJointComponent`。
  - 强化 `PhysicsDebugDrawSystem`：可选绘制关节 anchors（连线 + 十字标记）。
  - `CubeDemoScene` 改为 **只显示 ragdoll+网格**（去掉立方体），并默认关掉速度线/关节线，避免“竖线”干扰观察。

## Changes (before/after)

### 1) World: 增加 ragdoll store，并在销毁实体时做 best-effort 清理

- **File**: `GameEngine_Ver_1/World/World.swift`
- **Function**: `World.destroyEntity(_:)`
- **Why**: ragdoll 由大量实体与约束组成，销毁 owner 或实体时，尽量避免残留 component（debug/迭代求解容易被脏数据影响）。

**Before**

```swift
struct World {
    // ...
    var debugDraw: DebugDrawStore = .init()
    var physics: PhysicsStore = .init()

    mutating func destroyEntity(_ id: EntityId) {
        transforms[id] = nil
        renderables[id] = nil
        if let idx = entities.firstIndex(of: id) {
            entities.remove(at: idx)
        }
    }
}
```

**After**

```swift
struct World {
    // ...
    var debugDraw: DebugDrawStore = .init()
    var physics: PhysicsStore = .init()
    var ragdolls: RagdollStore = .init()

    mutating func destroyEntity(_ id: EntityId) {
        transforms[id] = nil
        renderables[id] = nil
        ragdolls.ragdolls[id] = nil

        // Physics components (best-effort cleanup).
        physics.staticColliders[id] = nil
        physics.sphereBodies[id] = nil
        physics.capsuleBodies[id] = nil
        physics.thirdPersonControllers[id] = nil
        physics.groundedPrev[id] = nil

        // Constraints are keyed by their own entity ids, so remove if this entity *is* a constraint.
        physics.xpbdBallSocketJoints[id] = nil

        if let idx = entities.firstIndex(of: id) {
            entities.remove(at: idx)
        }
    }
}
```

### 2) 新增 ragdoll 组件与存储

- **File**: `GameEngine_Ver_1/World/RagdollStore.swift` (new)
- **Types**: `RagdollState`, `RagdollComponent`, `RagdollStore`
- **Why**: Phase 3 先只做“物理骨架组装 + 可见验证”。Phase 4 才把 ragdoll 姿态转成 `jointMatrices` 去驱动 skinned mesh。

```swift
/// Ragdoll component attached to an "owner" entity (e.g., character).
///
/// Phase 3 scope:
/// - Only stores the mapping from glTF joints to physics body entities and the joint-constraint entities.
/// - Skinned-mesh binding (jointMatrices generation) is Phase 4.
struct RagdollComponent: Equatable {
    /// GLB resource name (without extension), e.g. "fbx-nier".
    var glbResourceName: String
    var state: RagdollState

    /// Mapping: glTF joint index -> physics body entity.
    var jointToBody: [Int: EntityId]
    /// All body entities created for this ragdoll (capsules).
    var bodyEntities: [EntityId]
    /// All constraint entities created for this ragdoll (ball-socket joints).
    var constraintEntities: [EntityId]
}
```

### 3) 新增 `RagdollBuildSystem`：从 glb skeleton 生成胶囊刚体 + ball-socket joints

- **File**: `GameEngine_Ver_1/Systems/RagdollBuildSystem.swift` (new)
- **Function**: `RagdollBuildSystem.buildFromGlbSkeleton(world:owner:glbResourceName:originWorld:modelScale:config:)`
- **Input**: `GltfSkeletonLoader.loadSkeletonLinesFromGlb(resourceName:)`
- **Output**: `RagdollComponent`（写入 `world.ragdolls.ragdolls[owner]`）

**核心逻辑（节选）**

```swift
guard let skel = GltfSkeletonLoader.loadSkeletonLinesFromGlb(resourceName: glbResourceName) else {
    return nil
}

// joint positions model -> world
for p in skel.jointPositionsModel {
    jointPosW.append(originWorld + p * modelScale)
}

// For each bone segment parent->child:
let d = p1 - p0
let len = simd_length(d)
if len < config.minBoneLength { continue }

let dir = d / max(1e-8, len)
let center = (p0 + p1) * 0.5
let r = clamp(len * config.radiusScale, config.minRadius, config.maxRadius)
let hh = max(0.01, (len * 0.5) - r)

// Oriented capsule: local +Z aligned to bone direction.
let rot = quatFromTo(from: SIMD3<Float>(0, 0, 1), to: dir)
let body = PhysicsCapsuleBody(
    position: center,
    velocity: .zero,
    rotation: rot,
    angularVelocity: .zero,
    radius: r,
    halfHeight: hh,
    invMass: 1.0,
    invInertia: 1.0
)

// Create ball-socket at parent joint position p0.
_ = addBallSocket(bodyA: parentBodyEntity, bodyB: childBodyEntity, anchorWorld: p0)
```

**BuildConfig 参数（用于“先能看见人形”并避免过密骨头）**

```swift
struct BuildConfig: Equatable {
    var maxBodies: Int = 64
    var minBoneLength: Float = 0.04
    var radiusScale: Float = 0.18
    var minRadius: Float = 0.03
    var maxRadius: Float = 0.10
    var pinRoots: Bool = true
    var jointCompliance: Float = 0
}
```

### 4) DebugDraw：新增关节 anchors 可视化（连线 + 十字）

- **File**: `GameEngine_Ver_1/Systems/PhysicsDebugDrawSystem.swift`
- **Function**: `PhysicsDebugDrawSystem.step(world:config:)`
- **Why**: 当 ragdoll 落地/堆叠时，光看胶囊不容易判断 joint 是否在收敛；anchor 连线能直接显示误差。

**Before**: 仅绘制 sphere/capsule/AABB + velocity vectors。

**After**: 增加 joints 绘制开关与 marker：

```swift
struct Config: Equatable {
    // ...
    var jointsEnabled: Bool = true
    var jointColor: SIMD3<Float> = SIMD3<Float>(0.95, 0.35, 0.15)
    var jointMarkerSize: Float = 0.05
}

if config.jointsEnabled, !world.physics.xpbdBallSocketJoints.isEmpty {
    for (_, j) in world.physics.xpbdBallSocketJoints {
        let pA = a.position + a.rotation.act(j.anchorALocal)
        let pB = b.position + b.rotation.act(j.anchorBLocal)
        verts.append(RenderLineVertex(positionWorld: pA, color: config.jointColor))
        verts.append(RenderLineVertex(positionWorld: pB, color: config.jointColor))
        appendCross(center: (pA + pB) * 0.5,
                    size: config.jointMarkerSize,
                    color: config.jointColor,
                    out: &verts)
    }
}
```

### 5) CubeDemoScene：改为 Phase 3 验证场景（去掉立方体，生成 ragdoll + 地面）

- **File**: `GameEngine_Ver_1/Runtime/CubeDemoScene.swift`
- **Function**: `CubeDemoScene.init()` / `CubeDemoScene.update(...)`
- **Why**: Phase 3 验证需要“干净场景”：网格 + 地面碰撞 + ragdoll debug draw。

**Before (Phase 2 验证)**：创建并渲染 cube；手写 3 节胶囊链 + joints。

**After (Phase 3 验证)**：

```swift
// Add a ground collider for XPBD contacts (so the ragdoll can collide).
let ground = w.createEntity()
w.physics.staticColliders[ground] = StaticColliderComponent(.groundZ0)

// Phase 3 (ragdoll builder): build a capsule+joint rig from the GLB skeleton.
let owner = w.createEntity()
_ = RagdollBuildSystem.buildFromGlbSkeleton(
    world: &w,
    owner: owner,
    glbResourceName: "fbx-nier",
    originWorld: SIMD3<Float>(0.0, 0.0, 1.1),
    modelScale: 1.0,
    config: .init(
        maxBodies: 64,
        minBoneLength: 0.05,
        radiusScale: 0.18,
        minRadius: 0.03,
        maxRadius: 0.10,
        pinRoots: true,
        jointCompliance: 0
    )
)
```

并在 `update()` 里对 debug draw 进行降噪（避免 ragdoll 落地后大量线段影响观测）：

```swift
var cfg = PhysicsDebugDrawSystem.Config()
cfg.sphereSegments = 12 // reduce line count for dense ragdolls
cfg.dynamicSphereEnabled = false
cfg.velocityEnabled = false
cfg.jointsEnabled = false
PhysicsDebugDrawSystem.step(world: &world, config: cfg)
```

> 注：曾出现“关掉 velocity 线但仍显示”的现象，原因是把 `cfg.velocityEnabled = false` 写在 `PhysicsDebugDrawSystem.step(...)` **之后**；已修正为在调用之前设置（如上）。

## How to verify

- 启动应用（当前默认 scene 为 `CubeDemoScene`）。
- 预期看到：
  - 网格
  - 一套由 `fbx-nier.glb` skeleton 自动生成的“人形胶囊骨架”（数量受 `maxBodies` 限制）
  - ragdoll 落地后会堆叠、摆动；如需诊断关节误差，可把 `cfg.jointsEnabled = true` 打开。

