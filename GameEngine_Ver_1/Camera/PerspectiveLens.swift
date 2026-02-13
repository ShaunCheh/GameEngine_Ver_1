import simd

/// Perspective lens parameters for a right-handed camera.
///
/// Notes:
/// - Projection uses depth range \([0, 1]\), matching Metal.
/// - In view space, objects in front of the camera have negative z (RH convention).
struct PerspectiveLens: Equatable {
    var fovYRadians: Float
    var nearZ: Float
    var farZ: Float

    init(
        fovYRadians: Float = (60.0 * .pi) / 180.0,
        nearZ: Float = 0.1,
        farZ: Float = 100.0
    ) {
        self.fovYRadians = fovYRadians
        self.nearZ = nearZ
        self.farZ = farZ
    }

    func projectionMatrix(aspect: Float) -> simd_float4x4 {
        simd_float4x4.perspectiveRH_ZO(
            fovyRadians: fovYRadians,
            aspect: aspect,
            nearZ: nearZ,
            farZ: farZ
        )
    }
}

/// Render-facing camera data: view transform + lens.
///
/// Purpose:
/// - Move projection ownership out of `Renderer`
/// - Keep `Renderer` focused on drawing (it only needs view + lens, and computes projection per viewport aspect)
struct RenderCamera: Equatable {
    var viewMatrix: simd_float4x4
    var lens: PerspectiveLens

    init(viewMatrix: simd_float4x4, lens: PerspectiveLens) {
        self.viewMatrix = viewMatrix
        self.lens = lens
    }

    func projectionMatrix(aspect: Float) -> simd_float4x4 {
        lens.projectionMatrix(aspect: aspect)
    }

    func viewProjectionMatrix(aspect: Float) -> simd_float4x4 {
        projectionMatrix(aspect: aspect) * viewMatrix
    }
}

