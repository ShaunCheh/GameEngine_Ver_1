import CoreGraphics
import simd

final class MotionEditorSkeletonGizmoController {
    private enum SkeletonSourceKey: Equatable {
        case glb(String)
        case imported(RenderMeshResource)
        case runtimeSkeletalAsset(RuntimeSkeletalAssetHandle)
    }

    enum GizmoDragMode: String, Equatable {
        case delta
        case absolute
    }
    enum GizmoTargetJoint: String, Equatable {
        case parent
        case child
    }

    enum GizmoAxis: Equatable {
        case x
        case y
        case z
    }

    var targetJoint: GizmoTargetJoint = .parent
    var facingMode: RenderGizmoFacingMode = .screen
    var dragMode: GizmoDragMode = .delta
    var snapStepDeg: Float = 15.0
    var fixedSizeEnabled: Bool = false
    var fixedDiameterPx: Float = 160.0
    var fixedWorldRadiusEnabled: Bool = false
    var fixedWorldRadius: Float = 0.12

#if DEBUG
    /// Runtime may latch drag frame; while active, callers should not use the live-frame API.
    var debugRingDragActive: Bool = false
#endif

    private var cachedSkeleton: GltfSkeletonDebugLoader.SkeletonDebugData? = nil
    private var cachedSkeletonLines: GltfSkeletonLoader.SkeletonLines? = nil
    private var cachedSkeletonSourceKey: SkeletonSourceKey? = nil

    private var cachedExtraLocalRot: [simd_quatf]? = nil
    private var cachedBindLocalTRS: [(t: SIMD3<Float>, r: simd_quatf, s: SIMD3<Float>)]? = nil

    private(set) var paletteJointMatricesModel: [simd_float4x4]? = nil

    func clearLoadedSkeletonCache() {
        cachedSkeletonSourceKey = nil
        cachedSkeleton = nil
        cachedSkeletonLines = nil
        cachedExtraLocalRot = nil
        cachedBindLocalTRS = nil
        paletteJointMatricesModel = nil
    }

    struct GizmoFrame {
        var center: SIMD3<Float>
        var x: SIMD3<Float>
        var y: SIMD3<Float>
        var z: SIMD3<Float>
        var radius: Float
    }

    private func updateSkeletonSourceIfNeeded(_ key: SkeletonSourceKey) {
        guard cachedSkeletonSourceKey != key else { return }
        clearLoadedSkeletonCache()
        cachedSkeletonSourceKey = key
    }

    private func skeletonLines(from skeleton: GltfSkeletonDebugLoader.SkeletonDebugData) -> GltfSkeletonLoader.SkeletonLines {
        GltfSkeletonLoader.SkeletonLines(
            jointParents: skeleton.jointParents,
            jointPositionsModel: skeleton.jointBindPositionsModel
        )
    }

    private func approxUniformScale(_ m: simd_float4x4) -> Float {
        let x = SIMD3<Float>(m.columns.0.x, m.columns.0.y, m.columns.0.z)
        let y = SIMD3<Float>(m.columns.1.x, m.columns.1.y, m.columns.1.z)
        let z = SIMD3<Float>(m.columns.2.x, m.columns.2.y, m.columns.2.z)
        let sx = simd_length(x)
        let sy = simd_length(y)
        let sz = simd_length(z)
        return max(1e-4, (sx + sy + sz) / 3)
    }

    private func skeletonSourceKey(for resource: RenderMeshResource) -> SkeletonSourceKey {
        if let assetName = resource.glbAssetName {
            return .glb(assetName)
        }
        return .imported(resource)
    }

    private func debugSourceKeySummary(_ key: SkeletonSourceKey?) -> String {
        guard let key else { return "nil" }
        switch key {
        case .glb(let name):
            return "glb:\(name)"
        case .imported(let resource):
            return "imported:\(resource.debugIdentityLabel)"
        case .runtimeSkeletalAsset(let handle):
            return "runtimeAsset:\(handle.rawValue)"
        }
    }

    func debugCacheStateSummary() -> String {
        let poseSummary: String = {
            guard let extra = cachedExtraLocalRot else { return "extra=nil" }
            var nonZeroCount = 0
            var firstNonZeroJoint: Int? = nil
            var firstNonZeroDeg: Float = 0
            var maxDeg: Float = 0

            for (jointIndex, q) in extra.enumerated() {
                let deg = abs(q.angle) * (180.0 / Float.pi)
                guard deg.isFinite else { continue }
                if deg > 0.01 {
                    nonZeroCount += 1
                    if firstNonZeroJoint == nil {
                        firstNonZeroJoint = jointIndex
                        firstNonZeroDeg = deg
                    }
                    if deg > maxDeg {
                        maxDeg = deg
                    }
                }
            }

            let firstJointText = firstNonZeroJoint.map(String.init) ?? "nil"
            return "extraCount=\(extra.count) nonZero=\(nonZeroCount) firstJoint=\(firstJointText) firstDeg=\(firstNonZeroDeg) maxDeg=\(maxDeg)"
        }()

        return "source=\(debugSourceKeySummary(cachedSkeletonSourceKey)) skeleton=\(cachedSkeleton != nil) lines=\(cachedSkeletonLines != nil) bindTRS=\(cachedBindLocalTRS?.count ?? 0) palette=\(paletteJointMatricesModel?.count ?? 0) \(poseSummary)"
    }

