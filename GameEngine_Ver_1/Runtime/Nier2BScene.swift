import CoreGraphics
import QuartzCore
import simd

/// Demo scene: render `nier_2b.stl` with the same orbit-camera interaction as `CubeDemoScene`.
final class Nier2BScene {
    struct FrameState {
        var viewMatrix: simd_float4x4
        var modelMatrix: simd_float4x4
    }

    private(set) var frameState: FrameState

    // MARK: - Orbit camera state (must match CubeDemoScene)

    private let camera = OrbitCamera(target: SIMD3<Float>(0, 0, 0), distance: 3.0)
    private let lens = PerspectiveLens()
    private let lighting = RenderLightingRig.headlightPoint()

    private enum CameraMode: Equatable {
        case orbit
        case fly
    }

    private var cameraMode: CameraMode = .orbit
    private var flyCamera = FlyCamera()
    private let flyMoveSpeedUnitsPerSec: Float = 3.0
    private let flyLookSpeedRadPerPx: Float = 0.003
    private var lastUpdateTimeSec: CFTimeInterval = CACurrentMediaTime()

    // MARK: - Scene objects (minimal, Scheme 3)

    private var objectPosition = SIMD3<Float>(0, 0, 0)
    private var objectOrientation = simd_quatf(angle: 0, axis: SIMD3<Float>(0, 1, 0))
    private let objectMesh: RenderMeshResource = .stl(name: "nier_2b")
    private let objectShading: MeshShadingMode = .litLambert

    private let minDistance: Float = 1.2
    private let maxDistance: Float = 12.0

    private let rotationSpeedRadPerPx: Float = 0.005
    private let zoomSpeedUnitsPerMagnifyDelta: Float = 6.0
    private let rollSpeedRadPerRad: Float = 1.0
    /// Arrow-key step: per input snapshot tick, scaled by camera distance.
    /// Note: with frame-sampled input, this applies once per frame; with event-driven input, it depends on OS key-repeat.
    /// Example: distance=3 -> step=0.06 world units per tick.
    private let arrowKeyMoveStepPerDistance: Float = 0.02

    private enum ArrowMoveMapping: Equatable {
        /// Legacy mapping: move in camera-right/camera-up (screen-plane style).
        case cameraRightUp
        /// New mapping: ←/→ = camera-right projected to world XY; ↑/↓ = camera-forward projected to world XY.
        case projectedXYForwardRight
    }

    /// Switchable arrow-move mapping strategy.
    private var arrowMoveMapping: ArrowMoveMapping = .projectedXYForwardRight

    /// Cached forward direction on world XY plane, used when `camera.forward` projects to ~0 (near plane normal).
    // Default world forward (into the scene) is +Y; -Y points towards the camera.
    private var cachedMoveForwardXY = SIMD3<Float>(0, 1, 0)

#if os(macOS)
    /// For edge-triggered toggles in frame-sampled mode.
    private var prevPressedKeys: Set<InputSystem.KeyCode> = []
#endif

    // MARK: - Touch tracking (in px)

    private var touchPositionsPx: [Int: CGPoint] = [:]

    // MARK: - Consume-once guard

    private var lastConsumedInputSerial: UInt64 = 0

#if DEBUG
    // Throttle pan debug logs.
    private var panDebugLogRemaining: Int = 25

    // Throttle camera debug logs (position + angles) to avoid console spam.
    private var cameraDebugNextLogTimeSec: CFTimeInterval = 0
    private let cameraDebugLogIntervalSec: CFTimeInterval = 0.25
#endif

    private var objectModelMatrix: simd_float4x4 {
        simd_float4x4.translation(objectPosition) * simd_float4x4.rotation(objectOrientation)
    }

    init() {
        self.frameState = .init(viewMatrix: matrix_identity_float4x4,
                                modelMatrix: matrix_identity_float4x4)
        // Initialize fly camera to match orbit camera's initial pose.
        flyCamera.position = camera.eye
        flyCamera.orientation = camera.orientation
        updateViewMatrix()
    }

