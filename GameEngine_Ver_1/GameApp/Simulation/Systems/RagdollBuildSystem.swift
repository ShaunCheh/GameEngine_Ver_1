import simd

/// Phase 3: Build a ragdoll rig (capsule bodies + ball-socket joints) from glTF skeleton data.
///
/// Implementation notes:
/// - Uses `GltfSkeletonLoader.SkeletonLines` (jointParents + jointPositionsModel).
/// - Creates one capsule rigid body per non-root joint (representing the bone from parent->joint).
/// - Creates a pinned "root body" for each root joint to anchor the hierarchy (configurable).
enum RagdollBuildSystem {
    struct BuildConfig: Equatable {
        /// Limit to avoid drawing/solving hundreds of tiny finger bones.
        var maxBodies: Int = 64
        /// Ignore bone segments shorter than this (model space scaled to world).
        var minBoneLength: Float = 0.04
        /// Radius = clamp(boneLength * radiusScale, minRadius, maxRadius).
        var radiusScale: Float = 0.18
        var minRadius: Float = 0.03
        var maxRadius: Float = 0.10
        /// If true, root joints are pinned (invMass=0) for stable debug viewing.
        var pinRoots: Bool = true
        /// If true, all ragdoll bodies are built as kinematic (no gravity / no physics motion).
        /// This keeps the rig in its initial pose for debugging and skinning validation.
        var freezeBodies: Bool = false
        /// Compliance for joints (0 = rigid).
        var jointCompliance: Float = 0
    }

