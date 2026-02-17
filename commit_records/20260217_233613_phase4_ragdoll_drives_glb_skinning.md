20260217_233613_phase4_ragdoll_drives_glb_skinning

## Summary

- **Goal (Phase 4)**: 由 ragdoll 的刚体姿态生成 `jointMatrices`，驱动 `fbx-nier.glb` 的 GPU skinning，让网格随 ragdoll 变形。
- **Result**:
  - 新增 `RagdollPoseSystem`：每帧计算 `jointMatrix[j] = jointGlobalModel[j] * inverseBind[j]`，写入 `world.ragdolls.jointMatricesModel[owner]`。
  - 渲染链路打通：`RenderGatherSystem` 把 palette 注入 `RenderItem`，`Renderer` 优先使用显式 `jointMatricesModel`（否则才用 `.restPose`）。
  - 验证场景：
    - `CubeDemoScene`：渲染 `fbx-nier`，并用 ragdoll 生成的 palette 驱动 skinning。
    - `Nier2BScene`：在可控角色旁边生成一套“ragdollOwner + skinned mesh”做 side-by-side 验证。
  - 增强可控性：增加 `freezeBodies=true`，可让 ragdoll **保持初始形态**（kinematic），不再自然下落。

## Changes (before/after)

### 1) World ragdoll store：保存每帧 jointMatrices + 资源缓存

- **File**: `GameEngine_Ver_1/World/RagdollStore.swift`
- **Type**: `RagdollStore`
- **Why**:
  - Phase 4 需要把“每帧计算出的关节调色板”挂在 World 上，供渲染系统读取。
  - 同时缓存 glb skeleton/skin 数据，避免每帧解析 GLB。

**Before**

```swift
struct RagdollStore {
    var ragdolls: [EntityId: RagdollComponent] = [:]
}
```

**After**

```swift
import simd

struct RagdollStore {
    var ragdolls: [EntityId: RagdollComponent] = [:]

    // Phase 4 (ragdoll drives skin): per-owner computed joint matrices (MODEL space).
    // Renderer consumes `jointMatrix[j] = jointGlobalModel[j] * inverseBind[j]`.
    var jointMatricesModel: [EntityId: [simd_float4x4]] = [:]

    // Caches to avoid re-parsing GLB each frame.
    var cachedSkeletonLines: [String: GltfSkeletonLoader.SkeletonLines] = [:]
    var cachedSkinningData: [String: GltfSkinningLoader.SkinningData] = [:]
}
```

### 2) 新增 `RagdollPoseSystem`：ragdoll → jointMatricesModel

- **File**: `GameEngine_Ver_1/Systems/RagdollPoseSystem.swift` (new)
- **Function**: `RagdollPoseSystem.step(world:)`
- **Why**: 由 ragdoll 刚体姿态生成 glTF skinning 所需的 `jointMatrices`（MODEL space）。

**核心逻辑（节选）**

```swift
// Start from rest pose; overwrite joints we can drive from ragdoll bodies.
var jointMatrices = skin.jointMatricesRestPose
let invBind = skin.inverseBindMatrices

// Owner model transform (MODEL->WORLD). Convert jointWorld to jointModel.
let ownerM = (world.transforms[owner] ?? .identity).matrix
let invOwnerM = simd_inverse(ownerM)

for j in 0..<jointCount {
    guard let bodyEntity = rag.jointToBody[j] else { continue }
    guard let jointWorld = jointWorldPose(...) else { continue }

    let jointGlobalWorld = simd_float4x4.translation(jointWorld.position)
                       * simd_float4x4.rotation(jointWorld.rotation)
    let jointGlobalModel = invOwnerM * jointGlobalWorld

    jointMatrices[j] = jointGlobalModel * invBind[j]
}

world.ragdolls.jointMatricesModel[owner] = jointMatrices
```

> 注：目前 joint pose 是“近似映射”（root 用 root body，非 root 用骨段胶囊的 child-end + 胶囊旋转）。这足以打通 Phase 4 渲染链路，后续可再精确到 joint-local 累积。

### 3) RenderItem：允许携带显式 jointMatricesModel（关闭 Equatable 约束）

- **File**: `GameEngine_Ver_1/Rendering/Renderer.swift`
- **Type**: `RenderItem`
- **Why**: `jointMatricesModel` 是每帧变化的大数组，不适合走 `Equatable`/diff；并且 Renderer 需要优先使用它来替代 `.restPose`。

**Before**

```swift
struct RenderItem: Equatable {
    var mesh: RenderMeshResource
    var shading: MeshShadingMode
    var modelMatrix: simd_float4x4
    var skinningMode: RenderSkinningMode
    // ...
}
```

**After**

```swift
struct RenderItem {
    var mesh: RenderMeshResource
    var shading: MeshShadingMode
    var modelMatrix: simd_float4x4
    var skinningMode: RenderSkinningMode
    // Phase 4: explicit palette.
    var jointMatricesModel: [simd_float4x4]?
    // ...
}
```

### 4) Renderer：优先使用显式 palette；否则使用 rest pose

- **File**: `GameEngine_Ver_1/Rendering/Renderer.swift`
- **Function**: `Renderer.drawFrame(frame:)` 中 item 绘制分支
- **Why**: Phase 4 需要让 skinned pipeline 使用 ragdoll 计算出的 palette。

**Before**（只要 `skinningMode != .none` 就用 rest pose）

```swift
let isSkinned: Bool = {
    guard item.skinningMode != .none else { return false }
    if case .glb = item.mesh { return true }
    return false
}()

if isSkinned {
    let mats = getOrLoadRestPoseJointMatrices(item.mesh)
    bindDynamicJointMatrices(mats, encoder: enc, at: 3)
}
```

