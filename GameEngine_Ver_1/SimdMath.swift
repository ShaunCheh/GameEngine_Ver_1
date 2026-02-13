import simd

extension simd_float4x4 {
    /// Right-handed look-at matrix.
    /// Convention: in view space, objects in front of the camera have negative z.
    static func lookAtRH(eye: SIMD3<Float>, center: SIMD3<Float>, up: SIMD3<Float>) -> simd_float4x4 {
        let f = simd_normalize(center - eye)
        let s = simd_normalize(simd_cross(f, up))
        let u = simd_cross(s, f)

        // Column-major (simd_float4x4 stores columns).
        // This is the column-major form of the standard RH lookAt matrix:
        //
        // [  s.x   s.y   s.z  -dot(s,eye) ]
        // [  u.x   u.y   u.z  -dot(u,eye) ]
        // [ -f.x  -f.y  -f.z   dot(f,eye) ]
        // [   0     0     0        1      ]
        //
        // Note: rows above correspond to camera basis; columns below are the transposed layout.
        let col0 = SIMD4<Float>(s.x, u.x, -f.x, 0)
        let col1 = SIMD4<Float>(s.y, u.y, -f.y, 0)
        let col2 = SIMD4<Float>(s.z, u.z, -f.z, 0)
        let col3 = SIMD4<Float>(
            -simd_dot(s, eye),
            -simd_dot(u, eye),
            simd_dot(f, eye),
            1
        )
        return simd_float4x4(col0, col1, col2, col3)
    }

    /// Right-handed perspective projection with depth range \([0, 1]\) (Metal/D3D-style).
    /// Convention: in view space, objects in front of the camera have negative z.
    static func perspectiveRH_ZO(fovyRadians: Float, aspect: Float, nearZ: Float, farZ: Float) -> simd_float4x4 {
        precondition(aspect > 0)
        precondition(nearZ > 0 && farZ > nearZ)

        let yScale = 1 / tan(fovyRadians * 0.5)
        let xScale = yScale / aspect

        let zScale = farZ / (nearZ - farZ)
        let wzScale = (nearZ * farZ) / (nearZ - farZ)

        let col0 = SIMD4<Float>(xScale, 0, 0, 0)
        let col1 = SIMD4<Float>(0, yScale, 0, 0)
        let col2 = SIMD4<Float>(0, 0, zScale, -1)
        let col3 = SIMD4<Float>(0, 0, wzScale, 0)
        return simd_float4x4(col0, col1, col2, col3)
    }
}

