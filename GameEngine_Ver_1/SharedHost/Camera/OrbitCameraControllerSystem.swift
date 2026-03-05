import CoreGraphics
import simd

/// Tuning parameters for orbit camera controls.
struct OrbitCameraControllerConfig: Equatable {
    var minDistance: Float = 1.2
    var maxDistance: Float = 12.0

    /// Screen-space drag rotation speed.
    var rotationSpeedRadPerPx: Float = 0.005

    /// Magnification delta -> distance units.
    var zoomSpeedUnitsPerMagnifyDelta: Float = 6.0

    /// Rotation gesture delta (rad) -> camera roll (rad).
    var rollSpeedRadPerRad: Float = 1.0

    /// Input Y is down-positive. These signs match the current UX:
    /// - iOS touch: invert pitch relative to mouse
    /// - macOS mouse: direct pitch
    var touchPitchSign: Float = -1
    var mousePitchSign: Float = 1
}

/// Shared orbit camera controller (zoom + rotate + grab-pan + roll).
enum OrbitCameraControllerSystem {
#if DEBUG
    private static var zoomDbgRemaining: Int = 240
#endif
    static func step(
        rig: inout OrbitCameraRig,
        lens: PerspectiveLens,
        inputState: inout OrbitCameraInputState,
        input: InputSystem.InputSnapshot,
        viewportRectPxTopLeft: CGRect,
        config: OrbitCameraControllerConfig
    ) {
        // 1) Zoom (pinch / magnify)
        if input.magnificationDelta != 0 {
            let pre = rig.distance
            let delta = Float(input.magnificationDelta) * config.zoomSpeedUnitsPerMagnifyDelta
            let unclamped = pre - delta
            let clamped = max(config.minDistance, min(config.maxDistance, unclamped))
            rig.distance = clamped

#if DEBUG
            if zoomDbgRemaining > 0 {
                zoomDbgRemaining -= 1
                let didClampMin = (clamped <= config.minDistance + 1e-6)
                let didClampMax = (clamped >= config.maxDistance - 1e-6)
                print(
                    "[OrbitZoomDbg]"
                    + " magDelta=\(input.magnificationDelta)"
                    + " speed=\(config.zoomSpeedUnitsPerMagnifyDelta)"
                    + " dist \(pre) -> \(clamped)"
                    + " unclamped=\(unclamped)"
                    + " clamp[min=\(config.minDistance) max=\(config.maxDistance)]"
                    + (didClampMin ? " HIT_MIN" : "")
                    + (didClampMax ? " HIT_MAX" : "")
                    + " lens[near=\(lens.nearZ) far=\(lens.farZ)]"
                )
            }
#endif
        }

        // 2) Rotation (drag) + iOS two-finger pan centroid (from touch deltas)
        var touchRotateDeltaPx = CGPoint.zero
        var touchPanPrevCurrAvgPx: (CGPoint, CGPoint)?
        if !input.touches.isEmpty {
            let r = consumeTouchDeltas(from: input.touches, touchPositionsPx: &inputState.touchPositionsPx)
            touchRotateDeltaPx = r.rotateDeltaPx
            touchPanPrevCurrAvgPx = r.panPrevCurrAvgPx
        }

        // macOS: left mouse drag rotates
        var mouseRotateDeltaPx = CGPoint.zero
        if input.pressedMouseButtons.contains(.left) {
            mouseRotateDeltaPx = input.pointerDeltaPx
        }

        // 2.5) Pan (grab pan around cursor / centroid)
        if viewportRectPxTopLeft.size.width > 0, viewportRectPxTopLeft.size.height > 0 {
            // macOS: scroll -> pan
            if input.scrollDelta != .zero {
                let anchorPx: CGPoint = {
                    if input.hasPointerPositionPx { return input.pointerPositionPx }
                    return .init(x: viewportRectPxTopLeft.midX, y: viewportRectPxTopLeft.midY)
                }()
                let prev = anchorPx
                // Scroll delta uses UI convention; grab-pan wants direct-manipulation feel.
                // Invert here so camera pan direction stays consistent with expected wheel UX.
                let curr = CGPoint(x: anchorPx.x - input.scrollDelta.x,
                                   y: anchorPx.y - input.scrollDelta.y)
                applyGrabPan(rig: &rig, lens: lens, prevPx: prev, currPx: curr, viewportRectPxTopLeft: viewportRectPxTopLeft)
            }

            // iOS: two-finger drag -> pan (centroid delta)
            if let (prevAvg, currAvg) = touchPanPrevCurrAvgPx {
                applyGrabPan(rig: &rig, lens: lens, prevPx: prevAvg, currPx: currAvg, viewportRectPxTopLeft: viewportRectPxTopLeft)
            }
        }

        // Apply rotations per source so we can keep platform/input-specific feel.
        if touchRotateDeltaPx != .zero {
            applyScreenSpaceOrbitDrag(
                rig: &rig,
                dxPx: Float(touchRotateDeltaPx.x),
                dyPx: Float(touchRotateDeltaPx.y),
                pitchSign: config.touchPitchSign,
                rotationSpeedRadPerPx: config.rotationSpeedRadPerPx
            )
        }

        if mouseRotateDeltaPx != .zero {
            applyScreenSpaceOrbitDrag(
                rig: &rig,
                dxPx: Float(mouseRotateDeltaPx.x),
                dyPx: Float(mouseRotateDeltaPx.y),
                pitchSign: config.mousePitchSign,
                rotationSpeedRadPerPx: config.rotationSpeedRadPerPx
            )
        }

        // 3) Roll (Z axis): two-finger rotate gesture / trackpad rotate.
        if input.rotationDeltaRad != 0 {
            // Direct manipulation: rotate gesture should match perceived object rotation.
            // Since we roll the CAMERA, the perceived world/object rotates opposite -> negate.
            let rollRad = -Float(input.rotationDeltaRad) * config.rollSpeedRadPerRad
            rig.rotate(yawRadians: 0, pitchRadians: 0, rollRadians: rollRad)
        }
    }

