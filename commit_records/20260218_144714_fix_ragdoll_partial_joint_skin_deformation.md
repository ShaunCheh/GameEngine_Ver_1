20260218_144714_fix_ragdoll_partial_joint_skin_deformation

## Summary

- **Goal**: 修复在 `Nier2BScene` 按 `R` 进入 ragdoll 后，skinned mesh 的某些局部（常见：裙子/头发/辅助骨）出现拉扯、错位的变形问题。
- **Root cause**: `RagdollPoseSystem` 只对 **有 ragdoll body 映射** 的 joint 覆盖 `jointMatrices`，其余 joint 保持 **rest pose 的 global**。当父骨骼被 ragdoll 驱动后，子骨骼若未被驱动就不会随父级一起运动，导致层级断裂而产生局部撕裂/拉伸。
- **Fix**: 在 `RagdollPoseSystem` 中为 **所有 joint** 构建层级一致的 `finalGlobal`：\n
  - 有 body 映射的 joint 使用 ragdoll 驱动的 global（保持你之前的“restRot 基准 + bone direction 对齐”策略）。\n
  - 没有 body 映射的 joint 使用 `restLocal`（rest pose local）从父级传播，这样它们会跟随父级的 ragdoll 运动但保持自身 rest offset。\n
  - 最终统一生成 palette：`jointMatrix[j] = finalGlobal[j] * inverseBind[j]`。

## Changes (before/after)

### 1) Before：只覆盖 driven joints，非 driven joints 仍停留在 rest global（导致层级断裂）

- **File**: `GameEngine_Ver_1/Systems/RagdollPoseSystem.swift`
- **Function**: `RagdollPoseSystem.step(world:)`

```swift
// BEFORE: start from rest pose; overwrite joints we can drive from ragdoll bodies.
// - Consequence: joints without `jointToBody` mapping keep rest *global* transforms,
//   even if their parents are ragdoll-driven -> hierarchy mismatch -> local tearing.
var jointMatrices = skin.jointMatricesRestPose
let invBind = skin.inverseBindMatrices

for j in 0..<jointCount {
    guard let bodyEntity = rag.jointToBody[j] else { continue } // non-driven joints remain rest global

    // Compute jointGlobalModel from ragdoll (MODEL space)...
    let jointGlobalModel = simd_float4x4.translation(jointPosModel) * simd_float4x4.rotation(rot)
    jointMatrices[j] = jointGlobalModel * invBind[j]
}

world.ragdolls.jointMatricesModel[owner] = jointMatrices
```

### 2) After：对所有 joints 构建层级一致的 final globals（driven 覆盖，restLocal 传播）

- **File**: `GameEngine_Ver_1/Systems/RagdollPoseSystem.swift`
- **Function**: `RagdollPoseSystem.step(world:)`

```swift
// AFTER: build a hierarchy-consistent pose for ALL joints.
// - driven joints: use ragdoll-derived global transform (MODEL space)
// - non-driven joints: inherit from parent using restLocal, so they follow parent motion
//   while keeping rest offsets (prevents tearing when we skip tiny clothing/facial bones).

let invBind = skin.inverseBindMatrices
let jointCount = skel.jointParents.count

// 1) Rest globals reconstructed from rest-pose palette + invBind:
// jointMatricesRestPose[j] = restGlobal[j] * invBind[j]
// => restGlobal[j] = jointMatricesRestPose[j] * inverse(invBind[j])
var restGlobal: [simd_float4x4] = []
restGlobal.reserveCapacity(jointCount)
for j in 0..<jointCount {
    restGlobal.append(skin.jointMatricesRestPose[j] * simd_inverse(invBind[j]))
}

// 2) Rest locals (MODEL space): parent^-1 * child.
var restLocal: [simd_float4x4] = Array(repeating: matrix_identity_float4x4, count: jointCount)
for j in 0..<jointCount {
    let p = skel.jointParents[j]
    if p >= 0 && p < jointCount {
        restLocal[j] = simd_inverse(restGlobal[p]) * restGlobal[j]
    } else {
        restLocal[j] = restGlobal[j]
    }
}

// 3) Driven globals from ragdoll bodies (MODEL space).
var drivenGlobal: [simd_float4x4?] = Array(repeating: nil, count: jointCount)
for j in 0..<jointCount {
    guard let bodyEntity = rag.jointToBody[j] else { continue }

    // Convert ragdoll joint WORLD pose -> MODEL space jointPosModel...
    // Rotation mapping stays: restRot baseline + optional bone-direction alignment.
    drivenGlobal[j] = simd_float4x4.translation(jointPosModel) * simd_float4x4.rotation(rot)
}

// 4) Propagate final globals from roots:
// - if driven: preserve driven global exactly
// - else: finalGlobal[child] = finalGlobal[parent] * restLocal[child]
// (Implementation builds children adjacency and runs a BFS from roots.)

// 5) Palette for GPU skinning:
var jointMatrices: [simd_float4x4] = []
jointMatrices.reserveCapacity(jointCount)
for j in 0..<jointCount {
    jointMatrices.append(finalGlobal[j] * invBind[j])
}
world.ragdolls.jointMatricesModel[owner] = jointMatrices
```

### 3) Why it fixes the deformation

- `RagdollBuildSystem` 会通过 `maxBodies` / `minBoneLength` 过滤掉很多“小骨骼”（尤其是衣物、头发、面部、扭转辅助骨）。这些 joint 即使不参与 ragdoll 物理，也必须在 skinning 时**跟随父级**。\n
- 这次改动用 `restLocal` 传播保证了：**父骨骼被 ragdoll 驱动时，未驱动的子骨骼会随父级一起动**，从而避免“父动子不动”的层级断裂。

## How to verify

1) 运行 `Nier2BScene`，按 `R` 进入 ragdoll。\n
2) 观察之前出现局部拉扯/错位的区域（常见：裙子/头发/附件）。\n
3) 预期：这些区域不再出现明显撕裂式变形（仍可能存在少量 twist/roll 方向的细微扭曲，属于后续单独优化点）。\n

