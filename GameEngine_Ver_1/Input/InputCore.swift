//
//  InputCore.swift
//  GameEngine_Ver_1
//
//  Created by Shaun on 2026/1/7.
//

import Foundation
import CoreGraphics
import os.lock

public enum EInputDeviceId: Hashable {
    case keyboard
    case mouse
    case touch
    case gamepad(Int) // 0..n
}

public enum EInputClock {
    case render
    case sim
}

public enum ERawInputEvent {
    case keyDown(keyCode: Int, device: EInputDeviceId, timestamp: TimeInterval)
    case keyUp(keyCode: Int, device: EInputDeviceId, timestamp: TimeInterval)

    /// 相对鼠标/指针位移（dx/dy），用于 FPS Look
    case pointerDelta(dx: Double, dy: Double, device: EInputDeviceId, timestamp: TimeInterval)

    /// 绝对指针位置（可选，更多用于 UI）
    case pointerPosition(x: Double, y: Double, device: EInputDeviceId, timestamp: TimeInterval)

    /// 触摸：按下/移动/抬起（id 用于多指）
    case touchBegan(id: Int, x: Double, y: Double, timestamp: TimeInterval)
    case touchMoved(id: Int, x: Double, y: Double, timestamp: TimeInterval)
    case touchEnded(id: Int, x: Double, y: Double, timestamp: TimeInterval)

    /// 滚轮（可选）
    case scrollDelta(dx: Double, dy: Double, device: EInputDeviceId, timestamp: TimeInterval)
}

public protocol PInputEventSink: AnyObject {
    func ingest(event: ERawInputEvent)
}

public protocol PPlatformInputBackend: AnyObject {
    func start()
    func stop()

    /// 可选：窗口失焦/获得焦点，用于清状态
    func onFocusLost()
    func onFocusGained()
}

// MARK: - Accumulator + Sampler

public struct InputPointerPosition: Hashable {
    public let x: Double
    public let y: Double
    public let timestamp: TimeInterval

    public init(x: Double, y: Double, timestamp: TimeInterval) {
        self.x = x
        self.y = y
        self.timestamp = timestamp
    }
}

public struct InputTouchEvent: Hashable {
    public let id: Int
    public let x: Double
    public let y: Double
    public let timestamp: TimeInterval

    public init(id: Int, x: Double, y: Double, timestamp: TimeInterval) {
        self.id = id
        self.x = x
        self.y = y
        self.timestamp = timestamp
    }
}

public struct InputTouchState: Hashable {
    public var x: Double
    public var y: Double
    public var timestamp: TimeInterval

    public init(x: Double, y: Double, timestamp: TimeInterval) {
        self.x = x
        self.y = y
        self.timestamp = timestamp
    }
}

final class UnfairLock {
    private var lock = os_unfair_lock_s()

    @inline(__always)
    func withLock<T>(_ body: () -> T) -> T {
        os_unfair_lock_lock(&lock)
        defer { os_unfair_lock_unlock(&lock) }
        return body()
    }
}


