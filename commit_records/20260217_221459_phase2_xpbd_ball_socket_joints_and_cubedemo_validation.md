20260217_221459_phase2_xpbd_ball_socket_joints_and_cubedemo_validation

## Summary

- **Goal**: Implement Phase 2 of the XPBD ragdoll plan — add **joint constraints** (ball/socket as the MVP) and the required **angular state** on rigid bodies, then provide an easy on-screen verification path.
- **Result**:
  - `PhysicsCapsuleBody` now supports **orientation + angular velocity + inverse mass/inertia** (needed by joints).
  - `WorldXPBDPhysicsSystem` now solves **XPBD ball-socket joints** with iterative projection.
  - `PhysicsDebugDrawSystem` can draw **oriented capsules** (not only Z-up).
  - `CubeDemoScene` spawns a **3-link capsule chain** with **2 ball-socket joints** and an initial push so it visibly swings.
  - `EngineRuntime` default scene is switched to **Cube** for fast validation.

## Code changes (before/after)

### 1) Add angular state + mass/inertia to capsule bodies

- **File**: `GameEngine_Ver_1/PhysicsTypes.swift`
- **Type**: `PhysicsCapsuleBody`
- **Why**: Ball-socket constraints need to correct both **position** and **rotation**, and require (inverse) **mass** and (approx) **inertia** weights.

**Before**

```swift
struct PhysicsCapsuleBody: Equatable {
    var position: SIMD3<Float>
    var velocity: SIMD3<Float>
    var radius: Float
    /// Half height of the cylindrical section (excluding hemispheres).
    var halfHeight: Float
    /// Derived each step by collision solver.
    var isGrounded: Bool

    init(
        position: SIMD3<Float>,
        velocity: SIMD3<Float> = .zero,
        radius: Float = 0.25,
        halfHeight: Float = 0.35
    ) {
        self.position = position
        self.velocity = velocity
        self.radius = radius
        self.halfHeight = halfHeight
        self.isGrounded = false
    }

    /// Bottom-most point along +Z axis (center minus halfHeight).
    var bottomCenter: SIMD3<Float> {
        SIMD3<Float>(position.x, position.y, position.z - halfHeight)
    }

    /// Top-most point along +Z axis (center plus halfHeight).
    var topCenter: SIMD3<Float> {
        SIMD3<Float>(position.x, position.y, position.z + halfHeight)
    }
}
```

**After**

```swift
struct PhysicsCapsuleBody: Equatable {
    var position: SIMD3<Float>
    var velocity: SIMD3<Float>
    /// Body orientation in world space.
    var rotation: simd_quatf
    /// Angular velocity in world space (radians/sec).
    var angularVelocity: SIMD3<Float>
    var radius: Float
    /// Half height of the cylindrical section (excluding hemispheres).
    var halfHeight: Float
    /// Inverse mass (0 = kinematic/static).
    var invMass: Float
    /// Inverse inertia (isotropic approximation, Phase 2).
    var invInertia: Float
    /// Derived each step by collision solver.
    var isGrounded: Bool

    init(
        position: SIMD3<Float>,
        velocity: SIMD3<Float> = .zero,
        rotation: simd_quatf = simd_quatf(angle: 0, axis: SIMD3<Float>(0, 0, 1)),
        angularVelocity: SIMD3<Float> = .zero,
        radius: Float = 0.25,
        halfHeight: Float = 0.35,
        invMass: Float = 1.0,
        invInertia: Float = 1.0
    ) {
        self.position = position
        self.velocity = velocity
        self.rotation = simd_normalize(rotation)
        self.angularVelocity = angularVelocity
        self.radius = radius
        self.halfHeight = halfHeight
        self.invMass = invMass
        self.invInertia = invInertia
        self.isGrounded = false
    }

    /// Capsule axis direction in world space.
    var axisWorld: SIMD3<Float> {
        simd_normalize(rotation.act(SIMD3<Float>(0, 0, 1)))
    }

    /// Bottom hemisphere center (center minus halfHeight along axis).
    var bottomCenter: SIMD3<Float> {
        position - axisWorld * halfHeight
    }

    /// Top hemisphere center (center plus halfHeight along axis).
    var topCenter: SIMD3<Float> {
        position + axisWorld * halfHeight
    }
}
```

### 2) Store XPBD joint constraints in the World

- **File**: `GameEngine_Ver_1/World/PhysicsStore.swift`
- **Type**: `PhysicsStore`
- **Why**: joints are simulation data; store them alongside XPBD step config (fixedDt, maxSteps, iterations).

**Before**

