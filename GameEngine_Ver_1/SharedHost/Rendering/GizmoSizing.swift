import CoreGraphics
import simd

/// Shared gizmo sizing utilities used by both rendering and CPU hit-test.
enum GizmoSizing {
    /// Convert a desired on-screen gizmo diameter (in pixels, top-left viewport space) into a model-space radius.
    ///
    /// - Parameters:
    ///   - centerModel: Gizmo center in MODEL space.
    ///   - diameterPx: Desired diameter in pixels (top-left origin). Must be > 0.
    ///   - viewModel: VIEW*MODEL matrix.
    ///   - proj: Projection matrix for the current pass.
    ///   - viewportRectPxTopLeft: Viewport rect in TOP-LEFT pixel space.
    ///   - clampRadiusModel: Optional min/max clamp for the returned radius.
    /// - Returns: Model-space radius, or nil if projection fails / viewport is invalid.
    static func modelRadiusForScreenDiameterPx(
        centerModel: SIMD3<Float>,
        diameterPx: Float,
        viewModel: simd_float4x4,
        proj: simd_float4x4,
        viewportRectPxTopLeft: CGRect,
        clampRadiusModel: ClosedRange<Float> = 0.02...0.60
    ) -> Float? {
        let W = Float(viewportRectPxTopLeft.width)
        let H = Float(viewportRectPxTopLeft.height)
        if W <= 1 || H <= 1 { return nil }
        if !diameterPx.isFinite || diameterPx <= 0 { return nil }

        // Use camera right axis (in MODEL space) as the local scale reference.
        let invViewModel = simd_inverse(viewModel)
        var rightModel = SIMD3<Float>(invViewModel.columns.0.x, invViewModel.columns.0.y, invViewModel.columns.0.z)
        let r2 = simd_length_squared(rightModel)
        if r2 > 1e-12 {
            rightModel /= sqrt(r2)
        } else {
            rightModel = SIMD3<Float>(1, 0, 0)
        }

        let mvp = proj * viewModel

        @inline(__always)
        func projectPxTopLeft(_ p: SIMD3<Float>) -> SIMD2<Float>? {
            let hp = simd_mul(mvp, SIMD4<Float>(p.x, p.y, p.z, 1))
            if hp.w <= 1e-6 { return nil }
            let ndc = hp / hp.w
            if !ndc.x.isFinite || !ndc.y.isFinite { return nil }
            let x01 = ndc.x * 0.5 + 0.5
            let y01 = ndc.y * 0.5 + 0.5
            let xPx = Float(viewportRectPxTopLeft.minX) + x01 * W
            let yPx = Float(viewportRectPxTopLeft.minY) + (1.0 - y01) * H
            return SIMD2<Float>(xPx, yPx)
        }

        guard let c0 = projectPxTopLeft(centerModel),
              let c1 = projectPxTopLeft(centerModel + rightModel) else {
            return nil
        }
        let pxPerModel = max(1e-4, simd_length(c1 - c0))
        let radiusModel = (diameterPx * 0.5) / pxPerModel
        if !radiusModel.isFinite { return nil }
        return min(clampRadiusModel.upperBound, max(clampRadiusModel.lowerBound, radiusModel))
    }
}