    func update(input: InputSystem.InputSnapshot, viewportRectPxTopLeft: CGRect) {
        // Important: InputSnapshot contains per-drain deltas; ensure we consume them once.
        guard input.serial != lastConsumedInputSerial else { return }
        lastConsumedInputSerial = input.serial

        // Frame delta time (used by fly camera movement).
        let now = CACurrentMediaTime()
        var dt = Float(now - lastUpdateTimeSec)
        lastUpdateTimeSec = now
        if dt < 0 { dt = 0 }
        if dt > 0.1 { dt = 0.1 }

#if os(macOS)
        let prevKeys = prevPressedKeys

        // Toggle camera mode: press 'F' to switch orbit <-> fly.
        // keyCode: F=3 on typical macOS hardware key codes.
        let toggleModeKeyCode = 3
        if input.pressedKeys.contains(toggleModeKeyCode), !prevKeys.contains(toggleModeKeyCode) {
            switch cameraMode {
            case .orbit:
                cameraMode = .fly
                // Sync fly camera from orbit camera (same eye + orientation).
                flyCamera.position = camera.eye
                flyCamera.orientation = camera.orientation
                // flyCamera.removeRoll(worldUp: SIMD3<Float>(0, 0, 1)) // TEMP: disabled for testing
            case .fly:
                cameraMode = .orbit
                // Sync orbit camera from fly camera so switching is seamless.
                camera.setOrientation(flyCamera.orientation)
                camera.target = flyCamera.position + flyCamera.forward * camera.distance
            }
            print("[CameraMode] \(cameraMode)")
        }
#endif

        switch cameraMode {
        case .orbit:
            updateOrbit(input: input, viewportRectPxTopLeft: viewportRectPxTopLeft)

        case .fly:
            updateFly(input: input, dt: dt)
        }

#if os(macOS)
        prevPressedKeys = input.pressedKeys
#endif

        updateViewMatrix()

#if DEBUG
        debugLogCameraIfNeeded(now: now)
#endif
    }

#if DEBUG
    private func debugLogCameraIfNeeded(now: CFTimeInterval) {
        if now < cameraDebugNextLogTimeSec { return }
        cameraDebugNextLogTimeSec = now + cameraDebugLogIntervalSec

        let pos: SIMD3<Float>
        let forward: SIMD3<Float>
        let up: SIMD3<Float>
        switch cameraMode {
        case .orbit:
            pos = camera.eye
            forward = camera.forward
            up = camera.up
        case .fly:
            pos = flyCamera.position
            forward = flyCamera.forward
            up = flyCamera.up
        }

        let fLen2 = simd_length_squared(forward)
        // Default world forward (into the scene) is +Y; -Y points towards the camera.
        let f = (fLen2 > 1e-10) ? (forward / sqrt(fLen2)) : SIMD3<Float>(0, 1, 0)

        // Approximate yaw/pitch/roll from basis and a chosen worldUp.
        // Note: When forward is ~parallel to worldUp, yaw becomes ill-defined; we leave it as 0.
        let worldUp = SIMD3<Float>(0, 0, 1) // worldUp = +Z (requested)
        let wUpLen2 = simd_length_squared(worldUp)
        let wUp = (wUpLen2 > 1e-10) ? (worldUp / sqrt(wUpLen2)) : SIMD3<Float>(0, 0, 1)

        // Pitch: signed elevation relative to the plane orthogonal to worldUp.
        var fHoriz = f - wUp * simd_dot(f, wUp)
        let fHorizLen2 = simd_length_squared(fHoriz)
        let pitchRad = atan2(simd_dot(f, wUp), (fHorizLen2 > 1e-10) ? sqrt(fHorizLen2) : 0)

        // Yaw: signed angle in the "horizontal" plane around worldUp.
        var yawRad: Float = 0
        if fHorizLen2 > 1e-10 {
            fHoriz /= sqrt(fHorizLen2)
            // Choose a stable reference direction not parallel to worldUp.
            let ref0: SIMD3<Float> = SIMD3<Float>(0, 1, 0) // worldForward
            var ref = ref0 - wUp * simd_dot(ref0, wUp)
            let refLen2 = simd_length_squared(ref)
            if refLen2 > 1e-10 {
                ref /= sqrt(refLen2)
                yawRad = atan2(simd_dot(simd_cross(ref, fHoriz), wUp), simd_dot(ref, fHoriz))
            }
        }

        // Roll: signed angle from a no-roll reference up to current up, around forward.
        var rollRad: Float = 0
        var rightRef = simd_cross(wUp, f)
        let rrLen2 = simd_length_squared(rightRef)
        if rrLen2 > 1e-10 {
            rightRef /= sqrt(rrLen2)
            let upRef = simd_cross(f, rightRef)
            let uLen2 = simd_length_squared(up)
            let u = (uLen2 > 1e-10) ? (up / sqrt(uLen2)) : wUp
            rollRad = atan2(simd_dot(simd_cross(upRef, u), f), simd_dot(upRef, u))
        }

        let toDeg = 180.0 as Float / .pi
        let yawDeg = yawRad * toDeg
        let pitchDeg = pitchRad * toDeg
        let rollDeg = rollRad * toDeg

        print("[CamDbg] mode=\(cameraMode)"
              + " pos=(\(pos.x), \(pos.y), \(pos.z))"
              + " yprDeg=(\(yawDeg), \(pitchDeg), \(rollDeg))")
    }
#endif

