import simd

/// Free-fly / FPS-style camera (position + orientation).
///
/// Conventions (match `OrbitCamera`):
/// - Local axes:
///   - +X: right
///   - +Y: up
///   - +Z: out of screen (towards viewer)
/// - `orientation` maps local -> world.
/// - In view space, objects in front have negative z.
struct FlyCamera {
    var position: SIMD3<Float>
    /// Local -> world rotation.
    var orientation: simd_quatf

    init(
        position: SIMD3<Float> = SIMD3<Float>(0, -3, 0),
        // Default: Z-up world, camera is on world -Y side (so -Y points to the camera).
        orientation: simd_quatf = {
            let qX90 = simd_quatf(angle: Float.pi * 0.5, axis: SIMD3<Float>(1, 0, 0))
            return simd_normalize(qX90)
        }()
    ) {
        self.position = position
        self.orientation = simd_normalize(orientation)
    }

    // MARK: - Basis (world space)

    var right: SIMD3<Float> { orientation.act(SIMD3<Float>(1, 0, 0)) }
    var up: SIMD3<Float> { orientation.act(SIMD3<Float>(0, 1, 0)) }
    var forward: SIMD3<Float> { orientation.act(SIMD3<Float>(0, 0, -1)) }

    // MARK: - Derived transforms

    var viewMatrix: simd_float4x4 {
        simd_float4x4.lookAtRH(eye: position, center: position + forward, up: up)
    }

    // MARK: - Look control

    /// Remove camera roll by re-orthonormalizing the basis so that camera-up is as aligned
    /// as possible to `worldUp`, while keeping the current forward direction.
    ///
    /// This constrains the camera to a "no roll" manifold relative to `worldUp`:
    /// - `forward` is preserved (when valid).
    /// - `up` becomes the projection of `worldUp` onto the plane orthogonal to `forward`.
    /// - Degeneracy (forward ~ parallel to worldUp) falls back to the current up / a safe axis.
    mutating func removeRoll(worldUp: SIMD3<Float>) {
        let eps: Float = 1e-10

        // Preserve the current forward direction.
        var f = forward
        let fLen2 = simd_length_squared(f)
        if fLen2 <= eps { return }
        f /= sqrt(fLen2)

        let oldRight = right

        // Project a vector onto the plane orthogonal to f.
        @inline(__always)
        func projectOntoPlane(_ v: SIMD3<Float>) -> SIMD3<Float> {
            v - f * simd_dot(v, f)
        }

        // 1) Desired up: worldUp projected onto plane ⟂ forward.
        var upProj = projectOntoPlane(worldUp)
        var upLen2 = simd_length_squared(upProj)

        // Degenerate when forward ~ parallel to worldUp: preserve continuity using current up.
        if upLen2 <= eps {
            upProj = projectOntoPlane(up)
            upLen2 = simd_length_squared(upProj)
        }

        // Still degenerate: pick an arbitrary axis not parallel to forward.
        if upLen2 <= eps {
            // Choose the axis most orthogonal to forward (stable fallback).
            let axX = SIMD3<Float>(1, 0, 0)
            let axY = SIMD3<Float>(0, 1, 0)
            let axZ = SIMD3<Float>(0, 0, 1)
            let dx = abs(simd_dot(f, axX))
            let dy = abs(simd_dot(f, axY))
            let dz = abs(simd_dot(f, axZ))
            let safeAxis: SIMD3<Float> = (dx <= dy && dx <= dz) ? axX : ((dy <= dz) ? axY : axZ)
            upProj = projectOntoPlane(safeAxis)
            upLen2 = simd_length_squared(upProj)
            if upLen2 <= eps { return }
        }

        let upNoRoll = upProj / sqrt(upLen2)

        // 2) Right: forward × up (RH, so that right×up = -forward).
        var r = simd_cross(f, upNoRoll)
        let rLen2 = simd_length_squared(r)
        if rLen2 <= eps { return }
        r /= sqrt(rLen2)

        // 3) Recompute up to ensure orthonormal basis.
        var u = simd_cross(r, f)
        let uLen2 = simd_length_squared(u)
        if uLen2 > eps { u /= sqrt(uLen2) }

        // 4) Continuity: avoid sudden 180° flips of (right,up) around forward.
        if simd_dot(r, oldRight) < 0 {
            r = -r
            u = -u
        }

        // Build local->world rotation matrix: columns are images of local axes.
        // Local +Z corresponds to world -forward (since local -Z is forward).
        let m = simd_float3x3(columns: (r, u, -f))
        orientation = simd_normalize(simd_quatf(m))
    }

    /// Apply a mouse-look style rotation.
    ///
    /// - yaw: rotates around the camera's CURRENT up axis (world space).
    /// - pitch: rotates around the camera's CURRENT right axis (after yaw, world space).
    ///
    /// This makes the rotation axes depend on the camera's current orientation.
    mutating func look(yawDeltaRadians: Float, pitchDeltaRadians: Float) {
        if yawDeltaRadians != 0 {
            let axis = simd_normalize(up)
            orientation = simd_normalize(simd_quatf(angle: yawDeltaRadians, axis: axis) * orientation)
        }
        if pitchDeltaRadians != 0 {
            let axis = simd_normalize(right)
            orientation = simd_normalize(simd_quatf(angle: pitchDeltaRadians, axis: axis) * orientation)
        }
    }

    /// Scheme B: look using current camera axes, then remove roll relative to `worldUp`.
    /// This makes mouse-look not introduce tilt (roll).
    mutating func lookNoRoll(yawDeltaRadians: Float, pitchDeltaRadians: Float, worldUp: SIMD3<Float>) {
        if yawDeltaRadians == 0, pitchDeltaRadians == 0 { return }
        look(yawDeltaRadians: yawDeltaRadians, pitchDeltaRadians: pitchDeltaRadians)
        removeRoll(worldUp: worldUp)
    }

    /// Scheme A (FPS-style): yaw around fixed `worldUp`, pitch around the camera's current right,
    /// then remove roll relative to `worldUp`.
    ///
    /// This guarantees mouse-look never introduces camera tilt (roll).
    mutating func lookNoRollWorldUp(yawDeltaRadians: Float, pitchDeltaRadians: Float, worldUp: SIMD3<Float>) {
        if yawDeltaRadians == 0, pitchDeltaRadians == 0 { return }

        if yawDeltaRadians != 0 {
            let axis = simd_normalize(worldUp)
            orientation = simd_normalize(simd_quatf(angle: yawDeltaRadians, axis: axis) * orientation)
        }

        if pitchDeltaRadians != 0 {
            let axis = simd_normalize(right)
            orientation = simd_normalize(simd_quatf(angle: pitchDeltaRadians, axis: axis) * orientation)
        }

        removeRoll(worldUp: worldUp)
    }
}