    /// Builds a ragdoll and stores it on `owner` as a `RagdollComponent`.
    @discardableResult
    static func buildFromGlbSkeleton(
        world: inout World,
        assets: AssetManager,
        owner: EntityId,
        glbResourceName: String,
        originWorld: SIMD3<Float>,
        basisRotationWorld: simd_quatf = simd_quatf(angle: 0, axis: SIMD3<Float>(0, 0, 1)),
        modelScale: Float = 1.0,
        config: BuildConfig = .init()
    ) -> RagdollComponent? {
        guard let skel = assets.getOrLoadSkeletonLines(resourceName: glbResourceName) else {
            return nil
        }

        let jointCount = skel.jointParents.count
        guard jointCount > 0, skel.jointPositionsModel.count == jointCount else { return nil }

        // Convert joint positions from model space to world space.
        var jointPosW: [SIMD3<Float>] = []
        jointPosW.reserveCapacity(jointCount)
        for p in skel.jointPositionsModel {
            jointPosW.append(originWorld + basisRotationWorld.act(p * modelScale))
        }

        // Build children adjacency in joint space.
        var children: [[Int]] = Array(repeating: [], count: jointCount)
        var roots: [Int] = []
        roots.reserveCapacity(4)
        for j in 0..<jointCount {
            let p = skel.jointParents[j]
            if p >= 0 && p < jointCount {
                children[p].append(j)
            } else {
                roots.append(j)
            }
        }

        // Prioritize major bones by sorting children of each joint by segment length (desc).
        for p in 0..<jointCount {
            children[p].sort { a, b in
                let la = simd_length(jointPosW[a] - jointPosW[p])
                let lb = simd_length(jointPosW[b] - jointPosW[p])
                return la > lb
            }
        }

        // Create pinned root bodies and then walk the tree to create bone capsules.
        var jointToBody: [Int: EntityId] = [:]
        jointToBody.reserveCapacity(min(jointCount, config.maxBodies))
        var jointToBoneHalfLengthWorld: [Int: Float] = [:]
        jointToBoneHalfLengthWorld.reserveCapacity(min(jointCount, config.maxBodies))

        var bodyEntities: [EntityId] = []
        bodyEntities.reserveCapacity(min(jointCount, config.maxBodies))
        var constraintEntities: [EntityId] = []
        constraintEntities.reserveCapacity(min(jointCount, config.maxBodies))

        func makeBodyEntity(body: PhysicsCapsuleBody) -> EntityId {
            let e = world.createEntity()
            world.physics.capsuleBodies[e] = CapsuleBodyComponent(body)
            world.transforms[e] = Transform(position: body.position, rotation: body.rotation)
            bodyEntities.append(e)
            return e
        }

        func addBallSocket(bodyA: EntityId, bodyB: EntityId, anchorWorld: SIMD3<Float>) -> EntityId? {
            guard let a = world.physics.capsuleBodies[bodyA]?.body else { return nil }
            guard let b = world.physics.capsuleBodies[bodyB]?.body else { return nil }
            let aLocal = simd_inverse(a.rotation).act(anchorWorld - a.position)
            let bLocal = simd_inverse(b.rotation).act(anchorWorld - b.position)
            let je = world.createEntity()
            world.physics.xpbdBallSocketJoints[je] = XPBDBallSocketJointComponent(
                bodyA: bodyA,
                bodyB: bodyB,
                anchorALocal: aLocal,
                anchorBLocal: bLocal,
                compliance: config.jointCompliance
            )
            constraintEntities.append(je)
            return je
        }

        // Root bodies: small capsules at the root joint position.
        for r in roots {
            let p = jointPosW[r]
            let rootPinned = config.pinRoots || config.freezeBodies
            let invMass: Float = rootPinned ? 0.0 : 1.0
            let invInertia: Float = rootPinned ? 0.0 : 1.0
            let rootBody = PhysicsCapsuleBody(
                position: p,
                velocity: .zero,
                rotation: basisRotationWorld,
                angularVelocity: .zero,
                radius: config.maxRadius,
                halfHeight: 0.05,
                invMass: invMass,
                invInertia: invInertia
            )
            let rootEntity = makeBodyEntity(body: rootBody)
            jointToBody[r] = rootEntity
        }

        // Traverse starting from each root.
        var queue: [Int] = roots
        var head = 0
        while head < queue.count {
            let parentJoint = queue[head]
            head += 1

            for childJoint in children[parentJoint] {
                if bodyEntities.count >= config.maxBodies { break }
                queue.append(childJoint)

                let p0 = jointPosW[parentJoint]
                let p1 = jointPosW[childJoint]
                let d = p1 - p0
                let len = simd_length(d)
                if len < config.minBoneLength { continue }

                let dir = d / max(1e-8, len)
                let center = (p0 + p1) * 0.5
                let r = clamp(len * config.radiusScale, config.minRadius, config.maxRadius)
                let hh = max(0.01, (len * 0.5) - r)
                let boneHalfLenWorld = len * 0.5

                let rot = quatFromTo(from: SIMD3<Float>(0, 0, 1), to: dir)
                let invMass: Float = config.freezeBodies ? 0.0 : 1.0
                let invInertia: Float = config.freezeBodies ? 0.0 : 1.0
                let body = PhysicsCapsuleBody(
                    position: center,
                    velocity: .zero,
                    rotation: rot,
                    angularVelocity: .zero,
                    radius: r,
                    halfHeight: hh,
                    invMass: invMass,
                    invInertia: invInertia
                )
                let childBodyEntity = makeBodyEntity(body: body)
                jointToBody[childJoint] = childBodyEntity
                jointToBoneHalfLengthWorld[childJoint] = boneHalfLenWorld

                // Create joint constraint between parent's body and this child bone body at the parent joint position.
                if let parentBodyEntity = jointToBody[parentJoint] {
                    _ = addBallSocket(bodyA: parentBodyEntity, bodyB: childBodyEntity, anchorWorld: p0)
                }
            }
        }

        let comp = RagdollComponent(glbResourceName: glbResourceName,
                                   state: .ragdoll,
                                   jointToBody: jointToBody,
                                   jointToBoneHalfLengthWorld: jointToBoneHalfLengthWorld,
                                   bodyEntities: bodyEntities,
                                   constraintEntities: constraintEntities)
        world.ragdolls.ragdolls[owner] = comp
        return comp
    }
}

@inline(__always)
private func clamp(_ v: Float, _ lo: Float, _ hi: Float) -> Float {
    max(lo, min(hi, v))
}

/// Quaternion that rotates `from` onto `to` (both expected normalized).
private func quatFromTo(from: SIMD3<Float>, to: SIMD3<Float>) -> simd_quatf {
    let f = simd_normalize(from)
    let t = simd_normalize(to)
    let d = simd_dot(f, t)
    if d > 0.9999 {
        return simd_quatf(angle: 0, axis: SIMD3<Float>(0, 0, 1))
    }
    if d < -0.9999 {
        // 180 degrees: pick any perpendicular axis.
        let axis = simd_normalize(simd_cross(abs(f.z) < 0.9 ? SIMD3<Float>(0, 0, 1) : SIMD3<Float>(0, 1, 0), f))
        return simd_quatf(angle: .pi, axis: axis)
    }
    let axis = simd_normalize(simd_cross(f, t))
    let angle = acos(max(-1, min(1, d)))
    return simd_normalize(simd_quatf(angle: angle, axis: axis))
}

