import simd

enum LocomotionAnimState: Equatable {
    case rest
    case walk
}

/// Per-entity locomotion animation state (Scheme A: sample GLB animation clips).
struct LocomotionAnimatorComponent: Equatable {
    var glbResourceName: String

    /// Selected clip indices in the GLB's `animations[]`.
    var walkClipIndex: Int?
    var idleClipIndex: Int?

    /// Time accumulator (seconds) for the active state.
    var t: Float
    var state: LocomotionAnimState

    /// Start/stop hysteresis on planar speed.
    var moveSpeedStart: Float
    var moveSpeedStop: Float

    /// If true, root joint local translation is clamped to rest (in-place).
    var inPlace: Bool
    var enabled: Bool

    init(
        glbResourceName: String,
        walkClipIndex: Int? = nil,
        idleClipIndex: Int? = nil,
        t: Float = 0,
        state: LocomotionAnimState = .rest,
        moveSpeedStart: Float = 0.15,
        moveSpeedStop: Float = 0.10,
        inPlace: Bool = true,
        enabled: Bool = true
    ) {
        self.glbResourceName = glbResourceName
        self.walkClipIndex = walkClipIndex
        self.idleClipIndex = idleClipIndex
        self.t = t
        self.state = state
        self.moveSpeedStart = moveSpeedStart
        self.moveSpeedStop = moveSpeedStop
        self.inPlace = inPlace
        self.enabled = enabled
    }
}

struct AnimationStore {
    var locomotionAnimators: [EntityId: LocomotionAnimatorComponent] = [:]
}