```swift
// Phase 1 (XPBD rigid bodies): runtime config/state.
var xpbdGravity: SIMD3<Float> = SIMD3<Float>(0, 0, -9.8)
var xpbdAccumulator: Float = 0
var xpbdFixedDt: Float = 1.0 / 120.0
var xpbdMaxSteps: Int = 32
```

**After**

```swift
// Phase 1 (XPBD rigid bodies): runtime config/state.
var xpbdGravity: SIMD3<Float> = SIMD3<Float>(0, 0, -9.8)
var xpbdAccumulator: Float = 0
var xpbdFixedDt: Float = 1.0 / 120.0
var xpbdMaxSteps: Int = 32

// Phase 2 (XPBD joints): solver parameters + constraints.
var xpbdJointIterations: Int = 12
var xpbdBallSocketJoints: [EntityId: XPBDBallSocketJointComponent] = [:]
```

### 3) Add ball-socket joint component (MVP constraint primitive)

- **File**: `GameEngine_Ver_1/World/XPBDJoints.swift` (new)
- **Type**: `XPBDBallSocketJointComponent`
- **Why**: Provide the minimal joint primitive for ragdoll chains: **keep two anchor points coincident**.

```swift
import simd

/// XPBD ball-socket joint between two bodies.
///
/// Constraint: worldPointA == worldPointB
///
/// Phase 2 goal:
/// - Provide the minimal joint primitive needed for ragdoll (later extended with swing/twist limits).
struct XPBDBallSocketJointComponent: Equatable {
    var bodyA: EntityId
    var bodyB: EntityId

    /// Local-space anchor offsets (in each body's local frame).
    var anchorALocal: SIMD3<Float>
    var anchorBLocal: SIMD3<Float>

    /// Compliance (0 = rigid). Units: meters / Newton (conceptually).
    /// XPBD uses alpha = compliance / dt^2.
    var compliance: Float

    /// Accumulated Lagrange multipliers for the 3 scalar constraints (x,y,z).
    /// Reset each substep (we do not warm-start yet).
    var lambda: SIMD3<Float>

    init(
        bodyA: EntityId,
        bodyB: EntityId,
        anchorALocal: SIMD3<Float>,
        anchorBLocal: SIMD3<Float>,
        compliance: Float = 0
    ) {
        self.bodyA = bodyA
        self.bodyB = bodyB
        self.anchorALocal = anchorALocal
        self.anchorBLocal = anchorBLocal
        self.compliance = compliance
        self.lambda = .zero
    }
}
```

### 4) Implement XPBD joint solve in the XPBD system

- **File**: `GameEngine_Ver_1/Systems/WorldXPBDPhysicsSystem.swift`
- **Functions**:
  - `WorldXPBDPhysicsSystem.substep(world:dt:)` (now integrates rotation + writes `Transform.rotation`)
  - `solveBallSocketJoints(world:dt:iterations:)`
  - `applyBallSocket(joint:world:dt:)`
- **Why**: Provide stable chain behavior by iterating joint projections each substep.

**Before (linear-only integration + contacts; writes position only)**

```swift
// Update velocity from position delta (post-projection).
b.velocity = (b.position - prevPos) / dt

comp.body = b
world.physics.capsuleBodies[id] = comp

// Write back to transform (position only for now).
var t = world.transforms[id] ?? .identity
t.position = b.position
world.transforms[id] = t
```

**After (adds angular integration + writes rotation + joint iteration pass)**

```swift
if b.invMass > 0 {
    b.velocity += world.physics.xpbdGravity * dt
}

let prevPos = b.position
b.position += b.velocity * dt

let prevRot = b.rotation
b.rotation = integrateOrientation(b.rotation, omega: b.angularVelocity, dt: dt)

// Solve contacts by positional projection.
solveStaticContacts(body: &b, colliders: /* ... */)

// Update velocity from position delta (post-projection).
b.velocity = (b.position - prevPos) / dt
b.angularVelocity = angularVelocity(from: prevRot, to: b.rotation, dt: dt)

comp.body = b
world.physics.capsuleBodies[id] = comp

// Write back to transform.
var t = world.transforms[id] ?? .identity
t.position = b.position
t.rotation = b.rotation
world.transforms[id] = t

// Phase 2: solve joints (XPBD ball-socket) with a few iterations.
solveBallSocketJoints(world: &world, dt: dt, iterations: world.physics.xpbdJointIterations)
```

### 5) Draw oriented capsules for debugging

- **File**: `GameEngine_Ver_1/Systems/PhysicsDebugDrawSystem.swift`
- **Function**: `appendCapsuleWireframe(center:rotation:radius:halfHeight:color:segments:out:)`
- **Why**: once capsules rotate, debug draw must follow the rotated axis.