    private func updateFly(input: InputSystem.InputSnapshot, dt: Float) {
        // Mouse look (direct camera look): move right -> look right; move up -> look DOWN.
        // Yaw axis: fixed worldUp (+Z), i.e. rotate around world Z axis.
        // Then remove roll relative to worldUp so mouse-look never introduces tilt.
        let dx = Float(input.pointerDeltaPx.x)
        let dy = Float(input.pointerDeltaPx.y) // y down-positive
        if dx != 0 || dy != 0 {
            let yaw = -dx * flyLookSpeedRadPerPx
            let pitch = dy * flyLookSpeedRadPerPx
            flyCamera.lookNoRollWorldUp(yawDeltaRadians: yaw, pitchDeltaRadians: pitch, worldUp: SIMD3<Float>(0, 0, 1))
        }

#if os(macOS)
        // WASD (6DoF translation) + EQ (world Z) movement in world space.
        // - WASD: move along camera forward/right (includes vertical component when looking up/down).
        // - E/Q: move along world Z axis (0,0,1).
        let worldZ = SIMD3<Float>(0, 0, 1)

        let forward = simd_normalize(flyCamera.forward)
        let right = simd_normalize(flyCamera.right)

        // macOS hardware key codes (typical):
        // A=0, S=1, D=2, Q=12, W=13, E=14
        let kA = 0, kS = 1, kD = 2, kQ = 12, kW = 13, kE = 14

        var move = SIMD3<Float>(0, 0, 0)
        if input.pressedKeys.contains(kW) { move += forward }
        if input.pressedKeys.contains(kS) { move -= forward }
        if input.pressedKeys.contains(kD) { move += right }
        if input.pressedKeys.contains(kA) { move -= right }
        if input.pressedKeys.contains(kE) { move += worldZ }
        if input.pressedKeys.contains(kQ) { move -= worldZ }

        let moveLen2 = simd_length_squared(move)
        if moveLen2 > 1e-10 {
            move /= sqrt(moveLen2) // normalize to avoid faster diagonals
            flyCamera.position += move * (flyMoveSpeedUnitsPerSec * dt)
        }
#else
        _ = dt
#endif
    }

