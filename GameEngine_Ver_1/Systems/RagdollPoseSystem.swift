import simd

/// Phase 4: Convert ragdoll rigid body poses into glTF skinning joint matrices.
///
/// Output:
/// - `world.ragdolls.jointMatricesModel[owner]` where matrices are in MODEL space:
///   `jointMatrix[j] = jointGlobalModel[j] * inverseBind[j]`.
enum RagdollPoseSystem {
    static func step(world: inout World) {
        if world.ragdolls.ragdolls.isEmpty { return }

        // Iterate deterministically by entity creation order.
        for owner in world.entities {
            guard let rag = world.ragdolls.ragdolls[owner] else { continue }
            guard rag.state == .ragdoll else { continue }

            let name = rag.glbResourceName

            // Cache skeleton lines (jointParents) + skinning data (inverseBind + restPose).
            let skel: GltfSkeletonLoader.SkeletonLines = {
                if let cached = world.ragdolls.cachedSkeletonLines[name] { return cached }
                let loaded = GltfSkeletonLoader.loadSkeletonLinesFromGlb(resourceName: name)
                let v = loaded ?? .init(jointParents: [], jointPositionsModel: [])
                if loaded != nil { world.ragdolls.cachedSkeletonLines[name] = v }
                return v
            }()
            let skin: GltfSkinningLoader.SkinningData = {
                if let cached = world.ragdolls.cachedSkinningData[name] { return cached }
                let loaded = GltfSkinningLoader.loadSkinningDataFromGlb(resourceName: name)
                let v = loaded ?? .init(jointNodes: [], inverseBindMatrices: [], jointMatricesRestPose: [])
                if loaded != nil { world.ragdolls.cachedSkinningData[name] = v }
                return v
            }()

            guard !skel.jointParents.isEmpty,
                  skin.inverseBindMatrices.count == skel.jointParents.count,
                  skin.jointMatricesRestPose.count == skel.jointParents.count
            else {
                continue
            }

            // Start from rest pose; overwrite joints we can drive from ragdoll bodies.
            var jointMatrices = skin.jointMatricesRestPose
            let invBind = skin.inverseBindMatrices

            // Owner model transform (MODEL->WORLD). We convert ragdoll body WORLD pose into MODEL space.
            let ownerM = (world.transforms[owner] ?? .identity).matrix
            let invOwnerM = simd_inverse(ownerM)

            let jointCount = skel.jointParents.count
            for j in 0..<jointCount {
                guard let bodyEntity = rag.jointToBody[j] else { continue }

                guard let jointWorld = jointWorldPose(world: world, jointIndex: j, jointParents: skel.jointParents, bodyEntity: bodyEntity) else {
                    continue
                }

                // jointGlobalModel = inv(ownerM) * jointGlobalWorld
                let jointGlobalWorld = simd_float4x4.translation(jointWorld.position) * simd_float4x4.rotation(jointWorld.rotation)
                let jointGlobalModel = invOwnerM * jointGlobalWorld

                // jointMatrix = jointGlobalModel * inverseBind
                jointMatrices[j] = jointGlobalModel * invBind[j]
            }

            world.ragdolls.jointMatricesModel[owner] = jointMatrices
        }
    }

    private struct JointPose {
        var position: SIMD3<Float>
        var rotation: simd_quatf
    }

    /// Approximate joint pose from ragdoll bodies:
    /// - Root joints: use the pinned root body's transform.
    /// - Non-root joints: use the bone capsule's "child end" position and capsule rotation.
    private static func jointWorldPose(
        world: World,
        jointIndex: Int,
        jointParents: [Int],
        bodyEntity: EntityId
    ) -> JointPose? {
        if jointIndex < 0 || jointIndex >= jointParents.count { return nil }

        // Root joint: body sits at joint position.
        if jointParents[jointIndex] < 0 {
            let t = world.transforms[bodyEntity] ?? .identity
            return JointPose(position: t.position, rotation: t.rotation)
        }

        // Non-root: body represents the parent->joint bone segment (capsule centered on bone).
        guard let b = world.physics.capsuleBodies[bodyEntity]?.body else { return nil }
        let axis = b.axisWorld
        let halfLen = b.halfHeight + b.radius
        let jointPos = b.position + axis * halfLen
        return JointPose(position: jointPos, rotation: b.rotation)
    }
}

