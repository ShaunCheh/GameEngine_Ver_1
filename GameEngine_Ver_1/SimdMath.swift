import simd

extension simd_float4x4 {
    /// Translation matrix (column-major).
    static func translation(_ t: SIMD3<Float>) -> simd_float4x4 {
        var m = matrix_identity_float4x4
        m.columns.3 = SIMD4<Float>(t.x, t.y, t.z, 1)
        return m
    }

    /// Rotation matrix from a quaternion (column-major).
    static func rotation(_ q: simd_quatf) -> simd_float4x4 {
        let qq = simd_normalize(q)
        let x = qq.imag.x
        let y = qq.imag.y
        let z = qq.imag.z
        let w = qq.real

        let xx = x * x
        let yy = y * y
        let zz = z * z
        let xy = x * y
        let xz = x * z
        let yz = y * z
        let wx = w * x
        let wy = w * y
        let wz = w * z

        // Column-major rotation matrix (matches simd_float4x4 storage).
        let col0 = SIMD4<Float>(1 - 2 * (yy + zz), 2 * (xy + wz), 2 * (xz - wy), 0)
        let col1 = SIMD4<Float>(2 * (xy - wz), 1 - 2 * (xx + zz), 2 * (yz + wx), 0)
        let col2 = SIMD4<Float>(2 * (xz + wy), 2 * (yz - wx), 1 - 2 * (xx + yy), 0)
        let col3 = SIMD4<Float>(0, 0, 0, 1)
        return simd_float4x4(col0, col1, col2, col3)
    }

    /// Right-handed look-at matrix.
    ///
    /// Convention (updated for Z-up world migration):
    /// - View space is right-handed.
    /// - Objects in front of the camera have **positive z**.
    ///   (i.e. camera forward is +Z in view space.)
    static func lookAtRH(eye: SIMD3<Float>, center: SIMD3<Float>, up: SIMD3<Float>) -> simd_float4x4 {
        let f = simd_normalize(center - eye)
        // Build a RH basis (right, up, forward) such that:
        // - right = up × forward
        // - upOrtho = forward × right
        let r = simd_normalize(simd_cross(up, f))
        let u = simd_cross(f, r)

        // Row-major form:
        // [  r.x   r.y   r.z  -dot(r,eye) ]
        // [  u.x   u.y   u.z  -dot(u,eye) ]
        // [  f.x   f.y   f.z  -dot(f,eye) ]
        // [   0     0     0        1      ]
        //
        // Column-major storage (simd_float4x4 stores columns):
        let col0 = SIMD4<Float>(r.x, u.x, f.x, 0)
        let col1 = SIMD4<Float>(r.y, u.y, f.y, 0)
        let col2 = SIMD4<Float>(r.z, u.z, f.z, 0)
        let col3 = SIMD4<Float>(
            -simd_dot(r, eye),
            -simd_dot(u, eye),
            -simd_dot(f, eye),
            1
        )
        return simd_float4x4(col0, col1, col2, col3)
    }

    /// Right-handed perspective projection with depth range \([0, 1]\) (Metal/D3D-style).
    ///
    /// Convention (updated for Z-up world migration):
    /// - In view space, objects in front of the camera have **positive z**.
    /// - After projection and perspective divide, z maps to \([0, 1]\) where:
    ///   - z=near -> 0
    ///   - z=far  -> 1
    static func perspectiveRH_ZO(fovyRadians: Float, aspect: Float, nearZ: Float, farZ: Float) -> simd_float4x4 {
        precondition(aspect > 0)
        precondition(nearZ > 0 && farZ > nearZ)

        let yScale = 1 / tan(fovyRadians * 0.5)
        let xScale = yScale / aspect

        // For +Z-forward view space:
        // z_ndc = (A*z + B) / z, with:
        // - z=near -> 0
        // - z=far  -> 1
        let zScale = farZ / (farZ - nearZ)
        let wzScale = (-nearZ * farZ) / (farZ - nearZ)

        let col0 = SIMD4<Float>(xScale, 0, 0, 0)
        let col1 = SIMD4<Float>(0, yScale, 0, 0)
        // w_clip = +z_view
        let col2 = SIMD4<Float>(0, 0, zScale, 1)
        let col3 = SIMD4<Float>(0, 0, wzScale, 0)
        return simd_float4x4(col0, col1, col2, col3)
    }
}