    private func updateOrbit(
        input: InputSystem.InputSnapshot,
        viewportRectPxTopLeft: CGRect
    ) {

        // 1) Zoom (pinch / magnify)
        if input.magnificationDelta != 0 {
            camera.distance -= Float(input.magnificationDelta) * zoomSpeedUnitsPerMagnifyDelta
            camera.distance = max(minDistance, min(maxDistance, camera.distance))
        }

        // 2) Rotation (drag)
        var touchRotateDeltaPx = CGPoint.zero
        var mouseRotateDeltaPx = CGPoint.zero

        // iOS: single touch move rotates (ignore when multi-touch active)
        if !input.touches.isEmpty {
            touchRotateDeltaPx = consumeSingleTouchRotateDeltaPx(from: input.touches)
        }

        // macOS: left mouse drag rotates
        if input.pressedMouseButtons.contains(.left) {
            mouseRotateDeltaPx = input.pointerDeltaPx
        }

        // 2.5) Pan
        if viewportRectPxTopLeft.size.width > 0, viewportRectPxTopLeft.size.height > 0 {
            // macOS: scroll -> pan
            if input.scrollDelta != .zero {
                let anchorPx: CGPoint = {
                    if input.hasPointerPositionPx { return input.pointerPositionPx }
                    return .init(x: viewportRectPxTopLeft.midX, y: viewportRectPxTopLeft.midY)
                }()
                let prev = anchorPx
                let curr = CGPoint(x: anchorPx.x + input.scrollDelta.x,
                                   y: anchorPx.y + input.scrollDelta.y)
                applyGrabPan(prevPx: prev, currPx: curr, viewportRectPxTopLeft: viewportRectPxTopLeft)
            }

            // iOS: two-finger drag -> pan
            if let (prevAvg, currAvg) = consumeTwoTouchPanPrevCurrAvgPx(from: input.touches) {
                applyGrabPan(prevPx: prevAvg, currPx: currAvg, viewportRectPxTopLeft: viewportRectPxTopLeft)
            }
        }

        // Apply rotations per source so we can keep platform/input-specific feel.
        if touchRotateDeltaPx != .zero {
            // iOS touch feels inverted relative to mouse: flip pitch.
            applyScreenSpaceOrbitDrag(dxPx: Float(touchRotateDeltaPx.x),
                                      dyPx: Float(touchRotateDeltaPx.y),
                                      pitchSign: -1)
        }
        if mouseRotateDeltaPx != .zero {
            applyScreenSpaceOrbitDrag(dxPx: Float(mouseRotateDeltaPx.x),
                                      dyPx: Float(mouseRotateDeltaPx.y),
                                      pitchSign: 1)
        }

        // 3) Roll (Z axis): two-finger rotate gesture / trackpad rotate.
        if input.rotationDeltaRad != 0 {
            // Direct manipulation: rotate gesture should match perceived object rotation.
            // Since we roll the CAMERA, the perceived world/object rotates opposite -> negate.
            let rollRad = -Float(input.rotationDeltaRad) * rollSpeedRadPerRad
            camera.rotate(yawRadians: 0, pitchRadians: 0, rollRadians: rollRad)
        }

#if os(macOS)
        // 3.4) Arrow keys: move the STL object (switchable mapping strategies).
        // - Mapping is switchable via `arrowMoveMapping`.
        // - Default: projectedXYForwardRight
        //   - ←/→: camera-right projected onto world XY plane
        //   - ↑/↓: camera-forward projected onto world XY plane
        // - Legacy: cameraRightUp uses camera.right/camera.up.
        // Notes:
        // - world XY plane: planeNormal=(0,0,1).
        // - When camera.forward projects to ~0 (near plane normal), we reuse `cachedMoveForwardXY` for stability.
        // - Key codes: left=123, right=124, down=125, up=126 (macOS NSEvent.keyCode)
        do {
#if DEBUG
            // Debug toggle: press 'M' to switch mapping strategies.
            let toggleKeyCode = 46 // 'M' on typical macOS hardware key codes.
            if input.pressedKeys.contains(toggleKeyCode), !prevPressedKeys.contains(toggleKeyCode) {
                arrowMoveMapping = (arrowMoveMapping == .cameraRightUp) ? .projectedXYForwardRight : .cameraRightUp
                print("[ArrowMove] mapping=\(arrowMoveMapping)")
            }
#endif
            let step = arrowKeyMoveStepPerDistance * camera.distance

            var mx: Float = 0
            var my: Float = 0
            if input.pressedKeys.contains(123) { mx -= 1 } // left
            if input.pressedKeys.contains(124) { mx += 1 } // right
            if input.pressedKeys.contains(125) { my -= 1 } // down = backward
            if input.pressedKeys.contains(126) { my += 1 } // up   = forward
            if mx == 0, my == 0 {
                // No arrow key pressed.
                // Note: `break` is not allowed for exiting a `do {}` block; use a normal branch instead.
            } else {
                let basisRight: SIMD3<Float>
                let basisForward: SIMD3<Float>
                switch arrowMoveMapping {
                case .cameraRightUp:
                    basisRight = camera.right
                    basisForward = camera.up

                case .projectedXYForwardRight:
                    let planeNormal = SIMD3<Float>(0, 0, 1)

                    // Forward on XY: project camera.forward onto plane with normal=planeNormal.
                    var f = camera.forward
                    f -= planeNormal * simd_dot(f, planeNormal)
                    let fLen2 = simd_length_squared(f)
                    if fLen2 > 1e-10 {
                        cachedMoveForwardXY = f / sqrt(fLen2)
                    }
                    let forwardXY = cachedMoveForwardXY
                    // RH Z-up: right = forward × up.
                    let rightXY = simd_normalize(simd_cross(forwardXY, planeNormal))

                    basisRight = rightXY
                    basisForward = forwardXY
                }

                objectPosition += basisRight * (mx * step) + basisForward * (my * step)
            }
        }
#endif

#if os(macOS)
        // 3.5) Object manipulation (macOS only)
        // - Right mouse drag: rotate object using camera screen axes.
        // - Shift + right mouse drag: translate object in camera plane (grab-pan at object depth).
        if input.pressedMouseButtons.contains(.right), input.pointerDeltaPx != .zero {
            let shiftDown = input.pressedKeys.contains(56) || input.pressedKeys.contains(60) // L/R Shift
            if shiftDown {
                if viewportRectPxTopLeft.size.width > 0, viewportRectPxTopLeft.size.height > 0 {
                    let currPx: CGPoint = {
                        if input.hasPointerPositionPx { return input.pointerPositionPx }
                        return .init(x: viewportRectPxTopLeft.midX, y: viewportRectPxTopLeft.midY)
                    }()
                    let prevPx = CGPoint(x: currPx.x - input.pointerDeltaPx.x,
                                         y: currPx.y - input.pointerDeltaPx.y)
                    if let r = computeGrabPanDelta(prevPx: prevPx,
                                                   currPx: currPx,
                                                   viewportRectPxTopLeft: viewportRectPxTopLeft,
                                                   anchorWorld: objectPosition) {
                        // For object motion, apply the inverse of the camera-pan delta so the object follows the cursor.
                        objectPosition -= r.deltaWorld
                    }
                }
            } else {
                // Object rotation is the inverse of camera orbit (direct manipulation feel).
                let yawRad = Float(input.pointerDeltaPx.x) * rotationSpeedRadPerPx
                let pitchRad = -Float(input.pointerDeltaPx.y) * rotationSpeedRadPerPx
                rotateObject(yawRadians: yawRad, pitchRadians: pitchRad)
            }
        }
#endif

    }

