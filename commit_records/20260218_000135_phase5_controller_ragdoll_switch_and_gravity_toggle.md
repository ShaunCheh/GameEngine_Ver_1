20260218_000135_phase5_controller_ragdoll_switch_and_gravity_toggle

## Summary

- **Goal (Phase 5)**: 在 `Nier2BScene` 中实现 **controller ↔ ragdoll** 切换，并提供一个快捷开关控制 ragdoll 是否受重力影响（便于调试与演示）。
- **Result**:
  - `Nier2BScene` 新增按键：
    - `R`（keyCode=15）：切换角色 `characterEntity` 的 ragdoll 状态（创建/销毁 ragdoll bodies + 约束，并启用/禁用 third-person controller）。
    - `G`（keyCode=5）：在 ragdoll 开启时切换 `world.physics.xpbdGravity`（`.zero` ↔ `(0,0,-9.8)`）。
  - ragdoll 不再是“init 时常驻旁边一套”，而是绑定在 `characterEntity` 上按需构建。
  - `RagdollBuildSystem` 增加 `basisRotationWorld` 参数：构建 ragdoll 时可对齐角色当前朝向（减少切换时姿态错位）。

## Changes (before/after)

### 1) `Nier2BScene`: 移除 Phase 4 的常驻 side-by-side ragdoll（改为 Phase 5 切换）

- **File**: `GameEngine_Ver_1/Runtime/Nier2BScene.swift`
- **Function**: `init()`

**Before**（Phase 4：启动时固定生成一套 ragdollOwner + skinned mesh）

```swift
// Phase 4: build a separate ragdoll-driven skinned mesh for validation (side-by-side with the controller character).
do {
    w.physics.xpbdJointIterations = 24
    let origin = SIMD3<Float>(0.0, 2.2, 1.1)
    let ragdollOwner = w.createEntity()
    w.transforms[ragdollOwner] = Transform(position: origin)
    w.renderables[ragdollOwner] = RenderableComponent(/* glb + restPose */)
    _ = RagdollBuildSystem.buildFromGlbSkeleton(/* owner: ragdollOwner, freezeBodies: true, ... */)
}
```

**After**（Phase 5：不常驻，改为按键切换绑定到 `characterEntity`）

```swift
// Phase 5 will toggle ragdoll on the character entity (no always-on side rig here).
```

### 2) `Nier2BScene`: 新增按键 `R`（启用/退出 ragdoll）与 `G`（切换重力）

- **File**: `GameEngine_Ver_1/Runtime/Nier2BScene.swift`
- **Function**: `update(input:viewportRectPxTopLeft:)`（macOS 键盘边沿触发区）

**After**（新增）

```swift
// Toggle ragdoll on the CHARACTER entity: press 'R' (keyCode=15).
let toggleRagdollKeyCode = 15
if input.pressedKeys.contains(toggleRagdollKeyCode), !prevKeys.contains(toggleRagdollKeyCode) {
    if isCharacterRagdollEnabled { exitCharacterRagdoll() } else { enterCharacterRagdoll() }
}

// Toggle ragdoll gravity: press 'G' (keyCode=5).
let toggleRagdollGravityKeyCode = 5
if input.pressedKeys.contains(toggleRagdollGravityKeyCode), !prevKeys.contains(toggleRagdollGravityKeyCode) {
    if isCharacterRagdollEnabled {
        let g = world.physics.xpbdGravity
        let isZero = simd_length_squared(g) < 1e-8
        world.physics.xpbdGravity = isZero ? SIMD3<Float>(0, 0, -9.8) : .zero
    }
}
```

### 3) `Nier2BScene`: 实现切换逻辑（创建/销毁 ragdoll，禁用/启用 controller）

- **File**: `GameEngine_Ver_1/Runtime/Nier2BScene.swift`
- **New helpers**:
  - `isCharacterRagdollEnabled`
  - `destroyRagdoll(owner:)`
  - `enterCharacterRagdoll()`
  - `exitCharacterRagdoll()`

**After（关键逻辑节选）**

