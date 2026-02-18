20260218_181414_fix_ragdoll_joint_position_bias_from_capsule_minRadius

## Summary

- **Issue**: 在 `Nier2BScene` 按 `R` 进入 ragdoll 后，skinned mesh 相比初始姿态出现了“整体略往 +Z/+Y 偏移”，同时又有一部分看起来没有同步移动，导致视觉很怪。
- **Root cause**: `RagdollPoseSystem` 从 ragdoll 胶囊刚体反推 joint 位置时，对非 root joint 使用了：
  - `jointPos = capsuleCenter + axis * (halfHeight + radius)`
  - 但 ragdoll 构建时会对短骨骼把 `radius` clamp 到 `minRadius`（本工程默认 `minRadius=0.03`），从而使 `(halfHeight + radius)` **大于真实骨骼半长**，导致 joint 位置被“顶出去”一个近似常量偏差（日志中观测到 `maxPosErr≈0.03`）。
- **Fix**: 在 `RagdollBuildSystem` 构建 ragdoll 时记录每个 joint 的**真实骨骼半长（world space）**，并在 `RagdollPoseSystem` 里优先使用该半长来计算 joint 端点位置，避免 `minRadius` 引入的位置偏差。
- **Also added**: 一次性 DEBUG 诊断日志（`[RagdollPoseDiag]`）用于快速确认偏差量级、root 是否偏移、以及 rest pose 是否包含 scale。

## Evidence (log)

进入 ragdoll 后打印的一次性诊断日志（关键是 `maxPosErr` 正好接近 `minRadius=0.03`）：

```text
[RagdollPoseDiag] owner=EntityId(7) joints=198 driven=193 maxPosErr=0.030000025 rootMaxPosErr=4.2351647e-22 maxRestScaleDev=2.1457672e-06
```

## Changes (before/after)

### 1) 记录“真实骨骼半长”：在 `RagdollComponent` 增加 joint -> boneHalfLength 的映射

- **File**: `GameEngine_Ver_1/World/RagdollStore.swift`
- **Type**: `RagdollComponent`

**After (new)**

```15:58:GameEngine_Ver_1/World/RagdollStore.swift
struct RagdollComponent: Equatable {
    // ...
    /// Mapping: glTF joint index -> (parent->joint) bone half-length in WORLD space.
    ///
    /// Why:
    /// - For very short bones, our ragdoll capsule geometry may clamp radius to `minRadius`,
    ///   making `halfHeight + radius` larger than the true bone half-length.
    /// - When converting capsule pose back into joint positions for skinning, we must use the true bone length
    ///   (from the skeleton), not the capsule's geometric endcap distance, otherwise joints can shift by ~minRadius.
    ///
    /// Only meaningful for non-root joints.
    var jointToBoneHalfLengthWorld: [Int: Float]

    init(
        glbResourceName: String,
        state: RagdollState = .ragdoll,
        jointToBody: [Int: EntityId],
        jointToBoneHalfLengthWorld: [Int: Float] = [:],
        bodyEntities: [EntityId],
        constraintEntities: [EntityId]
    ) {
        // ...
        self.jointToBoneHalfLengthWorld = jointToBoneHalfLengthWorld
    }
}
```

### 2) 构建阶段计算并保存 bone half-length（world space）

- **File**: `GameEngine_Ver_1/Systems/RagdollBuildSystem.swift`
- **Function**: `RagdollBuildSystem.buildFromGlbSkeleton(world:owner:glbResourceName:originWorld:basisRotationWorld:modelScale:config:)`

**Before**

```swift
// Only stores jointToBody. Joint position reconstruction later uses capsule geometry:
// halfLen = capsule.halfHeight + capsule.radius
```

**After**

```75:186:GameEngine_Ver_1/Systems/RagdollBuildSystem.swift
        // Create pinned root bodies and then walk the tree to create bone capsules.
        var jointToBody: [Int: EntityId] = [:]
        jointToBody.reserveCapacity(min(jointCount, config.maxBodies))
        var jointToBoneHalfLengthWorld: [Int: Float] = [:]
        jointToBoneHalfLengthWorld.reserveCapacity(min(jointCount, config.maxBodies))
        // ...
                let len = simd_length(d)
                if len < config.minBoneLength { continue }
                // ...
                let r = clamp(len * config.radiusScale, config.minRadius, config.maxRadius)
                let hh = max(0.01, (len * 0.5) - r)
                let boneHalfLenWorld = len * 0.5
                // ...
                jointToBody[childJoint] = childBodyEntity
                jointToBoneHalfLengthWorld[childJoint] = boneHalfLenWorld
        // ...
        let comp = RagdollComponent(glbResourceName: glbResourceName,
                                   state: .ragdoll,
                                   jointToBody: jointToBody,
                                   jointToBoneHalfLengthWorld: jointToBoneHalfLengthWorld,
                                   bodyEntities: bodyEntities,
                                   constraintEntities: constraintEntities)
```