    private func consumeSingleTouchRotateDeltaPx(from events: [InputSystem.TouchPoint]) -> CGPoint {
        var delta = CGPoint.zero

        for e in events {
            switch e.phase {
            case .began:
                touchPositionsPx[e.id] = e.positionPx

            case .moved:
                // Only rotate if exactly 1 active touch; ignore when multi-touch active.
                if touchPositionsPx.count == 1, let prev = touchPositionsPx[e.id] {
                    delta.x += e.positionPx.x - prev.x
                    delta.y += e.positionPx.y - prev.y
                }
                touchPositionsPx[e.id] = e.positionPx

            case .ended, .cancelled:
                touchPositionsPx.removeValue(forKey: e.id)
            }
        }

        // If multi-touch is active, suppress rotation completely.
        if touchPositionsPx.count != 1 {
            return .zero
        }
        return delta
    }

    private func consumeTwoTouchPanPrevCurrAvgPx(from events: [InputSystem.TouchPoint]) -> (CGPoint, CGPoint)? {
        var prevSum = CGPoint.zero
        var currSum = CGPoint.zero
        var movedCount = 0

        for e in events {
            switch e.phase {
            case .began:
                touchPositionsPx[e.id] = e.positionPx

            case .moved:
                if touchPositionsPx.count == 2, let prev = touchPositionsPx[e.id] {
                    prevSum.x += prev.x
                    prevSum.y += prev.y
                    currSum.x += e.positionPx.x
                    currSum.y += e.positionPx.y
                    movedCount += 1
                }
                touchPositionsPx[e.id] = e.positionPx

            case .ended, .cancelled:
                touchPositionsPx.removeValue(forKey: e.id)
            }
        }

        guard touchPositionsPx.count == 2, movedCount > 0 else { return nil }
        let prevAvg = CGPoint(x: prevSum.x / CGFloat(movedCount), y: prevSum.y / CGFloat(movedCount))
        let currAvg = CGPoint(x: currSum.x / CGFloat(movedCount), y: currSum.y / CGFloat(movedCount))
        return (prevAvg, currAvg)
    }

