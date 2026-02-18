import simd

/// Phase 4: Convert ragdoll rigid body poses into glTF skinning joint matrices.
///
/// Output:
/// - `world.ragdolls.jointMatricesModel[owner]` where matrices are in MODEL space:
///   `jointMatrix[j] = jointGlobalModel[j] * inverseBind[j]`.
enum RagdollPoseSystem {
#if DEBUG
    /// One-time log guard per owner to help diagnose unexpected skin offsets on ragdoll entry.
    private static var didLogDiagnosticsOnce: Set<EntityId> = []
#endif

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

            let invBind = skin.inverseBindMatrices
            let jointCount = skel.jointParents.count

            // Reconstruct rest joint global transforms in MODEL space:
            // jointMatricesRestPose[j] = jointGlobalRest[j] * invBind[j]
            // => jointGlobalRest[j] = jointMatricesRestPose[j] * inverse(invBind[j])
            var restGlobal: [simd_float4x4] = []
            restGlobal.reserveCapacity(jointCount)
            for j in 0..<jointCount {
                restGlobal.append(skin.jointMatricesRestPose[j] * simd_inverse(invBind[j]))
            }

            // Rest local transforms (MODEL space): parent^-1 * child.
            // These are used to propagate motion to non-driven joints so they follow parent ragdoll motion
            // without introducing tearing (common when we skip tiny bones like clothing/facial rigs).
            var restLocal: [simd_float4x4] = Array(repeating: matrix_identity_float4x4, count: jointCount)
            for j in 0..<jointCount {
                let p = skel.jointParents[j]
                if p >= 0 && p < jointCount {
                    restLocal[j] = simd_inverse(restGlobal[p]) * restGlobal[j]
                } else {
                    restLocal[j] = restGlobal[j]
                }
            }

            // Owner model transform (MODEL->WORLD). We convert ragdoll body WORLD pose into MODEL space.
            let ownerM = (world.transforms[owner] ?? .identity).matrix
            let invOwnerM = simd_inverse(ownerM)

            // Compute driven joint globals in MODEL space for joints that have ragdoll bodies.
            var drivenGlobal: [simd_float4x4?] = Array(repeating: nil, count: jointCount)
            for j in 0..<jointCount {
                guard let bodyEntity = rag.jointToBody[j] else { continue }

                let boneHalfLenW = rag.jointToBoneHalfLengthWorld[j]
                guard let jointWorld = jointWorldPose(world: world,
                                                      jointIndex: j,
                                                      jointParents: skel.jointParents,
                                                      bodyEntity: bodyEntity,
                                                      boneHalfLengthWorld: boneHalfLenW) else { continue }

                // Convert ragdoll joint position into MODEL space.
                let jointPosModel4 = invOwnerM * SIMD4<Float>(jointWorld.position.x, jointWorld.position.y, jointWorld.position.z, 1)
                let jointPosModel = SIMD3<Float>(jointPosModel4.x, jointPosModel4.y, jointPosModel4.z)

                // Rest global rotation baseline (MODEL space).
                let restBasis = basisFromMatrix(restGlobal[j])
                let restRot = restBasis.rotation

                // Phase 4 fix (important):
                // Using capsule rotation directly is usually in a different basis than the glTF joint's local axes,
                // which can produce "random" twisting and severe mesh deformation.
                //
                // More stable mapping:
                // - Use ragdoll for joint POSITION (model space).
                // - For joint ROTATION, start from rest-pose rotation, then optionally align the bone direction.
                var rot = restRot
                if let aligned = alignedRotationModel(
                    jointIndex: j,
                    jointParents: skel.jointParents,
                    jointPositionsRestModel: skel.jointPositionsModel,
                    world: world,
                    rag: rag,
                    invOwnerM: invOwnerM,
                    restRotGlobal: restRot
                ) {
                    rot = aligned
                }

                // Preserve rest-pose scale for this joint, otherwise extracting rotation from a scaled basis
                // (or dropping scale entirely) can introduce subtle offsets and partial deformations.
                drivenGlobal[j] = simd_float4x4.translation(jointPosModel)
                    * simd_float4x4.rotation(rot)
                    * simd_float4x4.scale(restBasis.scale)
            }

            // Build adjacency (joint space) for propagation.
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

