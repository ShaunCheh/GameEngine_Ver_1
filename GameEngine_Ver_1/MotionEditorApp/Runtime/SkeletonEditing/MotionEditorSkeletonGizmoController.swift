import CoreGraphics
import simd

final class MotionEditorSkeletonGizmoController {
    enum GizmoTargetJoint: String, Equatable {
        case parent
        case child
    }

    var targetJoint: GizmoTargetJoint = .parent
    var facingMode: RenderGizmoFacingMode = .screen

    private var cachedSkeleton: GltfSkeletonDebugLoader.SkeletonDebugData? = nil

    private var cachedExtraLocalRot: [simd_quatf]? = nil
    private var cachedBindLocalTRS: [(t: SIMD3<Float>, r: simd_quatf, s: SIMD3<Float>)]? = nil

    private(set) var paletteJointMatricesModel: [simd_float4x4]? = nil

    func ensureSkeletonLoadedIfNeeded(assets: AssetManager, resourceName: String) -> GltfSkeletonDebugLoader.SkeletonDebugData? {
        if cachedSkeleton == nil {
            cachedSkeleton = assets.getOrLoadSkeletonDebugData(resourceName: resourceName)
        }
        return cachedSkeleton
    }

    func resolveGizmoJointIndex(selectedChild: Int) -> Int {
        switch targetJoint {
        case .child:
            return selectedChild
        case .parent:
            guard let skel = cachedSkeleton else { return selectedChild }
            let parents = skel.jointParents
            if selectedChild < 0 || selectedChild >= parents.count { return selectedChild }
            let p = parents[selectedChild]
            if p >= 0 && p < parents.count { return p }
            return selectedChild
        }
    }

    func ensureEditPoseCaches() {
        guard let skel = cachedSkeleton else { return }
        let jointCount = skel.jointParents.count
        guard jointCount > 0 else { return }

        if cachedExtraLocalRot == nil || cachedExtraLocalRot?.count != jointCount {
            cachedExtraLocalRot = Array(repeating: simd_quatf(angle: 0, axis: SIMD3<Float>(0, 0, 1)), count: jointCount)
        }

        if cachedBindLocalTRS == nil || cachedBindLocalTRS?.count != jointCount {
            let parents = skel.jointParents
            let bindGlobals = skel.jointBindGlobalsModel
            guard parents.count == bindGlobals.count else { return }

            var bindLocal: [simd_float4x4] = Array(repeating: matrix_identity_float4x4, count: jointCount)
            for j in 0..<jointCount {
                let p = parents[j]
                if p >= 0 && p < jointCount {
                    bindLocal[j] = simd_inverse(bindGlobals[p]) * bindGlobals[j]
                } else {
                    bindLocal[j] = bindGlobals[j]
                }
            }

            cachedBindLocalTRS = bindLocal.map { decomposeTRS($0) }
        }
    }

    func rebuildPalette() -> [simd_float4x4]? {
        guard let skel = cachedSkeleton else { return nil }
        let jointCount = skel.jointParents.count
        guard jointCount > 0 else { return nil }
        guard let bindTRS = cachedBindLocalTRS, bindTRS.count == jointCount else { return nil }
        guard let extra = cachedExtraLocalRot, extra.count == jointCount else { return nil }

        let parents = skel.jointParents
        let invBind = skel.inverseBindMatrices
        guard parents.count == invBind.count else { return nil }

        var localAnimated: [simd_float4x4] = []
        localAnimated.reserveCapacity(jointCount)
        for j in 0..<jointCount {
            let trs = bindTRS[j]
            let rNew = simd_normalize(trs.r * extra[j])
            let m = simd_float4x4.translation(trs.t) * simd_float4x4.rotation(rNew) * simd_float4x4.scale(trs.s)
            localAnimated.append(m)
        }

        var children: [[Int]] = Array(repeating: [], count: jointCount)
        for j in 0..<jointCount {
            let p = parents[j]
            if p >= 0 && p < jointCount { children[p].append(j) }
        }

        var globalAnimated: [simd_float4x4] = Array(repeating: matrix_identity_float4x4, count: jointCount)
        var did = Array(repeating: false, count: jointCount)
        var q: [Int] = []
        q.reserveCapacity(jointCount)

        for j in 0..<jointCount where parents[j] < 0 {
            globalAnimated[j] = localAnimated[j]
            did[j] = true
            q.append(j)
        }

        var qi = 0
        while qi < q.count {
            let cur = q[qi]
            qi += 1
            let g = globalAnimated[cur]
            for c in children[cur] {
                globalAnimated[c] = g * localAnimated[c]
                did[c] = true
                q.append(c)
            }
        }

        for j in 0..<jointCount where !did[j] {
            globalAnimated[j] = localAnimated[j]
        }

        var palette: [simd_float4x4] = []
        palette.reserveCapacity(jointCount)
        for j in 0..<jointCount {
            palette.append(globalAnimated[j] * invBind[j])
        }

        paletteJointMatricesModel = palette
        return palette
    }

