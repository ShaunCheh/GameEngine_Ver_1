import CoreGraphics
import simd

/// Demo scene: render a cube with an orbit camera.
///
/// Drag mapping (UI y is down-positive):
/// - Horizontal drag -> yaw around camera.up
/// - Vertical drag -> pitch around camera.right
final class CubeDemoScene {
    struct FrameState {
        var viewMatrix: simd_float4x4
        var modelMatrix: simd_float4x4
    }

    private(set) var frameState: FrameState

    // MARK: - World (Stage A: ECS-lite)

    private var world: World
    private let cubeEntity: EntityId

    // MARK: - Orbit camera state

    private let camera = OrbitCamera(target: SIMD3<Float>(0, 0, 0), distance: 3.0)
    private let lens = PerspectiveLens()
    private let lighting = RenderLightingRig.headlightPoint()

    private let minDistance: Float = 1.2
    private let maxDistance: Float = 12.0

    private let rotationSpeedRadPerPx: Float = 0.005
    private let zoomSpeedUnitsPerMagnifyDelta: Float = 6.0
    private let rollSpeedRadPerRad: Float = 1.0

    // MARK: - Touch tracking (in px)

    private var touchPositionsPx: [Int: CGPoint] = [:]

    // MARK: - Consume-once guard

    private var lastConsumedInputSerial: UInt64 = 0

#if DEBUG
    // Throttle pan debug logs.
    private var panDebugLogRemaining: Int = 25
#endif

    init() {
        self.frameState = .init(viewMatrix: matrix_identity_float4x4,
                                modelMatrix: matrix_identity_float4x4)
        var w = World()
        let cube = w.createEntity()
        w.transforms[cube] = .identity
        w.renderables[cube] = RenderableComponent(
            mesh: .obj(name: "cube"),
            shading: .unlitVertexColor,
            debugDrawAxes: true,
            debugDrawSkeleton: false
        )
        self.world = w
        self.cubeEntity = cube
        updateViewMatrix()
    }

    func update(input: InputSystem.InputSnapshot, viewportRectPxTopLeft: CGRect) {
        // Important: InputSnapshot contains per-drain deltas; ensure we consume them once.
        guard input.serial != lastConsumedInputSerial else { return }
        lastConsumedInputSerial = input.serial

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
        // - macOS: two-finger scroll delta acts as a "grab pan" around current cursor position
        // - iOS: two-finger drag (average touch position) acts as grab pan
        if viewportRectPxTopLeft.size.width > 0, viewportRectPxTopLeft.size.height > 0 {
            // macOS: scroll -> pan
            if input.scrollDelta != .zero {
                let anchorPx: CGPoint = {
                    if input.hasPointerPositionPx { return input.pointerPositionPx }
                    // Fallback: viewport center if pointer position is unavailable.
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

        updateViewMatrix()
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
        // Update touch positions and compute average prev/curr positions when exactly 2 touches are active.
        // This is a "grab pan" anchor: use the two-finger centroid.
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
        // Average of moved touches; if only one touch moved in this snapshot, this still produces a stable centroid delta.
        let prevAvg = CGPoint(x: prevSum.x / CGFloat(movedCount), y: prevSum.y / CGFloat(movedCount))
        let currAvg = CGPoint(x: currSum.x / CGFloat(movedCount), y: currSum.y / CGFloat(movedCount))
        return (prevAvg, currAvg)
    }

    private func applyGrabPan(prevPx: CGPoint, currPx: CGPoint, viewportRectPxTopLeft vp: CGRect) {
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
        let view = camera.viewMatrix
        let tv4 = view * SIMD4<Float>(camera.target.x, camera.target.y, camera.target.z, 1)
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
        let deltaWorld = camera.right * deltaVS.x + camera.up * deltaVS.y
        camera.target += deltaWorld

#if DEBUG
        if panDebugLogRemaining > 0 {
            panDebugLogRemaining -= 1
            let dpPx = CGPoint(x: currPx.x - prevPx.x, y: currPx.y - prevPx.y)
            print("[PanDbg][grabPan] dpPx=\(dpPx) prevPx=\(prevPx) currPx=\(currPx)"
                  + " zPlaneVS=\(zPlane)"
                  + " deltaVS=(\(deltaVS.x), \(deltaVS.y), \(deltaVS.z))"
                  + " deltaWorld=(\(deltaWorld.x), \(deltaWorld.y), \(deltaWorld.z))")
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

    private func updateViewMatrix() {
        frameState.viewMatrix = camera.viewMatrix
        frameState.modelMatrix = matrix_identity_float4x4
        // Keep the demo cube transform explicit in the world (static for now).
        world.transforms[cubeEntity] = .identity
    }

    var renderCamera: RenderCamera {
        RenderCamera(viewMatrix: frameState.viewMatrix, lens: lens)
    }

    var renderLighting: RenderLightingRig {
        lighting
    }

    var renderItems: [RenderItem] {
        RenderGatherSystem.gatherRenderItems(from: world)
    }
}