            // Propagate final joint globals:
            // - driven joints use their ragdoll-derived global matrix
            // - non-driven joints inherit from parent using restLocal
            var finalGlobal: [simd_float4x4] = Array(repeating: matrix_identity_float4x4, count: jointCount)
            var didFinal: [Bool] = Array(repeating: false, count: jointCount)

            for r in roots {
                if r < 0 || r >= jointCount { continue }
                if didFinal[r] { continue }
                finalGlobal[r] = drivenGlobal[r] ?? restGlobal[r]
                didFinal[r] = true

                var q: [Int] = [r]
                var head = 0
                while head < q.count {
                    let parent = q[head]
                    head += 1
                    for child in children[parent] {
                        let local: simd_float4x4
                        if let dg = drivenGlobal[child] {
                            // Preserve driven joint global exactly, but also obtain a meaningful local
                            // so descendants can inherit correctly.
                            local = simd_inverse(finalGlobal[parent]) * dg
                        } else {
                            local = restLocal[child]
                        }
                        finalGlobal[child] = finalGlobal[parent] * local
                        didFinal[child] = true
                        q.append(child)
                    }
                }
            }

            // Safety net (should not happen): assign any unvisited joints.
            for j in 0..<jointCount where !didFinal[j] {
                finalGlobal[j] = drivenGlobal[j] ?? restGlobal[j]
            }

            // Build skinning palette: jointGlobalModel * invBind.
            var jointMatrices: [simd_float4x4] = []
            jointMatrices.reserveCapacity(jointCount)
            for j in 0..<jointCount {
                jointMatrices.append(finalGlobal[j] * invBind[j])
            }

            world.ragdolls.jointMatricesModel[owner] = jointMatrices

#if DEBUG
            // One-time diagnostics for "ragdoll mesh shifts / partial not moving" issues.
            if !didLogDiagnosticsOnce.contains(owner) {
                didLogDiagnosticsOnce.insert(owner)

                var drivenCount = 0
                var maxPosErr: Float = 0
                var maxScaleDev: Float = 0
                var rootMaxPosErr: Float = 0

                for j in 0..<jointCount {
                    if drivenGlobal[j] != nil { drivenCount += 1 }

                    let pFinal = SIMD3<Float>(finalGlobal[j].columns.3.x, finalGlobal[j].columns.3.y, finalGlobal[j].columns.3.z)
                    let pRest = SIMD3<Float>(restGlobal[j].columns.3.x, restGlobal[j].columns.3.y, restGlobal[j].columns.3.z)
                    let pe = simd_length(pFinal - pRest)
                    maxPosErr = max(maxPosErr, pe)
                    if skel.jointParents[j] < 0 {
                        rootMaxPosErr = max(rootMaxPosErr, pe)
                    }

                    let b = basisFromMatrix(restGlobal[j])
                    let dev = max(abs(b.scale.x - 1), max(abs(b.scale.y - 1), abs(b.scale.z - 1)))
                    maxScaleDev = max(maxScaleDev, dev)
                }

                print("[RagdollPoseDiag] owner=\(owner)"
                      + " joints=\(jointCount)"
                      + " driven=\(drivenCount)"
                      + " maxPosErr=\(maxPosErr)"
                      + " rootMaxPosErr=\(rootMaxPosErr)"
                      + " maxRestScaleDev=\(maxScaleDev)")
            }
#endif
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
        bodyEntity: EntityId,
        boneHalfLengthWorld: Float?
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
        let halfLen = boneHalfLengthWorld ?? (b.halfHeight + b.radius)
        let jointPos = b.position + axis * halfLen
        return JointPose(position: jointPos, rotation: b.rotation)
    }
}

// MARK: - Helpers (Phase 4)

private struct OrthonormalBasis {
    var rotation: simd_quatf
    var scale: SIMD3<Float>
}

