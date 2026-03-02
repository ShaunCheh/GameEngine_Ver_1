import simd

/// Orthographic lens parameters for a right-handed camera.
///
/// Notes:
/// - Projection uses depth range \([0, 1]\), matching Metal.
/// - In view space, objects in front of the camera have negative z (RH convention).
struct OrthographicLens: Equatable {
    /// Half-height of the orthographic view volume in WORLD units (at the view plane).
    /// Half-width is derived as `halfHeightWorld * aspect`.
    var halfHeightWorld: Float
    var nearZ: Float
    var farZ: Float

    init(
        halfHeightWorld: Float = 1.0,
        nearZ: Float = 0.1,
        farZ: Float = 100.0
    ) {
        self.halfHeightWorld = halfHeightWorld
        self.nearZ = nearZ
        self.farZ = farZ
    }

    func projectionMatrix(aspect: Float) -> simd_float4x4 {
        let eps: Float = 1e-12
        let a = max(eps, aspect)
        let hh = max(eps, halfHeightWorld)
        let hw = hh * a
        return simd_float4x4.orthographicRH_ZO(
            left: -hw,
            right: hw,
            bottom: -hh,
            top: hh,
            nearZ: nearZ,
            farZ: farZ
        )
    }
}