### 3) skinning 反推 joint 位置：优先使用真实骨骼半长，而不是胶囊端点距离

- **File**: `GameEngine_Ver_1/Systems/RagdollPoseSystem.swift`
- **Function**: `RagdollPoseSystem.step(world:)`
- **Helper**: `jointWorldPose(...)`, `jointWorldPosOnly(...)`

**Before（问题点）**

```swift
// Non-root joint:
let halfLen = capsule.halfHeight + capsule.radius
jointPos = capsule.position + axis * halfLen
// If radius is clamped to minRadius, this becomes a constant bias for short bones.
```

**After**

```76:120:GameEngine_Ver_1/Systems/RagdollPoseSystem.swift
            for j in 0..<jointCount {
                guard let bodyEntity = rag.jointToBody[j] else { continue }

                let boneHalfLenW = rag.jointToBoneHalfLengthWorld[j]
                guard let jointWorld = jointWorldPose(world: world,
                                                      jointIndex: j,
                                                      jointParents: skel.jointParents,
                                                      bodyEntity: bodyEntity,
                                                      boneHalfLengthWorld: boneHalfLenW) else { continue }
                // ...
            }
```

```225:249:GameEngine_Ver_1/Systems/RagdollPoseSystem.swift
    private static func jointWorldPose(
        world: World,
        jointIndex: Int,
        jointParents: [Int],
        bodyEntity: EntityId,
        boneHalfLengthWorld: Float?
    ) -> JointPose? {
        // ...
        guard let b = world.physics.capsuleBodies[bodyEntity]?.body else { return nil }
        let axis = b.axisWorld
        let halfLen = boneHalfLengthWorld ?? (b.halfHeight + b.radius)
        let jointPos = b.position + axis * halfLen
        return JointPose(position: jointPos, rotation: b.rotation)
    }
```

```341:356:GameEngine_Ver_1/Systems/RagdollPoseSystem.swift
private func jointWorldPosOnly(
    world: World,
    jointIndex: Int,
    jointParents: [Int],
    bodyEntity: EntityId,
    boneHalfLengthWorld: Float?
) -> SIMD3<Float>? {
    // ...
    guard let b = world.physics.capsuleBodies[bodyEntity]?.body else { return nil }
    let axis = b.axisWorld
    let halfLen = boneHalfLengthWorld ?? (b.halfHeight + b.radius)
    return b.position + axis * halfLen
}
```

### 4)（辅助定位/稳定性）一次性诊断日志与更稳的 TRS 提取

- **File**: `GameEngine_Ver_1/Systems/RagdollPoseSystem.swift`
- **Function**: `RagdollPoseSystem.step(world:)`
- **Helper**: `basisFromMatrix(_:)`

**After (new)**

```8:12:GameEngine_Ver_1/Systems/RagdollPoseSystem.swift
enum RagdollPoseSystem {
#if DEBUG
    /// One-time log guard per owner to help diagnose unexpected skin offsets on ragdoll entry.
    private static var didLogDiagnosticsOnce: Set<EntityId> = []
#endif
```

```188:215:GameEngine_Ver_1/Systems/RagdollPoseSystem.swift
                print("[RagdollPoseDiag] owner=\\(owner)"
                      + " joints=\\(jointCount)"
                      + " driven=\\(drivenCount)"
                      + " maxPosErr=\\(maxPosErr)"
                      + " rootMaxPosErr=\\(rootMaxPosErr)"
                      + " maxRestScaleDev=\\(maxScaleDev)")
```

```252:284:GameEngine_Ver_1/Systems/RagdollPoseSystem.swift
private func basisFromMatrix(_ m: simd_float4x4) -> OrthonormalBasis {
    // Extract scale from columns, orthonormalize, then build a stable rotation quat.
    // (Useful if a joint's rest pose contains non-uniform scale.)
    // ...
}
```

## Result

按 `R` 进入 ragdoll 后，mesh 不再出现“整体轻微偏移但局部没跟随”的怪异视觉；日志中 `maxPosErr≈minRadius` 的特征偏差被消除。 

