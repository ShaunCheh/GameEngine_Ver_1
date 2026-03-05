import simd

extension simd_float4x4 {
    /// Translation matrix (column-major).
    static func translation(_ t: SIMD3<Float>) -> simd_float4x4 {
        var m = matrix_identity_float4x4
        m.columns.3 = SIMD4<Float>(t.x, t.y, t.z, 1)
        return m
    }

    /// Uniform scale matrix (column-major).
    static func scaleUniform(_ s: Float) -> simd_float4x4 {
        let ss = s.isFinite ? s : 1.0
        let col0 = SIMD4<Float>(ss, 0, 0, 0)
        let col1 = SIMD4<Float>(0, ss, 0, 0)
        let col2 = SIMD4<Float>(0, 0, ss, 0)
        let col3 = SIMD4<Float>(0, 0, 0, 1)
        return simd_float4x4(col0, col1, col2, col3)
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

    /// Right-handed orthographic projection with depth range \([0, 1]\) (Metal/D3D-style).
    ///
    /// Convention:
    /// - In view space, objects in front of the camera have negative z.
    /// - Near plane is at z = -nearZ, far plane is at z = -farZ.
    static func orthographicRH_ZO(
        left: Float,
        right: Float,
        bottom: Float,
        top: Float,
        nearZ: Float,
        farZ: Float
    ) -> simd_float4x4 {
        precondition(right != left)
        precondition(top != bottom)
        precondition(nearZ > 0 && farZ > nearZ)

        let rl = right - left
        let tb = top - bottom
        let nf = nearZ - farZ

        let xScale = 2 / rl
        let yScale = 2 / tb
        let zScale = 1 / nf

        let tx = -(right + left) / rl
        let ty = -(top + bottom) / tb
        let tz = nearZ / nf

        let col0 = SIMD4<Float>(xScale, 0, 0, 0)
        let col1 = SIMD4<Float>(0, yScale, 0, 0)
        let col2 = SIMD4<Float>(0, 0, zScale, 0)
        let col3 = SIMD4<Float>(tx, ty, tz, 1)
        return simd_float4x4(col0, col1, col2, col3)
    }
}