    func applyRotationDelta(jointIndex j: Int, axisLocal: SIMD3<Float>, deltaAngleRad: Float) {
        ensureEditPoseCaches()
        guard var extra = cachedExtraLocalRot, j >= 0, j < extra.count else { return }
        let dq = simd_quatf(angle: deltaAngleRad, axis: axisLocal)
        extra[j] = simd_normalize(extra[j] * dq)
        cachedExtraLocalRot = extra
        _ = rebuildPalette()
    }

    func axisLocalForStart(
        axis: MotionEditorGizmoAxis,
        jointIndex: Int,
        viewMatrix: simd_float4x4,
        modelMatrix: simd_float4x4
    ) -> SIMD3<Float> {
        let axisModel: SIMD3<Float> = {
            switch facingMode {
            case .local:
                guard let jb = jointBasisModelForJoint(jointIndex) else {
                    switch axis {
                    case .x: return SIMD3<Float>(1, 0, 0)
                    case .y: return SIMD3<Float>(0, 1, 0)
                    case .z: return SIMD3<Float>(0, 0, 1)
                    }
                }
                switch axis {
                case .x: return jb.x
                case .y: return jb.y
                case .z: return jb.z
                }
            case .screen:
                let viewModel = viewMatrix * modelMatrix
                let invViewModel = simd_inverse(viewModel)
                let right = SIMD3<Float>(invViewModel.columns.0.x, invViewModel.columns.0.y, invViewModel.columns.0.z)
                let up = SIMD3<Float>(invViewModel.columns.1.x, invViewModel.columns.1.y, invViewModel.columns.1.z)
                let forward = SIMD3<Float>(invViewModel.columns.2.x, invViewModel.columns.2.y, invViewModel.columns.2.z)
                switch axis {
                case .x: return simd_normalize(right)
                case .y: return simd_normalize(up)
                case .z: return simd_normalize(forward)
                }
            }
        }()

        guard let jb = jointBasisModelForJoint(jointIndex) else {
            switch axis {
            case .x: return SIMD3<Float>(1, 0, 0)
            case .y: return SIMD3<Float>(0, 1, 0)
            case .z: return SIMD3<Float>(0, 0, 1)
            }
        }

        var a = SIMD3<Float>(simd_dot(axisModel, jb.x),
                             simd_dot(axisModel, jb.y),
                             simd_dot(axisModel, jb.z))
        let a2 = simd_length_squared(a)
        if a2 > 1e-12 {
            a /= sqrt(a2)
            return a
        }
        switch axis {
        case .x: return SIMD3<Float>(1, 0, 0)
        case .y: return SIMD3<Float>(0, 1, 0)
        case .z: return SIMD3<Float>(0, 0, 1)
        }
    }

