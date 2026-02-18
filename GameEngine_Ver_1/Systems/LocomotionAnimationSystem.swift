import simd

/// Sample GLB animation clips to drive a skinned mesh's joints while the character moves.
///
/// Output:
/// - Writes `world.ragdolls.jointMatricesModel[entity]` as an explicit skinning palette (MODEL space),
///   reusing the existing renderer pipeline.
enum LocomotionAnimationSystem {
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

        // Reconstruct rest globals (MODEL space) and rest locals.
        var restGlobal: [simd_float4x4] = []
        restGlobal.reserveCapacity(jointCount)
        for j in 0..<jointCount {
            restGlobal.append(skin.jointMatricesRestPose[j] * simd_inverse(invBind[j]))
        }
        var restLocal: [simd_float4x4] = Array(repeating: matrix_identity_float4x4, count: jointCount)
        for j in 0..<jointCount {
            let p = skel.jointParents[j]
            if p >= 0 && p < jointCount {
                restLocal[j] = simd_inverse(restGlobal[p]) * restGlobal[j]
            } else {
                restLocal[j] = restGlobal[j]
            }
        }

        // Sample clip TRS by node index.
        let trsByNode = GltfAnimationLoader.sampleTRSByNode(resourceName: name, clipIndex: clipIndex, tSec: anim.t)

        // Build local transforms per joint: restLocal overridden by sampled TRS (if any).
        var localMats: [simd_float4x4] = restLocal
        for j in 0..<jointCount {
            let nodeIdx = skin.jointNodes[j]
            guard let o = trsByNode[nodeIdx] else { continue }

            // Start from restLocal decomposed TRS, override components present in animation channel.
            let rest = decomposeTRS(restLocal[j])
            var t = rest.t
            var r = rest.r
            var s = rest.s

            if let ot = o.t { t = ot }
            if let or = o.r { r = or }
            if let os = o.s { s = os }

            // In-place: clamp root joints translation to rest (avoid root motion / drifting).
            if anim.inPlace, skel.jointParents[j] < 0 {
                t = rest.t
            }

            localMats[j] = simd_float4x4.translation(t) * simd_float4x4.rotation(r) * simd_float4x4.scale(s)
        }

        // Propagate globals in joint space.
        var children: [[Int]] = Array(repeating: [], count: jointCount)
        var roots: [Int] = []
        for j in 0..<jointCount {
            let p = skel.jointParents[j]
            if p >= 0 && p < jointCount {
                children[p].append(j)
            } else {
                roots.append(j)
            }
        }

        var global: [simd_float4x4] = Array(repeating: matrix_identity_float4x4, count: jointCount)
        var did: [Bool] = Array(repeating: false, count: jointCount)
        for r in roots {
            if r < 0 || r >= jointCount { continue }
            global[r] = localMats[r]
            did[r] = true
            var q: [Int] = [r]
            var head = 0
            while head < q.count {
                let parent = q[head]
                head += 1
                for c in children[parent] {
                    global[c] = global[parent] * localMats[c]
                    did[c] = true
                    q.append(c)
                }
            }
        }
        for j in 0..<jointCount where !did[j] {
            global[j] = localMats[j]
        }

        // Build palette: jointGlobal * invBind.
        var jointMatrices: [simd_float4x4] = []
        jointMatrices.reserveCapacity(jointCount)
        for j in 0..<jointCount {
            jointMatrices.append(global[j] * invBind[j])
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