```swift
private func enterCharacterRagdoll() {
    // Disable controller so gameplay no longer modifies the sphere body.
    if var c = world.physics.thirdPersonControllers[characterEntity] {
        c.enabled = false
        world.physics.thirdPersonControllers[characterEntity] = c
    }

    // Clear any old ragdoll for this owner.
    destroyRagdoll(owner: characterEntity)

    // Start with no gravity by default; press 'G' to enable.
    world.physics.xpbdGravity = .zero
    world.physics.xpbdJointIterations = 24

    // Align ragdoll to current character pose.
    let origin = objectPosition
    let basis = objectOrientation

    _ = RagdollBuildSystem.buildFromGlbSkeleton(
        world: &world,
        owner: characterEntity,
        glbResourceName: "fbx-nier",
        originWorld: origin,
        basisRotationWorld: basis,
        config: .init(maxBodies: 198, freezeBodies: false /* dynamic bodies */, pinRoots: true)
    )
}

private func exitCharacterRagdoll() {
    destroyRagdoll(owner: characterEntity)
    world.physics.xpbdGravity = SIMD3<Float>(0, 0, -9.8) // restore default
    if var c = world.physics.thirdPersonControllers[characterEntity] {
        c.enabled = true
        world.physics.thirdPersonControllers[characterEntity] = c
    }
}
```

### 4) 第三人称更新：ragdoll 开启时不再推进角色移动（仅更新相机）

- **File**: `GameEngine_Ver_1/Runtime/Nier2BScene.swift`
- **Function**: `updateThirdPerson(input:dt:)`

**After**（新增早退）

```swift
if isCharacterRagdollEnabled {
    let pivot = thirdRig.pivot(for: objectPosition, worldUp: worldUp)
    thirdRig.step(pivot: pivot, dt: dt, worldUp: worldUp)
    return
}
```

### 5) `RagdollBuildSystem`: 支持按角色朝向构建（basisRotationWorld）

- **File**: `GameEngine_Ver_1/Systems/RagdollBuildSystem.swift`
- **Function**: `buildFromGlbSkeleton(...)`
- **Why**: 切换到 ragdoll 时，把 ragdoll 的初始 pose 直接对齐当前角色朝向，避免“骨架方向与角色 mesh 初始方向不一致”造成的突兀错位。

**Before**

```swift
static func buildFromGlbSkeleton(
    world: inout World,
    owner: EntityId,
    glbResourceName: String,
    originWorld: SIMD3<Float>,
    modelScale: Float = 1.0,
    config: BuildConfig = .init()
) -> RagdollComponent?
```

```swift
jointPosW.append(originWorld + p * modelScale)
// root rotation hard-coded to identity
rotation: simd_quatf(angle: 0, axis: SIMD3<Float>(0, 0, 1)),
```

**After**

```swift
static func buildFromGlbSkeleton(
    world: inout World,
    owner: EntityId,
    glbResourceName: String,
    originWorld: SIMD3<Float>,
    basisRotationWorld: simd_quatf = simd_quatf(angle: 0, axis: SIMD3<Float>(0, 0, 1)),
    modelScale: Float = 1.0,
    config: BuildConfig = .init()
) -> RagdollComponent?
```

```swift
jointPosW.append(originWorld + basisRotationWorld.act(p * modelScale))
// root rotation aligned to basisRotationWorld
rotation: basisRotationWorld,
```

### 6) 调用点更新：显式传入 basisRotationWorld（保持一致）

- **File**: `GameEngine_Ver_1/Runtime/CubeDemoScene.swift`
- **Call**: `RagdollBuildSystem.buildFromGlbSkeleton(...)`

**After**

```swift
basisRotationWorld: simd_quatf(angle: 0, axis: SIMD3<Float>(0, 0, 1)),
```

## How to verify

- 运行 `Nier2BScene`：
  - 按 `R`：角色进入 ragdoll（默认无重力，便于观察 skinning/绑定）
  - 按 `G`：ragdoll 在“冻结重力/开启重力”间切换
  - 再按 `R`：退出 ragdoll，回到第三人称控制