**Before (Z-up capsule debug draw)**

```swift
appendCapsuleWireframeZUp(center: cb.position,
                          radius: cb.radius,
                          halfHeight: cb.halfHeight,
                          color: c,
                          segments: config.sphereSegments,
                          out: &verts)
```

**After (oriented capsule debug draw)**

```swift
appendCapsuleWireframe(center: cb.position,
                       rotation: cb.rotation,
                       radius: cb.radius,
                       halfHeight: cb.halfHeight,
                       color: c,
                       segments: config.sphereSegments,
                       out: &verts)
```

### 6) Scene-side verification: capsule chain + initial push

- **File**: `GameEngine_Ver_1/Runtime/CubeDemoScene.swift`
- **Function**: `CubeDemoScene.init()`
- **Why**: provide an isolated, easy-to-see validation scene:
  - 3 capsule bodies (A/B/C)
  - 2 ball-socket joints (A-B, B-C)
  - initial velocity on the tail (C) so it **visibly swings** on boot

**Before (Phase 1: single capsule spawn)**

```swift
let capsule = w.createEntity()
w.physics.capsuleBodies[capsule] = CapsuleBodyComponent(.init(
    position: SIMD3<Float>(0.0, 0.0, 2.0),
    radius: 0.22,
    halfHeight: 0.35
))
w.transforms[capsule] = Transform(position: SIMD3<Float>(0.0, 0.0, 2.0))
```

**After (Phase 2: chain + joints + initial push)**

```swift
let a = w.createEntity()
let b = w.createEntity()
let c = w.createEntity()

// Make A heavy/near-kinematic so it acts like a root.
w.physics.capsuleBodies[a] = CapsuleBodyComponent(.init(
    position: SIMD3<Float>(0.0, 0.0, 2.2),
    radius: 0.18,
    halfHeight: 0.28,
    invMass: 0.0,
    invInertia: 0.0
))
w.transforms[a] = Transform(position: SIMD3<Float>(0.0, 0.0, 2.2))

w.physics.capsuleBodies[b] = CapsuleBodyComponent(.init(
    position: SIMD3<Float>(0.0, 0.0, 1.55),
    radius: 0.16,
    halfHeight: 0.28,
    invMass: 1.0,
    invInertia: 1.0
))
w.transforms[b] = Transform(position: SIMD3<Float>(0.0, 0.0, 1.55))

// Give the tail a small initial push so the chain visibly swings.
let cBody = PhysicsCapsuleBody(
    position: SIMD3<Float>(0.2, 0.0, 0.95),
    velocity: SIMD3<Float>(1.2, 0.0, 0.0),
    radius: 0.14,
    halfHeight: 0.28,
    invMass: 1.0,
    invInertia: 1.0
)
w.physics.capsuleBodies[c] = CapsuleBodyComponent(cBody)
w.transforms[c] = Transform(position: cBody.position)

// Joint entities (constraints live as components in PhysicsStore).
let j0 = w.createEntity()
w.physics.xpbdBallSocketJoints[j0] = XPBDBallSocketJointComponent(
    bodyA: a,
    bodyB: b,
    anchorALocal: SIMD3<Float>(0, 0, -0.28),
    anchorBLocal: SIMD3<Float>(0, 0,  0.28),
    compliance: 0
)

let j1 = w.createEntity()
w.physics.xpbdBallSocketJoints[j1] = XPBDBallSocketJointComponent(
    bodyA: b,
    bodyB: c,
    anchorALocal: SIMD3<Float>(0, 0, -0.28),
    anchorBLocal: SIMD3<Float>(0, 0,  0.28),
    compliance: 0
)
```

Also added a small compatibility property used by the runtime:

```swift
/// EngineRuntime uses this to decide whether to lock pointer to center (FPS-style).
/// Cube demo doesn't need pointer lock.
var wantsPointerLockedToCenter: Bool { false }
```

### 7) Switch default runtime scene to Cube for fast verification

- **File**: `GameEngine_Ver_1/Runtime/EngineRuntime.swift`
- **Function**: `EngineRuntime.tickRenderFrame()` uses `demoScene` — switch which scene instance is created.
- **Why**: make Phase 2 validation the default boot experience (no need to manually change scenes).

**Before**

```swift
private let demoScene = Nier2BScene()
```

**After**

```swift
private let demoScene = CubeDemoScene()
```

## How to verify (expected visuals)

- Launch the app: default scene is now **CubeDemo**.
- You should see:
  - grid + cube axes
  - **a 3-link capsule chain** (debug-drawn)
  - the tail link starts with a small X velocity, so the chain **immediately swings**.