/// Extract a stable rotation + scale from a 4x4 matrix.
///
/// glTF joints are typically TRS, but may contain non-uniform scale. For skinning we must:
/// - avoid treating a scaled 3x3 as a pure rotation (produces incorrect quats)
/// - preserve scale when reconstructing driven joint globals
private func basisFromMatrix(_ m: simd_float4x4) -> OrthonormalBasis {
    var x = SIMD3<Float>(m.columns.0.x, m.columns.0.y, m.columns.0.z)
    var y = SIMD3<Float>(m.columns.1.x, m.columns.1.y, m.columns.1.z)
    var z = SIMD3<Float>(m.columns.2.x, m.columns.2.y, m.columns.2.z)

    let sx = max(1e-12, simd_length(x))
    let sy = max(1e-12, simd_length(y))
    let sz = max(1e-12, simd_length(z))
    let s = SIMD3<Float>(sx, sy, sz)

    x /= sx
    // Gram-Schmidt: make y orthogonal to x.
    y = y - x * simd_dot(x, y)
    let yLen = max(1e-12, simd_length(y))
    y /= yLen
    // Rebuild z to guarantee orthonormal, right-handed basis.
    z = simd_cross(x, y)

    let r3 = simd_float3x3(columns: (x, y, z))
    return OrthonormalBasis(rotation: simd_normalize(simd_quatf(r3)), scale: s)
}

/// Align rest bone direction to ragdoll bone direction, applied on top of rest global rotation.
///
/// - Returns: aligned global rotation in MODEL space, or nil to keep rest rotation.
private func alignedRotationModel(
    jointIndex j: Int,
    jointParents: [Int],
    jointPositionsRestModel restPos: [SIMD3<Float>],
    world: World,
    rag: RagdollComponent,
    invOwnerM: simd_float4x4,
    restRotGlobal: simd_quatf
) -> simd_quatf? {
    let p = jointParents[j]
    guard p >= 0, p < jointParents.count else { return nil }
    guard j < restPos.count, p < restPos.count else { return nil }

    // Rest bone direction (MODEL space): parent -> joint.
    let dRest = restPos[j] - restPos[p]
    let lenRest2 = simd_length_squared(dRest)
    if lenRest2 < 1e-10 { return nil }
    let dirRest = dRest / sqrt(lenRest2)

    // Ragdoll bone direction (MODEL space): parent -> joint (use computed ragdoll joint positions).
    guard let parentBody = rag.jointToBody[p],
          let jointBody = rag.jointToBody[j]
    else { return nil }

    // Compute joint positions in WORLD, then convert to MODEL.
    guard let parentWorld = jointWorldPosOnly(world: world,
                                              jointIndex: p,
                                              jointParents: jointParents,
                                              bodyEntity: parentBody,
                                              boneHalfLengthWorld: rag.jointToBoneHalfLengthWorld[p]),
          let jointWorld = jointWorldPosOnly(world: world,
                                             jointIndex: j,
                                             jointParents: jointParents,
                                             bodyEntity: jointBody,
                                             boneHalfLengthWorld: rag.jointToBoneHalfLengthWorld[j])
    else { return nil }

    let parentModel4 = invOwnerM * SIMD4<Float>(parentWorld.x, parentWorld.y, parentWorld.z, 1)
    let jointModel4 = invOwnerM * SIMD4<Float>(jointWorld.x, jointWorld.y, jointWorld.z, 1)
    let parentModel = SIMD3<Float>(parentModel4.x, parentModel4.y, parentModel4.z)
    let jointModel = SIMD3<Float>(jointModel4.x, jointModel4.y, jointModel4.z)

    let dRag = jointModel - parentModel
    let lenRag2 = simd_length_squared(dRag)
    if lenRag2 < 1e-10 { return nil }
    let dirRag = dRag / sqrt(lenRag2)

    // Rotation that maps rest bone direction onto ragdoll bone direction (MODEL space).
    let delta = quatFromTo(from: dirRest, to: dirRag)
    return simd_normalize(delta * restRotGlobal)
}

private func jointWorldPosOnly(
    world: World,
    jointIndex: Int,
    jointParents: [Int],
    bodyEntity: EntityId,
    boneHalfLengthWorld: Float?
) -> SIMD3<Float>? {
    if jointIndex < 0 || jointIndex >= jointParents.count { return nil }
    if jointParents[jointIndex] < 0 {
        return (world.transforms[bodyEntity] ?? .identity).position
    }
    guard let b = world.physics.capsuleBodies[bodyEntity]?.body else { return nil }
    let axis = b.axisWorld
    let halfLen = boneHalfLengthWorld ?? (b.halfHeight + b.radius)
    return b.position + axis * halfLen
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