    @discardableResult
    private func cacheLoadedSkeletonIfNeeded(
        _ skeleton: GltfSkeletonDebugLoader.SkeletonDebugData,
        sourceKey: SkeletonSourceKey
    ) -> GltfSkeletonDebugLoader.SkeletonDebugData {
        updateSkeletonSourceIfNeeded(sourceKey)
        if cachedSkeleton == nil {
            cachedSkeleton = skeleton
        }
        if cachedSkeletonLines == nil {
            cachedSkeletonLines = skeletonLines(from: skeleton)
        }
        return cachedSkeleton ?? skeleton
    }

    func ensureSkeletonLoadedIfNeeded(
        assets: AssetManager,
        resource: RenderMeshResource
    ) -> GltfSkeletonDebugLoader.SkeletonDebugData? {
        guard let skeleton = assets.getOrLoadRuntimeSkeletonDebugFactsAdaptedToMesh(for: resource) else {
            clearLoadedSkeletonCache()
            return nil
        }
        return cacheLoadedSkeletonIfNeeded(skeleton, sourceKey: skeletonSourceKey(for: resource))
    }

    func ensureSkeletonLoadedIfNeeded(
        assetHandle: RuntimeSkeletalAssetHandle,
        skeleton: GltfSkeletonDebugLoader.SkeletonDebugData
    ) -> GltfSkeletonDebugLoader.SkeletonDebugData? {
        cacheLoadedSkeletonIfNeeded(skeleton, sourceKey: .runtimeSkeletalAsset(assetHandle))
    }

    func ensureSkeletonLinesLoadedIfNeeded(
        assets: AssetManager,
        resource: RenderMeshResource
    ) -> GltfSkeletonLoader.SkeletonLines? {
        guard let skeleton = assets.getOrLoadRuntimeSkeletonDebugFactsAdaptedToMesh(for: resource) else {
            clearLoadedSkeletonCache()
            return nil
        }
        _ = cacheLoadedSkeletonIfNeeded(skeleton, sourceKey: skeletonSourceKey(for: resource))
        return cachedSkeletonLines
    }