    func cpuPickJointIndex(
        positionPxTopLeft p: CGPoint,
        viewportRectPxTopLeft vp: CGRect,
        lens: PerspectiveLens,
        viewMatrix: simd_float4x4,
        modelMatrix: simd_float4x4,
        skeletonStyle: RenderDebugSkeletonStyle
    ) -> Int? {
        guard let skel = cachedSkeleton else { return nil }
        guard vp.width > 1, vp.height > 1 else { return nil }

        // Ensure palette exists (equivalent rest pose if no edits applied yet).
        ensureEditPoseCaches()
        let palette = paletteJointMatricesModel ?? rebuildPalette()
        guard let palette, palette.count == skel.jointParents.count else { return nil }

        let bindPos = skel.jointBindPositionsModel
        let parents = skel.jointParents
        guard bindPos.count == parents.count, !bindPos.isEmpty else { return nil }

        @inline(__always)
        func jointPosModel(_ i: Int) -> SIMD3<Float> {
            let p0 = bindPos[i]
            let hp = simd_mul(palette[i], SIMD4<Float>(p0.x, p0.y, p0.z, 1))
            return SIMD3<Float>(hp.x, hp.y, hp.z)
        }

        let aspect = Float(vp.width / vp.height)
        let proj = lens.projectionMatrix(aspect: aspect)
        let mvp = proj * viewMatrix * modelMatrix
        let invMvp = simd_inverse(mvp)

        let u = (p.x - vp.minX) / vp.width
        let v = (p.y - vp.minY) / vp.height
        let xNdc = Float(u * 2.0 - 1.0)
        let yNdc = Float(1.0 - v * 2.0)
        if !xNdc.isFinite || !yNdc.isFinite { return nil }

        let nearClip = SIMD4<Float>(xNdc, yNdc, 0.0, 1.0)
        let farClip = SIMD4<Float>(xNdc, yNdc, 1.0, 1.0)
        let n4 = simd_mul(invMvp, nearClip)
        let f4 = simd_mul(invMvp, farClip)
        if abs(n4.w) < 1e-10 || abs(f4.w) < 1e-10 { return nil }
        let n = SIMD3<Float>(n4.x / n4.w, n4.y / n4.w, n4.z / n4.w)
        let f = SIMD3<Float>(f4.x / f4.w, f4.y / f4.w, f4.z / f4.w)
        let d = f - n
        let d2 = simd_length_squared(d)
        if d2 < 1e-12 { return nil }
        let rd = d / sqrt(d2)
        let ro = n

        let baseRadius: Float = {
            let minR: Float = 0.02
            switch skeletonStyle {
            case .lines:
                return minR
            case .rods3D(let radiusModel, _, _):
                return max(minR, radiusModel)
            case .octahedral3D(let radiusModel):
                return max(minR, radiusModel)
            }
        }()

        @inline(__always)
        func clamp01(_ x: Float) -> Float { max(0, min(1, x)) }

        @inline(__always)
        func closestRaySegment(ro: SIMD3<Float>, rd: SIMD3<Float>, a: SIMD3<Float>, b: SIMD3<Float>) -> (t: Float, u: Float, dist2: Float) {
            let d2 = b - a
            let e = simd_dot(d2, d2)
            if e < 1e-12 {
                let w = a - ro
                let t = max(0, simd_dot(rd, w))
                let p = ro + rd * t
                let diff = p - a
                return (t, 0, simd_dot(diff, diff))
            }

            var u = clamp01(simd_dot(d2, (ro - a)) / e)
            var t: Float = 0
            for _ in 0..<2 {
                let q = a + d2 * u
                t = max(0, simd_dot(rd, (q - ro)))
                let p = ro + rd * t
                u = clamp01(simd_dot(d2, (p - a)) / e)
            }
            let q = a + d2 * u
            let p = ro + rd * t
            let diff = p - q
            return (t, u, simd_dot(diff, diff))
        }

        var bestT: Float = .greatestFiniteMagnitude
        var bestJ: Int? = nil

        for i in 0..<bindPos.count {
            let pIdx = parents[i]
            if pIdx < 0 || pIdx >= bindPos.count { continue }
            let a = jointPosModel(pIdx)
            let b = jointPosModel(i)
            let ab = b - a
            let len2 = simd_length_squared(ab)
            if len2 < 1e-10 { continue }
            let len = sqrt(len2)
            let radius = min(baseRadius, len * 0.45)
            if radius <= 0 { continue }

            let c = closestRaySegment(ro: ro, rd: rd, a: a, b: b)
            if c.dist2 <= radius * radius, c.t < bestT {
                bestT = c.t
                bestJ = i
            }
        }
        return bestJ
    }

    // MARK: - Helpers

    private func jointBasisModelForJoint(_ jointIndex: Int) -> (x: SIMD3<Float>, y: SIMD3<Float>, z: SIMD3<Float>)? {
        guard let skel = cachedSkeleton else { return nil }
        let jointCount = skel.jointParents.count
        guard jointIndex >= 0, jointIndex < jointCount, skel.jointBindGlobalsModel.count == jointCount else { return nil }

        @inline(__always)
        func jointGlobalCurrent(_ j: Int) -> simd_float4x4 {
            if let palette = paletteJointMatricesModel, palette.count == jointCount {
                return palette[j] * skel.jointBindGlobalsModel[j]
            }
            return skel.jointBindGlobalsModel[j]
        }

        let gj = jointGlobalCurrent(jointIndex)
        var x = SIMD3<Float>(gj.columns.0.x, gj.columns.0.y, gj.columns.0.z)
        var y = SIMD3<Float>(gj.columns.1.x, gj.columns.1.y, gj.columns.1.z)
        let xLen2 = simd_length_squared(x)
        if xLen2 > 1e-12 { x /= sqrt(xLen2) } else { x = SIMD3<Float>(1, 0, 0) }
        y -= x * simd_dot(x, y)
        let yLen2 = simd_length_squared(y)
        if yLen2 > 1e-12 { y /= sqrt(yLen2) } else { y = SIMD3<Float>(0, 1, 0) }
        var z = simd_cross(x, y)
        let zLen2 = simd_length_squared(z)
        if zLen2 > 1e-12 { z /= sqrt(zLen2) } else { z = SIMD3<Float>(0, 0, 1) }
        return (x, y, z)
    }

    private func decomposeTRS(_ m: simd_float4x4) -> (t: SIMD3<Float>, r: simd_quatf, s: SIMD3<Float>) {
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
        return (t, r, s)
    }
}

