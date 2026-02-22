import simd

/// Sample GLB animation clips to drive a skinned mesh's joints while the character moves.
///
/// Output:
/// - Writes `world.ragdolls.jointMatricesModel[entity]` as an explicit skinning palette (MODEL space),
///   reusing the existing renderer pipeline.
enum LocomotionAnimationSystem {
#if DEBUG
    private static var didLogWalkDiagnosticsOnce: Set<EntityId> = []
    private static var didLogWalkPostGlobalDiagnosticsOnce: Set<EntityId> = []
    private static var didLogWalkMeshWeightDiagnosticsOnce: Set<EntityId> = []
    private static var didLogInPlaceMasterOnce: Set<EntityId> = []
#endif

    static func step(world: inout World, entity: EntityId, dt: Float, speedXY: Float) {
        if dt <= 0 { return }
        guard var anim = world.animations.locomotionAnimators[entity], anim.enabled else { return }

        // Ragdoll owns the palette when enabled; don't overwrite.
        if world.ragdolls.ragdolls[entity]?.state == .ragdoll {
            return
        }

        // Update state with hysteresis.
        switch anim.state {
        case .rest:
            if speedXY >= anim.moveSpeedStart { anim.state = .walk; anim.t = 0 }
        case .walk:
            if speedXY <= anim.moveSpeedStop { anim.state = .rest; anim.t = 0 }
        }

        let clipIndex: Int? = {
            switch anim.state {
            case .walk: return anim.walkClipIndex
            case .rest: return anim.idleClipIndex
            }
        }()

        // No clip => clear override (renderer will fall back to restPose skinning mode).
        guard let clipIndex else {
            world.ragdolls.jointMatricesModel[entity] = nil
            world.animations.locomotionAnimators[entity] = anim
            return
        }

        anim.t += dt

        // Load cached skeleton lines + skinning data.
        let name = anim.glbResourceName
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

        let jointCount = skel.jointParents.count
        guard jointCount > 0,
              skin.inverseBindMatrices.count == jointCount,
              skin.jointMatricesRestPose.count == jointCount,
              skin.jointNodes.count == jointCount
        else {
            world.animations.locomotionAnimators[entity] = anim
            return
        }

        let invBind = skin.inverseBindMatrices

        // Sample clip TRS by node index.
        let trsByNode = GltfAnimationLoader.sampleTRSByNode(resourceName: name, clipIndex: clipIndex, tSec: anim.t)

        guard let graph = GltfAnimationLoader.loadNodeGraph(resourceName: name),
              !graph.localRest.isEmpty,
              graph.parent.count == graph.localRest.count
        else {
            world.animations.locomotionAnimators[entity] = anim
            return
        }

        // DEBUG: one-time diagnostics to locate \"mesh detaches from bones\" issues.
#if DEBUG
        if anim.state == .walk, !didLogWalkDiagnosticsOnce.contains(entity) {
            didLogWalkDiagnosticsOnce.insert(entity)

            var jointNodeSet: Set<Int> = []
            jointNodeSet.reserveCapacity(jointCount)
            for n in skin.jointNodes { jointNodeSet.insert(n) }

            var nonJointAnimated: [Int] = []
            nonJointAnimated.reserveCapacity(16)
            for n in trsByNode.keys where !jointNodeSet.contains(n) {
                nonJointAnimated.append(n)
            }

            var animatedJointCount = 0
            for j in 0..<jointCount {
                if trsByNode[skin.jointNodes[j]] != nil { animatedJointCount += 1 }
            }

            let rootJoints = (0..<jointCount).filter { skel.jointParents[$0] < 0 }

            print("[LocomotionAnimDiag] entity=\(entity)"
                  + " glb=\(name)"
                  + " clipIndex=\(clipIndex)"
                  + " speedXY=\(speedXY)"
                  + " joints=\(jointCount)"
                  + " roots=\(rootJoints.count)"
                  + " animatedNodes=\(trsByNode.count)"
                  + " animatedJoints=\(animatedJointCount)"
                  + " animatedNonJointNodes=\(nonJointAnimated.count)")

            if !nonJointAnimated.isEmpty {
                for n in nonJointAnimated.prefix(8) {
                    let nm = (n >= 0 && n < graph.names.count && !graph.names[n].isEmpty) ? graph.names[n] : "(unnamed)"
                    print("[LocomotionAnimDiag] nonJointAnimated node=\(n) name=\(nm)")
                }
            }

            if !rootJoints.isEmpty {
                for j in rootJoints.prefix(8) {
                    let n = skin.jointNodes[j]
                    let nm = (n >= 0 && n < graph.names.count && !graph.names[n].isEmpty) ? graph.names[n] : "(unnamed)"
                    print("[LocomotionAnimDiag] rootJoint j=\(j) node=\(n) name=\(nm)")
                }
            }
        }
#endif

        // Build animated local matrices for ALL nodes (not just joints).
        // This avoids hierarchy mismatches when animations target non-joint nodes.
        var nodeLocal: [simd_float4x4] = graph.localRest
        nodeLocal.reserveCapacity(graph.localRest.count)

        for (nodeIdx, o) in trsByNode {
            if nodeIdx < 0 || nodeIdx >= nodeLocal.count { continue }
            let rest = decomposeTRS(graph.localRest[nodeIdx])
            var t = rest.t
            var r = rest.r
            var s = rest.s
            if let ot = o.t { t = ot }
            if let or = o.r { r = or }
            if let os = o.s { s = os }
            nodeLocal[nodeIdx] = simd_float4x4.translation(t) * simd_float4x4.rotation(r) * simd_float4x4.scale(s)
        }

        // In-place: remove root motion translation while preserving relative offsets between multiple root joints.
        //
        // Why:
        // - Some rigs include multiple root joints under a common (non-joint) armature node.
        // - Clamping each root's translation to rest independently can destroy relative root offsets and cause
        //   visible tearing/offsets in subtrees (e.g. hands).
        // - Instead, pick a "master" root joint and subtract its translation delta from all root joints.
        if anim.inPlace {
            let rootJoints = (0..<jointCount).filter { skel.jointParents[$0] < 0 }
            if !rootJoints.isEmpty {
                // Choose master root by largest XY translation delta (anim vs rest).
                var masterJ = rootJoints[0]
                var masterDelta2: Float = -1
                var masterDeltaXY = SIMD2<Float>(0, 0)

                for j in rootJoints {
                    let nodeIdx = skin.jointNodes[j]
                    if nodeIdx < 0 || nodeIdx >= nodeLocal.count { continue }
                    let restT = SIMD3<Float>(graph.localRest[nodeIdx].columns.3.x,
                                             graph.localRest[nodeIdx].columns.3.y,
                                             graph.localRest[nodeIdx].columns.3.z)
                    let animT = SIMD3<Float>(nodeLocal[nodeIdx].columns.3.x,
                                             nodeLocal[nodeIdx].columns.3.y,
                                             nodeLocal[nodeIdx].columns.3.z)
                    let dxy = SIMD2<Float>(animT.x - restT.x, animT.y - restT.y)
                    let d2 = simd_length_squared(dxy)
                    if d2 > masterDelta2 {
                        masterDelta2 = d2
                        masterDeltaXY = dxy
                        masterJ = j
                    }
                }

                // Apply compensation to all root joints (remove master's XY delta; keep Z as animated).
                for j in rootJoints {
                    let nodeIdx = skin.jointNodes[j]
                    if nodeIdx < 0 || nodeIdx >= nodeLocal.count { continue }
                    let animT = SIMD3<Float>(nodeLocal[nodeIdx].columns.3.x,
                                             nodeLocal[nodeIdx].columns.3.y,
                                             nodeLocal[nodeIdx].columns.3.z)
                    let newT = SIMD3<Float>(animT.x - masterDeltaXY.x,
                                            animT.y - masterDeltaXY.y,
                                            animT.z)
                    nodeLocal[nodeIdx].columns.3 = SIMD4<Float>(newT.x, newT.y, newT.z, 1)
                }

#if DEBUG
                if anim.state == .walk, didLogWalkDiagnosticsOnce.contains(entity), !didLogInPlaceMasterOnce.contains(entity) {
                    didLogInPlaceMasterOnce.insert(entity)
                    let mNode = skin.jointNodes[masterJ]
                    let mName = (mNode >= 0 && mNode < graph.names.count && !graph.names[mNode].isEmpty) ? graph.names[mNode] : "(unnamed)"
                    print("[LocomotionAnimDiag] inPlaceMasterRoot j=\(masterJ) node=\(mNode) name=\(mName) deltaXY=(\(masterDeltaXY.x),\(masterDeltaXY.y))")
                }
#endif
            }
        }

#if DEBUG
        // One-time mesh weight diagnostics: check if vertices blend across multiple root joint subtrees.
        if anim.state == .walk, didLogWalkDiagnosticsOnce.contains(entity), !didLogWalkMeshWeightDiagnosticsOnce.contains(entity) {
            didLogWalkMeshWeightDiagnosticsOnce.insert(entity)
            let rootJoints = (0..<jointCount).filter { skel.jointParents[$0] < 0 }
            if rootJoints.count >= 2, let mesh = GltfSkinnedMeshLoader.loadMergedSkinnedTriangleMeshFromGlb(resourceName: name) {
                // rootIdOfJoint[j] = index into rootJoints
                var rootOfJoint: [Int] = Array(repeating: -1, count: jointCount)
                func rootIndexOf(_ j: Int) -> Int {
                    var x = j
                    while x >= 0 && x < jointCount {
                        let p = skel.jointParents[x]
                        if p < 0 { break }
                        x = p
                    }
                    if let idx = rootJoints.firstIndex(of: x) { return idx }
                    return -1
                }
                for j in 0..<jointCount {
                    rootOfJoint[j] = rootIndexOf(j)
                }

                var crossRootCount = 0
                var crossMn = SIMD3<Float>(repeating: Float.greatestFiniteMagnitude)
                var crossMx = SIMD3<Float>(repeating: -Float.greatestFiniteMagnitude)
                var wByRoot: [Float] = Array(repeating: 0, count: rootJoints.count)

                for i in 0..<mesh.positions.count {
                    let j4 = mesh.joints0[i]
                    let w4 = mesh.weights0[i]
                    for r in 0..<wByRoot.count { wByRoot[r] = 0 }
                    for k in 0..<4 {
                        let ji = Int(j4[k])
                        let wk = w4[k]
                        if wk <= 0 { continue }
                        if ji < 0 || ji >= jointCount { continue }
                        let r = rootOfJoint[ji]
                        if r >= 0 && r < wByRoot.count {
                            wByRoot[r] += wk
                        }
                    }
                    // Count as cross-root if two root groups both contribute meaningfully.
                    var best0: Float = 0
                    var best1: Float = 0
                    for w in wByRoot {
                        if w > best0 { best1 = best0; best0 = w }
                        else if w > best1 { best1 = w }
                    }
                    if best0 > 0.8, best1 > 0.15 {
                        crossRootCount += 1
                        let p = mesh.positions[i]
                        crossMn = simd_min(crossMn, p)
                        crossMx = simd_max(crossMx, p)
                    }
                }

                if crossRootCount > 0 {
                    print("[LocomotionAnimDiag] crossRootVertices=\(crossRootCount)/\(mesh.positions.count)"
                          + " aabbMin=(\(crossMn.x),\(crossMn.y),\(crossMn.z))"
                          + " aabbMax=(\(crossMx.x),\(crossMx.y),\(crossMx.z))")
                } else {
                    print("[LocomotionAnimDiag] crossRootVertices=0/\(mesh.positions.count)")
                }
            }
        }
#endif

        // Compute node globals (MODEL space) via parent links.
        var nodeGlobal: [simd_float4x4] = Array(repeating: matrix_identity_float4x4, count: nodeLocal.count)
        var didNode: [Bool] = Array(repeating: false, count: nodeLocal.count)
        func computeNodeGlobal(_ idx: Int) -> simd_float4x4 {
            if didNode[idx] { return nodeGlobal[idx] }
            let p = graph.parent[idx]
            if p >= 0 && p < nodeLocal.count {
                nodeGlobal[idx] = computeNodeGlobal(p) * nodeLocal[idx]
            } else {
                nodeGlobal[idx] = nodeLocal[idx]
            }
            didNode[idx] = true
            return nodeGlobal[idx]
        }
        for i in 0..<nodeLocal.count { _ = computeNodeGlobal(i) }

#if DEBUG
        // Post-global one-time diagnostics that require `nodeGlobal`.
        if anim.state == .walk,
           didLogWalkDiagnosticsOnce.contains(entity),
           !didLogWalkPostGlobalDiagnosticsOnce.contains(entity)
        {
            didLogWalkPostGlobalDiagnosticsOnce.insert(entity)

            let rootJoints = (0..<jointCount).filter { skel.jointParents[$0] < 0 }

            // Root-relative diagnostics (multiple root joints can cause visible seams if vertices blend across roots).
            if rootJoints.count >= 2 {
                let jA = rootJoints[0]
                let jB = rootJoints[1]
                let nA = skin.jointNodes[jA]
                let nB = skin.jointNodes[jB]
                if nA >= 0, nA < nodeGlobal.count, nB >= 0, nB < nodeGlobal.count {
                    let restA = skin.jointMatricesRestPose[jA] * simd_inverse(invBind[jA])
                    let restB = skin.jointMatricesRestPose[jB] * simd_inverse(invBind[jB])
                    let relRest = simd_inverse(restA) * restB
                    let relAnim = simd_inverse(nodeGlobal[nA]) * nodeGlobal[nB]
                    let dRel = relAnim.columns.3 - relRest.columns.3
                    let relRestR = decomposeTRS(relRest).r
                    let relAnimR = decomposeTRS(relAnim).r
                    let dq = simd_normalize(relAnimR * simd_inverse(relRestR))
                    let w = min(1.0 as Float, max(-1.0 as Float, abs(dq.vector.w)))
                    let angleDeg = (2 * acos(w)) * (180 / Float.pi)
                    print("[LocomotionAnimDiag] rootsRelDelta"
                          + " t=(\(dRel.x),\(dRel.y),\(dRel.z))"
                          + " angDeg=\(angleDeg)"
                          + " (rootA=j\(jA) rootB=j\(jB))")
                }
            }

            // Heuristic \"hand candidates\": joints high in Z with large |X| in rest pose.
            do {
                var cand: [(j: Int, score: Float)] = []
                cand.reserveCapacity(jointCount)
                for j in 0..<jointCount {
                    let p = skel.jointPositionsModel[j]
                    if p.z < 0.6 { continue }
                    let score = abs(p.x) + 0.25 * p.z
                    cand.append((j: j, score: score))
                }
                cand.sort { $0.score > $1.score }
                for c in cand.prefix(6) {
                    let j = c.j
                    let node = skin.jointNodes[j]
                    if node < 0 || node >= nodeLocal.count { continue }
                    let nm = (node >= 0 && node < graph.names.count && !graph.names[node].isEmpty) ? graph.names[node] : "(unnamed)"
                    let restP = skel.jointPositionsModel[j]
                    let restLocalT = SIMD3<Float>(graph.localRest[node].columns.3.x,
                                                  graph.localRest[node].columns.3.y,
                                                  graph.localRest[node].columns.3.z)
                    let animLocalT = SIMD3<Float>(nodeLocal[node].columns.3.x,
                                                  nodeLocal[node].columns.3.y,
                                                  nodeLocal[node].columns.3.z)
                    let dLocalT = animLocalT - restLocalT
                    let animP: SIMD3<Float> = {
                        if node >= 0 && node < nodeGlobal.count {
                            return SIMD3<Float>(nodeGlobal[node].columns.3.x, nodeGlobal[node].columns.3.y, nodeGlobal[node].columns.3.z)
                        }
                        return .zero
                    }()
                    let d = animP - restP
                    print("[LocomotionAnimDiag] handCand j=\(j) node=\(node) name=\(nm)"
                          + " restP=(\(restP.x),\(restP.y),\(restP.z))"
                          + " dP=(\(d.x),\(d.y),\(d.z))"
                          + " dLocalT=(\(dLocalT.x),\(dLocalT.y),\(dLocalT.z))")
                }
            }
        }
#endif

        // Build palette: jointGlobal(node) * invBind.
        var jointMatrices: [simd_float4x4] = []
        jointMatrices.reserveCapacity(jointCount)
        for j in 0..<jointCount {
            let nodeIdx = skin.jointNodes[j]
            if nodeIdx >= 0 && nodeIdx < nodeGlobal.count {
                jointMatrices.append(nodeGlobal[nodeIdx] * invBind[j])
            } else {
                jointMatrices.append(matrix_identity_float4x4)
            }
        }

        world.ragdolls.jointMatricesModel[entity] = jointMatrices
        world.animations.locomotionAnimators[entity] = anim
    }

    private struct TRSDecomp {
        var t: SIMD3<Float>
        var r: simd_quatf
        var s: SIMD3<Float>
    }

    private static func decomposeTRS(_ m: simd_float4x4) -> TRSDecomp {
        let t = SIMD3<Float>(m.columns.3.x, m.columns.3.y, m.columns.3.z)
        var x = SIMD3<Float>(m.columns.0.x, m.columns.0.y, m.columns.0.z)
        var y = SIMD3<Float>(m.columns.1.x, m.columns.1.y, m.columns.1.z)
        var z = SIMD3<Float>(m.columns.2.x, m.columns.2.y, m.columns.2.z)

        let sx = max(1e-12, simd_length(x))
        let sy = max(1e-12, simd_length(y))
        let sz = max(1e-12, simd_length(z))
        let s = SIMD3<Float>(sx, sy, sz)
        x /= sx
        y = y - x * simd_dot(x, y)
        let yLen = max(1e-12, simd_length(y))
        y /= yLen
        z = simd_cross(x, y)

        let r3 = simd_float3x3(columns: (x, y, z))
        let r = simd_normalize(simd_quatf(r3))
        return TRSDecomp(t: t, r: r, s: s)
    }
}