    private func computeGrabPanDelta(
        prevPx: CGPoint,
        currPx: CGPoint,
        viewportRectPxTopLeft vp: CGRect,
        anchorWorld: SIMD3<Float>
    ) -> (deltaVS: SIMD3<Float>, deltaWorld: SIMD3<Float>, zPlaneVS: Float)? {
        let w = Float(vp.size.width)
        let h = Float(vp.size.height)
        if w <= 1 || h <= 1 { return nil }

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
              let d1 = rayDirVS(fromPx: currPx) else { return nil }

        let view = camera.viewMatrix
        let av4 = view * SIMD4<Float>(anchorWorld.x, anchorWorld.y, anchorWorld.z, 1)
        let zPlane = av4.z
        if abs(zPlane) < 1e-8 { return nil }

        let denom0 = d0.z
        let denom1 = d1.z
        if abs(denom0) < 1e-6 || abs(denom1) < 1e-6 { return nil }
        let t0 = zPlane / denom0
        let t1 = zPlane / denom1
        if t0 <= 0 || t1 <= 0 { return nil }

        let p0 = d0 * t0
        let p1 = d1 * t1
        let deltaVS = p0 - p1

        // Convert view-space translation into world-space using camera basis.
        let deltaWorld = camera.right * deltaVS.x + camera.up * deltaVS.y
        return (deltaVS, deltaWorld, zPlane)
    }

    private func applyGrabPan(prevPx: CGPoint, currPx: CGPoint, viewportRectPxTopLeft vp: CGRect) {
        guard let r = computeGrabPanDelta(prevPx: prevPx,
                                          currPx: currPx,
                                          viewportRectPxTopLeft: vp,
                                          anchorWorld: camera.target) else { return }
        camera.target += r.deltaWorld

#if DEBUG
        if panDebugLogRemaining > 0 {
            panDebugLogRemaining -= 1
            let dpPx = CGPoint(x: currPx.x - prevPx.x, y: currPx.y - prevPx.y)
            print("[PanDbg][grabPan] dpPx=\(dpPx) prevPx=\(prevPx) currPx=\(currPx)"
                  + " zPlaneVS=\(r.zPlaneVS)"
                  + " deltaVS=(\(r.deltaVS.x), \(r.deltaVS.y), \(r.deltaVS.z))"
                  + " deltaWorld=(\(r.deltaWorld.x), \(r.deltaWorld.y), \(r.deltaWorld.z))")
        }
#endif
    }

    private func applyScreenSpaceOrbitDrag(dxPx: Float, dyPx: Float, pitchSign: Float) {
        // Convention: map screen drag direction to perceived rotation direction.
        // (Input Y is down-positive.)
        //
        // - Drag left  -> orbit right => object appears to rotate left  => yaw is -dx
        // - Drag right -> orbit left  => object appears to rotate right => yaw is -dx
        let yawRad = -dxPx * rotationSpeedRadPerPx

        // Pitch sign can be flipped per input source for UX consistency.
        let pitchDeltaRad = pitchSign * dyPx * rotationSpeedRadPerPx

        camera.rotate(yawRadians: yawRad, pitchRadians: pitchDeltaRad)
    }

    private func rotateObject(yawRadians: Float, pitchRadians: Float) {
        if yawRadians != 0 {
            let axis = simd_normalize(camera.up)
            objectOrientation = simd_normalize(simd_quatf(angle: yawRadians, axis: axis) * objectOrientation)
        }
        if pitchRadians != 0 {
            let axis = simd_normalize(camera.right)
            objectOrientation = simd_normalize(simd_quatf(angle: pitchRadians, axis: axis) * objectOrientation)
        }
    }

    private func updateViewMatrix() {
        switch cameraMode {
        case .orbit:
            frameState.viewMatrix = camera.viewMatrix
        case .fly:
            frameState.viewMatrix = flyCamera.viewMatrix
        }
        frameState.modelMatrix = objectModelMatrix
    }

    var renderCamera: RenderCamera {
        RenderCamera(viewMatrix: frameState.viewMatrix, lens: lens)
    }

    var renderLighting: RenderLightingRig {
        lighting
    }

    /// Engine hint: whether we want FPS-style pointer capture (lock cursor to center).
    /// Used by `EngineRuntime` to request platform pointer capture in Fly mode.
    var wantsPointerLockedToCenter: Bool {
        cameraMode == .fly
    }

    var renderItems: [RenderItem] {
        [
            RenderItem(mesh: objectMesh,
                       shading: objectShading,
                       modelMatrix: objectModelMatrix,
                       debugDrawAxes: true)
        ]
    }
}