    // MARK: - Touch deltas

    private static func consumeTouchDeltas(
        from events: [InputSystem.TouchPoint],
        touchPositionsPx: inout [Int: CGPoint]
    ) -> (rotateDeltaPx: CGPoint, panPrevCurrAvgPx: (CGPoint, CGPoint)?) {
        // Compute deltas using the previous positions before updating them.
        var rotateDelta = CGPoint.zero

        var prevSum = CGPoint.zero
        var currSum = CGPoint.zero
        var movedCount = 0

        for e in events {
            switch e.phase {
            case .began:
                touchPositionsPx[e.id] = e.positionPx

            case .moved:
                let prev = touchPositionsPx[e.id] ?? e.positionPx
                rotateDelta.x += e.positionPx.x - prev.x
                rotateDelta.y += e.positionPx.y - prev.y

                prevSum.x += prev.x
                prevSum.y += prev.y
                currSum.x += e.positionPx.x
                currSum.y += e.positionPx.y
                movedCount += 1

                touchPositionsPx[e.id] = e.positionPx

            case .ended, .cancelled:
                touchPositionsPx.removeValue(forKey: e.id)
            }
        }

        // Rotation: only when exactly 1 active touch remains.
        let rotateOut: CGPoint = (touchPositionsPx.count == 1) ? rotateDelta : .zero

        // Pan: only when exactly 2 active touches remain.
        let panOut: (CGPoint, CGPoint)?
        if touchPositionsPx.count == 2, movedCount > 0 {
            let prevAvg = CGPoint(x: prevSum.x / CGFloat(movedCount), y: prevSum.y / CGFloat(movedCount))
            let currAvg = CGPoint(x: currSum.x / CGFloat(movedCount), y: currSum.y / CGFloat(movedCount))
            panOut = (prevAvg, currAvg)
        } else {
            panOut = nil
        }

        return (rotateOut, panOut)
    }

    // MARK: - Grab pan

    private static func applyGrabPan(
        rig: inout OrbitCameraRig,
        lens: PerspectiveLens,
        prevPx: CGPoint,
        currPx: CGPoint,
        viewportRectPxTopLeft vp: CGRect
    ) {
        // Grab-pan math:
        // - Define a plane through camera.target with normal = camera.forward (in view space this is a constant z plane).
        // - Intersect rays from prev/curr screen points with that plane to get Pprev/Pcurr in view space.
        // - Camera translation in view space should be (Pprev - Pcurr) so that the grabbed point stays under cursor.

        let w = Float(vp.size.width)
        let h = Float(vp.size.height)
        if w <= 1 || h <= 1 { return }

        let aspect = w / h
        let tanHalfFovY = tan(lens.fovYRadians * 0.5)
        let tanHalfFovX = tanHalfFovY * aspect

        func rayDirVS(fromPx p: CGPoint) -> SIMD3<Float>? {
            let lx = Float(p.x - vp.origin.x)
            let ly = Float(p.y - vp.origin.y)
            if lx.isNaN || ly.isNaN { return nil }
            let ndcX = (2 * (lx / w)) - 1
            let ndcY = 1 - (2 * (ly / h))
            // View-space forward is -Z (objects in front have -z).
            var d = SIMD3<Float>(ndcX * tanHalfFovX, ndcY * tanHalfFovY, -1)
            let len2 = simd_length_squared(d)
            if len2 < 1e-12 { return nil }
            d /= sqrt(len2)
            return d
        }

        guard let d0 = rayDirVS(fromPx: prevPx),
              let d1 = rayDirVS(fromPx: currPx) else { return }

        // Plane depth in view space: z of target (typically -distance).
        let view = rig.viewMatrix
        let tv4 = view * SIMD4<Float>(rig.target.x, rig.target.y, rig.target.z, 1)
        let zPlane = tv4.z
        if abs(zPlane) < 1e-8 { return }

        // Intersect ray: P = d * t, where P.z == zPlane => t = zPlane / d.z
        let denom0 = d0.z
        let denom1 = d1.z
        if abs(denom0) < 1e-6 || abs(denom1) < 1e-6 { return }
        let t0 = zPlane / denom0
        let t1 = zPlane / denom1
        if t0 <= 0 || t1 <= 0 { return }

        let p0 = d0 * t0
        let p1 = d1 * t1
        let deltaVS = p0 - p1

        // Convert view-space translation into world-space using camera basis.
        let deltaWorld = rig.right * deltaVS.x + rig.up * deltaVS.y
        rig.target += deltaWorld
    }

    // MARK: - Drag rotate

    private static func applyScreenSpaceOrbitDrag(
        rig: inout OrbitCameraRig,
        dxPx: Float,
        dyPx: Float,
        pitchSign: Float,
        rotationSpeedRadPerPx: Float
    ) {
        // Convention: map screen drag direction to perceived rotation direction.
        // (Input Y is down-positive.)
        //
        // - Drag left  -> orbit right => object appears to rotate left  => yaw is -dx
        // - Drag right -> orbit left  => object appears to rotate right => yaw is -dx
        let yawRad = -dxPx * rotationSpeedRadPerPx

        // Pitch sign can be flipped per input source for UX consistency.
        let pitchDeltaRad = pitchSign * dyPx * rotationSpeedRadPerPx

        rig.rotate(yawRadians: yawRad, pitchRadians: pitchDeltaRad)
    }
}

