import Foundation
import simd

extension simd_float4x4 {
    static func translation(_ t: SIMD3<Float>) -> simd_float4x4 {
        var m = matrix_identity_float4x4
        m.columns.3 = SIMD4<Float>(t.x, t.y, t.z, 1)
        return m
    }

    static func rotation(radians: Float, axis: SIMD3<Float>) -> simd_float4x4 {
        let q = simd_quatf(angle: radians, axis: simd_normalize(axis))
        return simd_float4x4(q)
    }

    /// Right-handed lookAt matrix (Metal-friendly column-major).
    static func lookAtRH(eye: SIMD3<Float>, center: SIMD3<Float>, up: SIMD3<Float>) -> simd_float4x4 {
        let f = simd_normalize(center - eye)
        let s = simd_normalize(simd_cross(f, up))
        let u = simd_cross(s, f)

        let col0 = SIMD4<Float>(s.x, s.y, s.z, 0)
        let col1 = SIMD4<Float>(u.x, u.y, u.z, 0)
        let col2 = SIMD4<Float>(-f.x, -f.y, -f.z, 0)
        let col3 = SIMD4<Float>(-simd_dot(s, eye), -simd_dot(u, eye), simd_dot(f, eye), 1)

        return simd_float4x4(columns: (col0, col1, col2, col3))
    }

    /// Right-handed perspective projection with Z in [0, 1] (Metal / D3D style).
    static func perspectiveRH_ZO(fovYRadians: Float, aspect: Float, nearZ: Float, farZ: Float) -> simd_float4x4 {
        let yScale = 1 / tan(fovYRadians * 0.5)
        let xScale = yScale / aspect
        let zScale = farZ / (nearZ - farZ)
        let wzScale = (farZ * nearZ) / (nearZ - farZ)

        let col0 = SIMD4<Float>(xScale, 0, 0, 0)
        let col1 = SIMD4<Float>(0, yScale, 0, 0)
        let col2 = SIMD4<Float>(0, 0, zScale, -1)
        let col3 = SIMD4<Float>(0, 0, wzScale, 0)

        return simd_float4x4(columns: (col0, col1, col2, col3))
    }
}