**After**（显式 palette 优先）

```swift
let skinMats: [simd_float4x4]? = {
    if let explicit = item.jointMatricesModel { return explicit }
    if item.skinningMode == .restPose { return getOrLoadRestPoseJointMatrices(item.mesh) }
    return nil
}()

let isSkinned: Bool = {
    guard skinMats != nil else { return false }
    if case .glb = item.mesh { return true }
    return false
}()

if isSkinned {
    bindDynamicJointMatrices(skinMats ?? [matrix_identity_float4x4], encoder: enc, at: 3)
}
```

### 5) RenderGatherSystem：把 World 的 jointMatricesModel 注入 RenderItem

- **File**: `GameEngine_Ver_1/Systems/RenderGatherSystem.swift`
- **Function**: `gatherRenderItems(from:)`

**Before**

```swift
out.append(RenderItem(
    mesh: r.mesh,
    shading: r.shading,
    modelMatrix: t.matrix,
    skinningMode: r.skinningMode,
    debugDrawAxes: r.debugDrawAxes,
    debugDrawSkeleton: r.debugDrawSkeleton
))
```

**After**

```swift
let jointMats = world.ragdolls.jointMatricesModel[id]
out.append(RenderItem(
    mesh: r.mesh,
    shading: r.shading,
    modelMatrix: t.matrix,
    skinningMode: r.skinningMode,
    jointMatricesModel: jointMats,
    debugDrawAxes: r.debugDrawAxes,
    debugDrawSkeleton: r.debugDrawSkeleton
))
```

### 6) CubeDemoScene：渲染 `fbx-nier` 并由 ragdoll palette 驱动 skinning

- **File**: `GameEngine_Ver_1/Runtime/CubeDemoScene.swift`
- **Functions**: `init()`, `update(...)`
- **Why**: 作为 Phase 4 最小验证场景。

**Before**：只生成 ragdoll（debug draw），不渲染/驱动 glb skinning。

**After**（节选）

```swift
// More constraints -> more iterations for stability.
w.physics.xpbdJointIterations = 24

let owner = w.createEntity()
w.transforms[owner] = Transform(position: origin)
w.renderables[owner] = RenderableComponent(
    mesh: .glb(name: "fbx-nier"),
    shading: .litLambert,
    skinningMode: .restPose, // will be overridden by `RagdollPoseSystem` jointMatrices when available
    debugDrawSkeleton: true
)

_ = RagdollBuildSystem.buildFromGlbSkeleton(... maxBodies: 198, freezeBodies: true, ...)
```

并在每帧更新时计算 palette：

```swift
WorldXPBDPhysicsSystem.step(world: &world, dt: 1.0 / 60.0)
RagdollPoseSystem.step(world: &world)
```

### 7) Nier2BScene：旁边生成 ragdollOwner + skinned mesh，并接入 `RagdollPoseSystem`

- **File**: `GameEngine_Ver_1/Runtime/Nier2BScene.swift`
- **Functions**: `init()`, `update(...)`
- **Why**: 在主场景中 side-by-side 验收 Phase 4（不影响原第三人称角色）。

**After（节选）**

```swift
let origin = SIMD3<Float>(0.0, 2.2, 1.1)
let ragdollOwner = w.createEntity()
w.transforms[ragdollOwner] = Transform(position: origin)
w.renderables[ragdollOwner] = RenderableComponent(
    mesh: .glb(name: "fbx-nier"),
    shading: objectShading,
    skinningMode: .restPose,
    debugDrawSkeleton: true
)
_ = RagdollBuildSystem.buildFromGlbSkeleton(... maxBodies: 198, freezeBodies: true, ...)
```

并在 update 里：

```swift
WorldXPBDPhysicsSystem.step(world: &world, dt: dt)
RagdollPoseSystem.step(world: &world)
```

### 8) Freeze：保持初始形态（不自然下落）

#### 8.1 Builder 增加 `freezeBodies`

- **File**: `GameEngine_Ver_1/Systems/RagdollBuildSystem.swift`
- **Type**: `BuildConfig`

**Before**：只有 `pinRoots`，非 root 默认 dynamic（`invMass=1`）。

**After**：

```swift
var freezeBodies: Bool = false
// ...
let invMass: Float = config.freezeBodies ? 0.0 : 1.0
let invInertia: Float = config.freezeBodies ? 0.0 : 1.0
```

#### 8.2 XPBD：kinematic 不做接触投影

- **File**: `GameEngine_Ver_1/Systems/WorldXPBDPhysicsSystem.swift`
- **Function**: `substep(world:dt:)`

**Before**

```swift
solveStaticContacts(body: &b, colliders: ...)
```

**After**

```swift
if b.invMass > 0 {
    solveStaticContacts(body: &b, colliders: ...)
}
```

### 9) 默认启动 Scene 切回 Nier2BScene

- **File**: `GameEngine_Ver_1/Runtime/EngineRuntime.swift`
- **Field**: `demoScene`

**Before**

```swift
private let demoScene = CubeDemoScene()
```

**After**

```swift
private let demoScene = Nier2BScene()
```

## How to verify

- 启动应用（现在默认 `Nier2BScene`）：
  - 原可控角色仍按原逻辑渲染（rest pose skinning）。
  - 在旁边会看到一套 `fbx-nier` 模型被 ragdoll 计算出的 `jointMatrices` 驱动（Phase 4）。
  - 因为 `freezeBodies: true`，ragdoll 会保持初始形态，不会自然下落（便于观察 skinning）。