    func ensureSkeletonLinesLoadedIfNeeded(
        assetHandle: RuntimeSkeletalAssetHandle,
        skeleton: GltfSkeletonDebugLoader.SkeletonDebugData
    ) -> GltfSkeletonLoader.SkeletonLines? {
        _ = cacheLoadedSkeletonIfNeeded(skeleton, sourceKey: .runtimeSkeletalAsset(assetHandle))
        return cachedSkeletonLines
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

    func getExtraLocalRotation(jointIndex j: Int) -> simd_quatf {
        ensureEditPoseCaches()
        guard let extra = cachedExtraLocalRot, j >= 0, j < extra.count else {
            return simd_quatf(angle: 0, axis: SIMD3<Float>(0, 0, 1))
        }
        return extra[j]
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

    func applyRotationAbsolute(jointIndex j: Int, axisLocal: SIMD3<Float>, angleRad: Float, startExtraRot: simd_quatf) {
        ensureEditPoseCaches()
        guard var extra = cachedExtraLocalRot, j >= 0, j < extra.count else { return }
        let dq = simd_quatf(angle: angleRad, axis: axisLocal)
        extra[j] = simd_normalize(startExtraRot * dq)
        cachedExtraLocalRot = extra
        _ = rebuildPalette()
    }

    @discardableResult
    func restorePoseFromPaletteModel(_ palette: [simd_float4x4]) -> Bool {
        ensureEditPoseCaches()
        guard let skel = cachedSkeleton else { return false }
        let jointCount = skel.jointParents.count
        guard jointCount > 0,
              palette.count == jointCount,
              skel.inverseBindMatrices.count == jointCount,
              let bindTRS = cachedBindLocalTRS,
              bindTRS.count == jointCount else {
            return false
        }

        var globalAnimated: [simd_float4x4] = []
        globalAnimated.reserveCapacity(jointCount)
        for j in 0..<jointCount {
            globalAnimated.append(palette[j] * simd_inverse(skel.inverseBindMatrices[j]))
        }

        var localAnimated: [simd_float4x4] = Array(repeating: matrix_identity_float4x4, count: jointCount)
        for j in 0..<jointCount {
            let parent = skel.jointParents[j]
            if parent >= 0 && parent < jointCount {
                localAnimated[j] = simd_inverse(globalAnimated[parent]) * globalAnimated[j]
            } else {
                localAnimated[j] = globalAnimated[j]
            }
        }

        var restoredExtra: [simd_quatf] = []
        restoredExtra.reserveCapacity(jointCount)
        for j in 0..<jointCount {
            let bind = bindTRS[j]
            let animated = decomposeTRS(localAnimated[j])
            let extra = simd_normalize(simd_inverse(bind.r) * animated.r)
            restoredExtra.append(extra)
        }

        cachedExtraLocalRot = restoredExtra
        _ = rebuildPalette()
        return paletteJointMatricesModel?.count == jointCount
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

    func gizmoFrameForJoint(
        _ jointIndex: Int,
        viewMatrix: simd_float4x4,
        modelMatrix: simd_float4x4
    ) -> GizmoFrame? {
        guard let skel = cachedSkeleton else { return nil }
        let jointCount = skel.jointParents.count
        guard jointIndex >= 0,
              jointIndex < jointCount,
              skel.jointBindGlobalsModel.count == jointCount,
              skel.inverseBindMatrices.count == jointCount,
              skel.jointBindPositionsModel.count == jointCount
        else { return nil }

        ensureEditPoseCaches()
        let palette = paletteJointMatricesModel ?? rebuildPalette()
        guard let palette, palette.count == jointCount else { return nil }

        @inline(__always)
        func jointPosModel(_ j: Int) -> SIMD3<Float> {
            let p0 = skel.jointBindPositionsModel[j]
            let hp = simd_mul(palette[j], SIMD4<Float>(p0.x, p0.y, p0.z, 1))
            return SIMD3<Float>(hp.x, hp.y, hp.z)
        }

        let posJ = jointPosModel(jointIndex)
        let parentIndex = skel.jointParents[jointIndex]
        let posP: SIMD3<Float> = {
            if parentIndex >= 0, parentIndex < jointCount { return jointPosModel(parentIndex) }
            return posJ + SIMD3<Float>(0, 0.2, 0)
        }()

        let center = posJ

        let basis: (x: SIMD3<Float>, y: SIMD3<Float>, z: SIMD3<Float>) = {
            switch facingMode {
            case .local:
                return jointBasisModelForJoint(jointIndex) ?? (
                    SIMD3<Float>(1, 0, 0),
                    SIMD3<Float>(0, 1, 0),
                    SIMD3<Float>(0, 0, 1)
                )
            case .screen:
                // Billboard: camera basis in MODEL space.
                let viewModel = viewMatrix * modelMatrix
                let invViewModel = simd_inverse(viewModel)
                var right = SIMD3<Float>(invViewModel.columns.0.x, invViewModel.columns.0.y, invViewModel.columns.0.z)
                var up = SIMD3<Float>(invViewModel.columns.1.x, invViewModel.columns.1.y, invViewModel.columns.1.z)
                let r2 = simd_length_squared(right)
                if r2 > 1e-12 { right /= sqrt(r2) } else { right = SIMD3<Float>(1, 0, 0) }
                up -= right * simd_dot(right, up)
                let u2 = simd_length_squared(up)
                if u2 > 1e-12 { up /= sqrt(u2) } else { up = SIMD3<Float>(0, 1, 0) }
                var forward = simd_cross(right, up)
                let f2 = simd_length_squared(forward)
                if f2 > 1e-12 { forward /= sqrt(f2) } else { forward = SIMD3<Float>(0, 0, 1) }
                return (right, up, forward)
            }
        }()

        let radius: Float = {
            if fixedWorldRadiusEnabled {
                return max(0, fixedWorldRadius / approxUniformScale(modelMatrix))
            }
            let minR: Float = 0.06
            let maxR: Float = 0.18
            let boneLen = simd_length(posJ - posP)
            let r = boneLen * 0.35
            return min(maxR, max(minR, r.isFinite ? r : minR))
        }()

        return GizmoFrame(center: center, x: basis.x, y: basis.y, z: basis.z, radius: radius)
    }

    func gizmoRayModel(
        positionPxTopLeft p: CGPoint,
        viewportRectPxTopLeft vp: CGRect,
        lens: PerspectiveLens,
        viewMatrix: simd_float4x4,
        modelMatrix: simd_float4x4
    ) -> (ro: SIMD3<Float>, rd: SIMD3<Float>)? {
        guard vp.width > 1, vp.height > 1 else { return nil }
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
        return (n, rd)
    }

    func gizmoHitTestAxis(
        positionPxTopLeft p: CGPoint,
        viewportRectPxTopLeft vp: CGRect,
        lens: PerspectiveLens,
        viewMatrix: simd_float4x4,
        modelMatrix: simd_float4x4,
        jointIndex: Int
    ) -> GizmoAxis? {
        guard let ray = gizmoRayModel(positionPxTopLeft: p, viewportRectPxTopLeft: vp, lens: lens, viewMatrix: viewMatrix, modelMatrix: modelMatrix) else { return nil }
        guard var frame = gizmoFrameForJoint(jointIndex, viewMatrix: viewMatrix, modelMatrix: modelMatrix) else { return nil }
        let viewModel = viewMatrix * modelMatrix
        if fixedSizeEnabled {
            let aspect = Float(vp.width / vp.height)
            let proj = lens.projectionMatrix(aspect: aspect)
            if let r = GizmoSizing.modelRadiusForScreenDiameterPx(
                centerModel: frame.center,
                diameterPx: fixedDiameterPx,
                viewModel: viewModel,
                proj: proj,
                viewportRectPxTopLeft: vp,
                clampRadiusModel: 0.03...0.60
            ) {
                frame.radius = r
            }
        }
        let tubeRadiusModel = estimateGizmoTubeRadiusModel(
            centerModel: frame.center,
            viewportRectPxTopLeft: vp,
            lens: lens,
            viewMatrix: viewMatrix,
            modelMatrix: modelMatrix,
            desiredTubeRadiusPx: 4.0
        )
        return gizmoHitTestAxis(ray: ray, frame: frame, tubeRadiusModel: tubeRadiusModel, viewModel: viewModel)
    }

    private func gizmoHitTestAxis(
        ray: (ro: SIMD3<Float>, rd: SIMD3<Float>),
        frame: GizmoFrame,
        tubeRadiusModel: Float,
        viewModel: simd_float4x4
    ) -> GizmoAxis? {
        // For torus tube, a robust hit-test is the minimal distance between the pointer ray and the ring centerline.
        // We approximate the circle as a polyline and compute closest distance to each segment.
        let ro = ray.ro
        let rd = ray.rd

        let tubeR = max(0.006, tubeRadiusModel)
        let hitRadius = max(0.012, tubeR * 1.25)
        let hitRadius2 = hitRadius * hitRadius

        let segs = 64
        let twoPi = Float.pi * 2
        let faceOnThreshold: Float = 0.95
        let view3 = simd_float3x3(columns: (
            SIMD3<Float>(viewModel.columns.0.x, viewModel.columns.0.y, viewModel.columns.0.z),
            SIMD3<Float>(viewModel.columns.1.x, viewModel.columns.1.y, viewModel.columns.1.z),
            SIMD3<Float>(viewModel.columns.2.x, viewModel.columns.2.y, viewModel.columns.2.z)
        ))
        let centerView4 = simd_mul(viewModel, SIMD4<Float>(frame.center.x, frame.center.y, frame.center.z, 1))
        let centerViewZ = centerView4.z

        @inline(__always)
        func clamp01(_ x: Float) -> Float { max(0, min(1, x)) }

        /// Returns minimal distance^2 between ray (t>=0) and segment (u in [0,1]) and the corresponding t,u.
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

        @inline(__always)
        func clipSegmentToFrontHalf(p0: SIMD3<Float>, p1: SIMD3<Float>) -> (SIMD3<Float>, SIMD3<Float>)? {
            let z0 = simd_mul(viewModel, SIMD4<Float>(p0.x, p0.y, p0.z, 1)).z
            let z1 = simd_mul(viewModel, SIMD4<Float>(p1.x, p1.y, p1.z, 1)).z
            // In our RH view space, points in front have negative z, and nearer means z is closer to 0 (greater).
            // So the "camera-facing / nearer" half is z >= centerViewZ.
            let f0 = z0 >= centerViewZ
            let f1 = z1 >= centerViewZ
            if f0 && f1 { return (p0, p1) }
            if !f0 && !f1 { return nil }
            let dz = z1 - z0
            if abs(dz) < 1e-8 { return f0 ? (p0, p0) : (p1, p1) }
            let t = (centerViewZ - z0) / dz
            let alpha = max(0, min(1, t))
            let pc = p0 + (p1 - p0) * alpha
            return f0 ? (p0, pc) : (pc, p1)
        }

        @inline(__always)
        func scoreForRingFrontBack(u: SIMD3<Float>, v: SIMD3<Float>) -> (front: Float, back: Float) {
            // Face-on detection (same rule as renderer): if ring plane normal points to camera, show FULL ring.
            var normalModel = simd_cross(u, v)
            let nl2 = simd_length_squared(normalModel)
            if nl2 > 1e-12 { normalModel /= sqrt(nl2) } else { normalModel = SIMD3<Float>(0, 0, 1) }
            var normalView = simd_mul(view3, normalModel)
            let nv2 = simd_length_squared(normalView)
            if nv2 > 1e-12 { normalView /= sqrt(nv2) } else { normalView = SIMD3<Float>(0, 0, 1) }
            let faceOn = abs(normalView.z) >= faceOnThreshold

            // Keep in sync with Renderer dashed-back-half style.
            let backDashStride: Int = 2

            var bestFront: Float = .greatestFiniteMagnitude
            var bestBack: Float = .greatestFiniteMagnitude
            for i in 0..<segs {
                let t0 = (Float(i) / Float(segs)) * twoPi
                let t1 = (Float(i + 1) / Float(segs)) * twoPi
                let c0 = cosf(t0), s0 = sinf(t0)
                let c1 = cosf(t1), s1 = sinf(t1)
                let p0 = frame.center + (u * (c0 * frame.radius) + v * (s0 * frame.radius))
                let p1 = frame.center + (u * (c1 * frame.radius) + v * (s1 * frame.radius))

                if faceOn {
                    let c = closestRaySegment(ro: ro, rd: rd, a: p0, b: p1)
                    if c.dist2 < bestFront { bestFront = c.dist2 }
                    continue
                }

                if facingMode == .screen {
                    // Screen mode keeps front-half only behavior.
                    guard let clipped = clipSegmentToFrontHalf(p0: p0, p1: p1) else { continue }
                    let q0 = clipped.0
                    let q1 = clipped.1
                    if simd_length_squared(q1 - q0) < 1e-10 { continue }
                    let c = closestRaySegment(ro: ro, rd: rd, a: q0, b: q1)
                    if c.dist2 < bestFront { bestFront = c.dist2 }
                    continue
                }

                // Local mode: allow back-half picking, but keep front-half priority.
                let z0 = simd_mul(viewModel, SIMD4<Float>(p0.x, p0.y, p0.z, 1)).z
                let z1 = simd_mul(viewModel, SIMD4<Float>(p1.x, p1.y, p1.z, 1)).z
                let front0 = z0 >= centerViewZ
                let front1 = z1 >= centerViewZ

                @inline(__always)
                func considerFront(a: SIMD3<Float>, b: SIMD3<Float>) {
                    if simd_length_squared(b - a) < 1e-10 { return }
                    let c = closestRaySegment(ro: ro, rd: rd, a: a, b: b)
                    if c.dist2 < bestFront { bestFront = c.dist2 }
                }

                @inline(__always)
                func considerBackDashed(a: SIMD3<Float>, b: SIMD3<Float>) {
                    if backDashStride > 0, (i % backDashStride) != 0 { return } // keep dashed holes non-pickable
                    if simd_length_squared(b - a) < 1e-10 { return }
                    let c = closestRaySegment(ro: ro, rd: rd, a: a, b: b)
                    if c.dist2 < bestBack { bestBack = c.dist2 }
                }

                if front0 && front1 {
                    considerFront(a: p0, b: p1)
                } else if !front0 && !front1 {
                    considerBackDashed(a: p0, b: p1)
                } else {
                    let dz = z1 - z0
                    if abs(dz) < 1e-8 {
                        if front0 { considerFront(a: p0, b: p0) }
                        else { considerBackDashed(a: p0, b: p0) }
                    } else {
                        let t = (centerViewZ - z0) / dz
                        let alpha = max(0, min(1, t))
                        let pc = p0 + (p1 - p0) * alpha
                        if front0 {
                            considerFront(a: p0, b: pc)
                            considerBackDashed(a: pc, b: p1)
                        } else {
                            considerBackDashed(a: p0, b: pc)
                            considerFront(a: pc, b: p1)
                        }
                    }
                }
            }
            return (bestFront, bestBack)
        }

        // X ring: YZ plane; Y ring: XZ plane; Z ring: XY plane.
        let dx = scoreForRingFrontBack(u: frame.y, v: frame.z)
        let dy = scoreForRingFrontBack(u: frame.x, v: frame.z)
        let dz = scoreForRingFrontBack(u: frame.x, v: frame.y)

        // Front-half priority: prefer any front hit over any back hit.
        var bestFront: (axis: GizmoAxis, d2: Float)? = nil
        if dx.front < hitRadius2 { bestFront = (axis: .x, d2: dx.front) }
        if dy.front < hitRadius2 {
            if bestFront == nil || dy.front < bestFront!.d2 { bestFront = (axis: .y, d2: dy.front) }
        }
        if dz.front < hitRadius2 {
            if bestFront == nil || dz.front < bestFront!.d2 { bestFront = (axis: .z, d2: dz.front) }
        }
        if let bestFront { return bestFront.axis }

        var bestBack: (axis: GizmoAxis, d2: Float)? = nil
        if dx.back < hitRadius2 { bestBack = (axis: .x, d2: dx.back) }
        if dy.back < hitRadius2 {
            if bestBack == nil || dy.back < bestBack!.d2 { bestBack = (axis: .y, d2: dy.back) }
        }
        if dz.back < hitRadius2 {
            if bestBack == nil || dz.back < bestBack!.d2 { bestBack = (axis: .z, d2: dz.back) }
        }
        return bestBack?.axis
    }

    func gizmoAngleAtPointerPx(
        positionPxTopLeft p: CGPoint,
        viewportRectPxTopLeft vp: CGRect,
        lens: PerspectiveLens,
        viewMatrix: simd_float4x4,
        modelMatrix: simd_float4x4,
        jointIndex: Int,
        axis: GizmoAxis
    ) -> Float? {
#if DEBUG
        if debugRingDragActive {
            assertionFailure("gizmoAngleAtPointerPx(... jointIndex ...) must not be used during ring drag; use gizmoAngleAtPointerPxUsingLatchedFrame(... frame ...).")
        }
#endif
        guard let ray = gizmoRayModel(positionPxTopLeft: p, viewportRectPxTopLeft: vp, lens: lens, viewMatrix: viewMatrix, modelMatrix: modelMatrix) else { return nil }
        guard let frame = gizmoFrameForJoint(jointIndex, viewMatrix: viewMatrix, modelMatrix: modelMatrix) else { return nil }
        return gizmoAngleAtPointer(ray: ray, frame: frame, axis: axis)
    }

    /// Pointer->angle using an explicit (latched) gizmo frame.
    ///
    /// Used to avoid feedback loops during dragging: when the joint pose changes every tick,
    /// recomputing the frame would change the angle mapping even if the pointer is stationary.
    func gizmoAngleAtPointerPxUsingLatchedFrame(
        positionPxTopLeft p: CGPoint,
        viewportRectPxTopLeft vp: CGRect,
        lens: PerspectiveLens,
        viewMatrix: simd_float4x4,
        modelMatrix: simd_float4x4,
        frame: GizmoFrame,
        axis: GizmoAxis
    ) -> Float? {
        guard let ray = gizmoRayModel(positionPxTopLeft: p, viewportRectPxTopLeft: vp, lens: lens, viewMatrix: viewMatrix, modelMatrix: modelMatrix) else { return nil }
        return gizmoAngleAtPointer(ray: ray, frame: frame, axis: axis)
    }

    private func gizmoAngleAtPointer(ray: (ro: SIMD3<Float>, rd: SIMD3<Float>), frame: GizmoFrame, axis: GizmoAxis) -> Float? {
        let ro = ray.ro
        let rd = ray.rd

        let normalRaw: SIMD3<Float> = {
            switch axis {
            case .x: return frame.x
            case .y: return frame.y
            case .z: return frame.z
            }
        }()

        @inline(__always)
        func safeNormalize(_ v: SIMD3<Float>) -> SIMD3<Float>? {
            let l2 = simd_length_squared(v)
            if l2 < 1e-12 { return nil }
            return v / sqrt(l2)
        }

        guard let normal = safeNormalize(normalRaw) else { return nil }

        // Robust angle: ray-plane intersection preferred.
        // If the ray is nearly parallel to the ring plane, reject this frame (keep previous angle).
        let denom = simd_dot(rd, normal)
        if abs(denom) < 1e-6 { return nil }
        let t = simd_dot((frame.center - ro), normal) / denom
        if t < 0 { return nil }
        let hit = ro + rd * t
        let v = hit - frame.center
        let vPlane = v - normal * simd_dot(normal, v)
        let len2 = simd_length_squared(vPlane)
        if len2 < 1e-10 { return nil }

        // Normalize the frame basis used for atan2 to reduce drift.
        let fx = safeNormalize(frame.x) ?? SIMD3<Float>(1, 0, 0)
        let fy = safeNormalize(frame.y) ?? SIMD3<Float>(0, 1, 0)
        let fz = safeNormalize(frame.z) ?? SIMD3<Float>(0, 0, 1)

        switch axis {
        case .x:
            let cy = simd_dot(vPlane, fy)
            let cz = simd_dot(vPlane, fz)
            return atan2f(cz, cy)
        case .y:
            let cx = simd_dot(vPlane, fx)
            let cz = simd_dot(vPlane, fz)
            return atan2f(cz, cx)
        case .z:
            let cx = simd_dot(vPlane, fx)
            let cy = simd_dot(vPlane, fy)
            return atan2f(cy, cx)
        }
    }

    private func estimateGizmoTubeRadiusModel(
        centerModel: SIMD3<Float>,
        viewportRectPxTopLeft vp: CGRect,
        lens: PerspectiveLens,
        viewMatrix: simd_float4x4,
        modelMatrix: simd_float4x4,
        desiredTubeRadiusPx: Float
    ) -> Float {
        let W = Float(vp.width)
        let H = Float(vp.height)
        if W <= 1 || H <= 1 { return 0.02 }

        let aspect = Float(vp.width / vp.height)
        let proj = lens.projectionMatrix(aspect: aspect)
        let viewModel = viewMatrix * modelMatrix
        let mvp = proj * viewModel

        let invViewModel = simd_inverse(viewModel)
        var rightModel = SIMD3<Float>(invViewModel.columns.0.x, invViewModel.columns.0.y, invViewModel.columns.0.z)
        let r2 = simd_length_squared(rightModel)
        if r2 > 1e-12 { rightModel /= sqrt(r2) } else { rightModel = SIMD3<Float>(1, 0, 0) }

        @inline(__always)
        func projectPxTopLeft(_ p: SIMD3<Float>) -> SIMD2<Float>? {
            let hp = simd_mul(mvp, SIMD4<Float>(p.x, p.y, p.z, 1))
            if hp.w <= 1e-6 { return nil }
            let ndc = hp / hp.w
            if !ndc.x.isFinite || !ndc.y.isFinite { return nil }
            let x01 = ndc.x * 0.5 + 0.5
            let y01 = ndc.y * 0.5 + 0.5
            let xPx = Float(vp.minX) + x01 * W
            let yPx = Float(vp.minY) + (1.0 - y01) * H
            return SIMD2<Float>(xPx, yPx)
        }

        guard let c0 = projectPxTopLeft(centerModel),
              let c1 = projectPxTopLeft(centerModel + rightModel) else {
            return 0.02
        }
        let d = c1 - c0
        let pxPerModel = max(1e-4, simd_length(d))
        let raw = desiredTubeRadiusPx / pxPerModel
        let minR: Float = 0.006
        let maxR: Float = 0.05
        return min(maxR, max(minR, raw.isFinite ? raw : minR))
    }

    func cpuPickJointIndex(
        positionPxTopLeft p: CGPoint,
        viewportRectPxTopLeft vp: CGRect,
        lens: PerspectiveLens,
        viewMatrix: simd_float4x4,
        modelMatrix: simd_float4x4,
        skeletonStyle: RenderDebugSkeletonStyle
    ) -> Int? {
        cpuPickJointIndexDetailed(
            positionPxTopLeft: p,
            viewportRectPxTopLeft: vp,
            lens: lens,
            viewMatrix: viewMatrix,
            modelMatrix: modelMatrix,
            skeletonStyle: skeletonStyle
        ).hit
    }

    struct CpuPickDiagnostics: Equatable {
        /// Closest segment by distance (even if not within hit threshold).
        var closestJointIndex: Int? = nil
        var closestDistModel: Float = .greatestFiniteMagnitude
        var closestRadiusModel: Float = 0
        /// Best hit (within threshold) by smallest ray t.
        var hitJointIndex: Int? = nil
        var hitT: Float = .greatestFiniteMagnitude
        /// Data-source sanity.
        var usedSkeletonLines: Bool = false
        var jointCount: Int = 0
    }

    func cpuPickJointIndexDetailed(
        positionPxTopLeft p: CGPoint,
        viewportRectPxTopLeft vp: CGRect,
        lens: PerspectiveLens,
        viewMatrix: simd_float4x4,
        modelMatrix: simd_float4x4,
        skeletonStyle: RenderDebugSkeletonStyle,
        pickingStrategy: MotionEditorBonePickingStrategy = .rayCappedCylinderA1
    ) -> (hit: Int?, diag: CpuPickDiagnostics) {
        var diag = CpuPickDiagnostics()

        guard let skel = cachedSkeleton else { return (nil, diag) }
        guard vp.width > 1, vp.height > 1 else { return (nil, diag) }

        // Ensure palette exists (equivalent rest pose if no edits applied yet).
        ensureEditPoseCaches()
        let palette = paletteJointMatricesModel ?? rebuildPalette()
        guard let palette, palette.count == skel.jointParents.count else { return (nil, diag) }

        // Prefer the same skeleton-line data source used by `Renderer` for debug skeleton drawing.
        let (bindPos, parents, usedLines): ([SIMD3<Float>], [Int], Bool) = {
            if let lines = cachedSkeletonLines,
               lines.jointPositionsModel.count == palette.count,
               lines.jointParents.count == palette.count {
                return (lines.jointPositionsModel, lines.jointParents, true)
            }
            return (skel.jointBindPositionsModel, skel.jointParents, false)
        }()
        diag.usedSkeletonLines = usedLines
        diag.jointCount = bindPos.count

        guard bindPos.count == parents.count, !bindPos.isEmpty else { return (nil, diag) }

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
        if !xNdc.isFinite || !yNdc.isFinite { return (nil, diag) }

        let nearClip = SIMD4<Float>(xNdc, yNdc, 0.0, 1.0)
        let farClip = SIMD4<Float>(xNdc, yNdc, 1.0, 1.0)
        let n4 = simd_mul(invMvp, nearClip)
        let f4 = simd_mul(invMvp, farClip)
        if abs(n4.w) < 1e-10 || abs(f4.w) < 1e-10 { return (nil, diag) }
        let n = SIMD3<Float>(n4.x / n4.w, n4.y / n4.w, n4.z / n4.w)
        let f = SIMD3<Float>(f4.x / f4.w, f4.y / f4.w, f4.z / f4.w)
        let d = f - n
        let d2 = simd_length_squared(d)
        if d2 < 1e-12 { return (nil, diag) }
        let rd = d / sqrt(d2)
        let ro = n

        let baseRadius: Float = {
            switch skeletonStyle {
            case .lines:
                return 0.02
            case .rods3D(let radiusModel, _, _):
                return max(0, radiusModel)
            case .rods3DJointSpheres(let rodRadiusModel, _, _, _, _):
                return max(0, rodRadiusModel)
            case .rods3DJointSpheresFixedWorld(let rodRadiusWorld, _, _, _, _):
                // Picking runs in MODEL space; convert fixed world-space radius back to
                // an equivalent model-space thickness so hit testing matches renderer output.
                return max(0, rodRadiusWorld / approxUniformScale(modelMatrix))
            case .octahedral3D(let radiusModel):
                return max(0, radiusModel)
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

        @inline(__always)
        func rayHitCappedCylinder(ro: SIMD3<Float>, rd: SIMD3<Float>, a: SIMD3<Float>, b: SIMD3<Float>, radius: Float, capped: Bool) -> Float? {
            let ab = b - a
            let len2 = simd_length_squared(ab)
            if len2 < 1e-12 { return nil }
            let len = sqrt(len2)
            let w = ab / len // axis

            // Decompose into components perpendicular to axis.
            let dp = ro - a
            let md = rd - w * simd_dot(rd, w)
            let mn = dp - w * simd_dot(dp, w)
            let A = simd_dot(md, md)
            let B = 2 * simd_dot(mn, md)
            let C = simd_dot(mn, mn) - radius * radius

            var bestT: Float? = nil

            // Side hit (infinite cylinder -> clamp to segment y in [0, len]).
            if A > 1e-12 {
                let disc = B * B - 4 * A * C
                if disc >= 0 {
                    let s = sqrt(disc)
                    let inv2A = 0.5 / A
                    let t0 = (-B - s) * inv2A
                    let t1 = (-B + s) * inv2A

                    @inline(__always)
                    func acceptSide(_ t: Float) {
                        if t < 0 { return }
                        let y = simd_dot(w, (dp + rd * t)) // along axis from a
                        if y < 0 || y > len { return }
                        if bestT == nil || t < bestT! { bestT = t }
                    }

                    acceptSide(t0)
                    acceptSide(t1)
                }
            }

            guard capped else { return bestT }

            // Cap hits: disks at y=0 (point a) and y=len (point b).
            let denom = simd_dot(rd, w)
            if abs(denom) > 1e-8 {
                @inline(__always)
                func acceptCap(point c: SIMD3<Float>, yTarget: Float) {
                    let t = simd_dot((c - ro), w) / denom
                    if t < 0 { return }
                    let p = ro + rd * t
                    let y = simd_dot(w, (p - a))
                    let eps = max(1e-4, len * 1e-4)
                    if y < -eps || y > len + eps { return }
                    let radial = (p - a) - w * y
                    if simd_length_squared(radial) <= radius * radius {
                        if bestT == nil || t < bestT! { bestT = t }
                    }
                }
                acceptCap(point: a, yTarget: 0)
                acceptCap(point: b, yTarget: len)
            }

            return bestT
        }

        @inline(__always)
        func rayHitSphere(ro: SIMD3<Float>, rd: SIMD3<Float>, center: SIMD3<Float>, radius: Float) -> Float? {
            let r = max(0, radius)
            if r <= 0 { return nil }
            let oc = ro - center
            // rd is normalized => quadratic is t^2 + 2*b*t + c = 0
            let b = simd_dot(oc, rd)
            let c = simd_dot(oc, oc) - r * r
            let disc = b * b - c
            if disc < 0 { return nil }
            let s = sqrt(disc)
            let t0 = -b - s
            if t0 >= 0 { return t0 }
            let t1 = -b + s
            if t1 >= 0 { return t1 }
            return nil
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
            let radius = min(baseRadius, len * 0.45) // STRICT: match renderer rods3D
            if radius <= 0 { continue }

            let sphereRadiusScale: Float? = {
                switch skeletonStyle {
                case .rods3DJointSpheres(_, _, let sphereRadiusScale, _, _):
                    return sphereRadiusScale
                case .rods3DJointSpheresFixedWorld(_, _, let sphereRadiusScale, _, _):
                    return sphereRadiusScale
                default:
                    return nil
                }
            }()

            let c = closestRaySegment(ro: ro, rd: rd, a: a, b: b)
            let dist2 = c.dist2
            if dist2 < diag.closestDistModel {
                diag.closestDistModel = dist2
                diag.closestJointIndex = i
                diag.closestRadiusModel = radius
            }
            switch pickingStrategy {
            case .rayCappedCylinderA1:
                // Only meaningful for rods3D; for other styles, fall back to closest-axis heuristic.
                let capped: Bool = {
                    if case .rods3D(_, _, let capped) = skeletonStyle { return capped }
                    return true
                }()
                if let t = rayHitCappedCylinder(ro: ro, rd: rd, a: a, b: b, radius: radius, capped: capped), t < bestT {
                    bestT = t
                    bestJ = i
                }
                if let s = sphereRadiusScale {
                    let sr = radius * max(0.01, s)
                    if let t = rayHitSphere(ro: ro, rd: rd, center: a, radius: sr), t < bestT {
                        bestT = t
                        bestJ = i
                    }
                    if let t = rayHitSphere(ro: ro, rd: rd, center: b, radius: sr), t < bestT {
                        bestT = t
                        bestJ = i
                    }
                }

            case .triangleMeshReserved, .gpuPickReserved:
                // Reserved: keep behavior safe by falling back to the previous heuristic.
                if dist2 <= radius * radius, c.t < bestT {
                    bestT = c.t
                    bestJ = i
                }
                if let s = sphereRadiusScale {
                    let sr = radius * max(0.01, s)
                    let dA2 = simd_length_squared(simd_cross(rd, (a - ro)))
                    let dB2 = simd_length_squared(simd_cross(rd, (b - ro)))
                    if dA2 <= sr * sr, c.t < bestT {
                        bestT = c.t
                        bestJ = i
                    } else if dB2 <= sr * sr, c.t < bestT {
                        bestT = c.t
                        bestJ = i
                    }
                }
            }
        }
        diag.hitJointIndex = bestJ
        diag.hitT = bestT
        return (bestJ, diag)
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

