import Foundation
public struct InputSnapshot: Hashable {
    public let clock: EInputClock
    public let frameId: UInt64
    public let timestamp: TimeInterval

    // Window (drain on commit)
    public let pointerDx: Double
    public let pointerDy: Double
    public let wheelDx: Double
    public let wheelDy: Double
    public let pressedKeys: Set<Int>
    public let releasedKeys: Set<Int>
    public let touchesBegan: [InputTouchEvent]
    public let touchesMoved: [InputTouchEvent]
    public let touchesEnded: [InputTouchEvent]

    // Level (persistent)
    public let keysDown: Set<Int>
    public let pointerPositions: [EInputDeviceId: InputPointerPosition]
    public let touchesDown: [Int: InputTouchState]

    public init(
        clock: EInputClock,
        frameId: UInt64,
        timestamp: TimeInterval,
        pointerDx: Double,
        pointerDy: Double,
        wheelDx: Double,
        wheelDy: Double,
        pressedKeys: Set<Int>,
        releasedKeys: Set<Int>,
        touchesBegan: [InputTouchEvent],
        touchesMoved: [InputTouchEvent],
        touchesEnded: [InputTouchEvent],
        keysDown: Set<Int>,
        pointerPositions: [EInputDeviceId: InputPointerPosition],
        touchesDown: [Int: InputTouchState]
    ) {
        self.clock = clock
        self.frameId = frameId
        self.timestamp = timestamp
        self.pointerDx = pointerDx
        self.pointerDy = pointerDy
        self.wheelDx = wheelDx
        self.wheelDy = wheelDy
        self.pressedKeys = pressedKeys
        self.releasedKeys = releasedKeys
        self.touchesBegan = touchesBegan
        self.touchesMoved = touchesMoved
        self.touchesEnded = touchesEnded
        self.keysDown = keysDown
        self.pointerPositions = pointerPositions
        self.touchesDown = touchesDown
    }
}
