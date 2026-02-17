20260217_234535_fix_ragdoll_skinning_binding_basis

## Summary

- **Problem**: Phase 4 中 ragdoll 驱动 `fbx-nier` skinning 时，模型出现“乱绑/乱扭”的严重变形。
- **Root cause**: 在 `RagdollPoseSystem` 里把 **ragdoll 胶囊刚体的旋转**（`capsule.rotation`）直接当作 **glTF joint 的旋转基准**，两者局部坐标系/roll-twist 基准不一致，导致 jointMatrix 的旋转部分错误，mesh 被错误扭转。
- **Fix**: 改为“**位置来自 ragdoll，旋转以 glTF rest pose 为基准**”，并可选做骨段方向对齐：
  - joint position：ragdoll joint world → MODEL space
  - joint rotation：从 rest pose 的 `jointMatricesRestPose` + `inverseBind` 反推出 `jointGlobalRest` 的旋转作为基准；然后（可选）把 rest 骨段方向旋到 ragdoll 骨段方向（delta * restRot）。

## Changes (before/after)

### 1) `RagdollPoseSystem`：不要直接使用 capsule.rotation 作为 joint rotation

- **File**: `GameEngine_Ver_1/Systems/RagdollPoseSystem.swift`
- **Function**: `RagdollPoseSystem.step(world:)`

#### Before (错误做法：直接把 ragdoll capsule rotation 当作 joint rotation)

```swift
// ragdoll joint pose (WORLD)
let jointGlobalWorld =
    simd_float4x4.translation(jointWorld.position) * simd_float4x4.rotation(jointWorld.rotation)

// Convert to MODEL
let jointGlobalModel = invOwnerM * jointGlobalWorld

// jointMatrix = jointGlobalModel * inverseBind
jointMatrices[j] = jointGlobalModel * invBind[j]
```

> 注：`jointWorld.rotation` 在非 root joint 时来自 `PhysicsCapsuleBody.rotation`，它表达的是“胶囊轴向对齐骨段方向”的旋转，不等价于 glTF joint 的 TRS 旋转基准。

#### After (修复做法：joint 位置来自 ragdoll，旋转以 rest pose 为基准 + 骨段方向对齐)

```swift
// Convert ragdoll joint position into MODEL space.
let jointPosModel4 = invOwnerM * SIMD4<Float>(jointWorld.position.x, jointWorld.position.y, jointWorld.position.z, 1)
let jointPosModel = SIMD3<Float>(jointPosModel4.x, jointPosModel4.y, jointPosModel4.z)

// Reconstruct rest joint global rotation from restPose joint matrices:
// jointMatricesRestPose[j] = jointGlobalRest[j] * invBind[j]
// => jointGlobalRest[j] = jointMatricesRestPose[j] * inverse(invBind[j])
let restGlobal = skin.jointMatricesRestPose[j] * simd_inverse(invBind[j])
let restRot = rotationFromMatrix(restGlobal)

// Use rest rotation as baseline; optionally align bone direction.
var rot = restRot
if let aligned = alignedRotationModel(/* ... */) {
    rot = aligned
}

let jointGlobalModel = simd_float4x4.translation(jointPosModel) * simd_float4x4.rotation(rot)
jointMatrices[j] = jointGlobalModel * invBind[j]
```

### 2) 新增辅助函数：从 rest pose 反推出 joint global rotation，并做骨段方向对齐

- **File**: `GameEngine_Ver_1/Systems/RagdollPoseSystem.swift`
- **New helpers**:
  - `rotationFromMatrix(_:)`
  - `alignedRotationModel(...)`
  - `jointWorldPosOnly(...)`
  - `quatFromTo(from:to:)`

#### `rotationFromMatrix(_:)`（从 jointGlobalRest 的矩阵取旋转）

```swift
private func rotationFromMatrix(_ m: simd_float4x4) -> simd_quatf {
    let r3 = simd_float3x3(columns: (
        SIMD3<Float>(m.columns.0.x, m.columns.0.y, m.columns.0.z),
        SIMD3<Float>(m.columns.1.x, m.columns.1.y, m.columns.1.z),
        SIMD3<Float>(m.columns.2.x, m.columns.2.y, m.columns.2.z)
    ))
    return simd_normalize(simd_quatf(r3))
}
```

#### `alignedRotationModel(...)`（把 rest 骨段方向旋到 ragdoll 骨段方向）

```swift
// Rest bone direction (MODEL): parent -> joint.
let dirRest = normalize(restPos[j] - restPos[p])

// Ragdoll bone direction (MODEL): parent -> joint (ragdoll joint positions, converted from WORLD by invOwnerM).
let dirRag = normalize(jointModel - parentModel)

// delta maps rest direction to ragdoll direction.
let delta = quatFromTo(from: dirRest, to: dirRag)
return normalize(delta * restRotGlobal)
```

## Why this fixes deformation (mechanics)

- `inverseBindMatrices` 定义了“**以 glTF bind/rest pose 为参考**”的反绑定空间。
- 若 `jointGlobalModel` 的旋转基准和 glTF joint 的轴系不一致（例如直接使用 capsule 的轴向旋转），则
  \[
  jointMatrix = jointGlobalModel * inverseBind
  \]
  里 `jointGlobalModel` 的旋转会在错误的局部坐标系中作用，导致 skinning 变形不可控。
- 修复后使用 `restRot` 作为 joint 旋转基准，与 `inverseBind` 的参考 pose 一致；再通过“方向对齐 delta”只引入必要的摆动方向变化，避免随机 twist。

