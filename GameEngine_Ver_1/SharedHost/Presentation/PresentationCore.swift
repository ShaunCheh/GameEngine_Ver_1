//
//  PresentationCore.swift
//  GameEngine_Ver_1
//
//  Created by ShaunCheh on 10/1/2026.
//

import Foundation
import CoreGraphics

/// Presentation facts SSOT + split ports.
///
/// Boundary:
/// - Facts flow upstream: platform -> store -> PresentationSystem (engine)
/// - Requests flow downstream: PresentationSystem -> control port -> platform
final class PresentationSystem {

    // MARK: Facts

    enum Orientation2D: Equatable { case unknown, portrait, landscape }

    struct EdgeInsets2D: Equatable {
        var top: CGFloat = 0
        var left: CGFloat = 0
        var bottom: CGFloat = 0
        var right: CGFloat = 0
    }

    struct DisplayState: Equatable {
        var windowLogicalSize: CGSize
        var scale: CGFloat
        var safeAreaInsets: EdgeInsets2D
        var orientation: Orientation2D

        var windowPixelSize: CGSize {
            .init(width: windowLogicalSize.width * scale,
                  height: windowLogicalSize.height * scale)
        }
    }

    // MARK: Store (platform writes, engine reads)

    final class LatestDisplayStateStore {
        private var latest: DisplayState
        init(initial: DisplayState) { self.latest = initial }
        func write(_ s: DisplayState) { latest = s }
        func read() -> DisplayState { latest }
    }

    // MARK: Events

    struct PresentationDirty: DeduplicatedEvent {}
    struct PresentationChanged: Event { let old: DisplayState; let new: DisplayState }

    // MARK: Split Ports

    /// UPSTREAM: platform -> engine (facts)
    protocol PresentationFeedPort: AnyObject {
        func refreshSample()
        func unbind()
    }

    /// DOWNSTREAM: engine -> platform (requests/effects)
    enum OrientationLock: Equatable { case unlock, portraitOnly, landscapeOnly }
    enum PointerCaptureMode: Equatable { case free, lockedCenter }
    enum RequestResult: Equatable { case ok, unsupported, failed(String) }

    protocol PresentationControlPort: AnyObject {
        func requestOrientationLock(_ lock: OrientationLock) -> RequestResult
        func requestWindowLogicalSize(_ size: CGSize) -> RequestResult
        /// Pointer capture / cursor locking (FPS-style look).
        /// - `.lockedCenter`: hide cursor and lock it at window center (macOS).
        /// - `.free`: restore normal cursor behavior.
        func requestPointerCapture(_ mode: PointerCaptureMode) -> RequestResult
    }

    // MARK: Control commands (queued to avoid re-entrancy)

    enum ControlCommand: Equatable {
        case setOrientationLock(OrientationLock)
        case setWindowLogicalSize(CGSize)
        case setPointerCapture(PointerCaptureMode)
    }

    // MARK: State + deps

    private(set) var state: DisplayState
    private let store: LatestDisplayStateStore
    private let events: EventBus

    private weak var controlPort: PresentationControlPort?
    private var pendingCommands: [ControlCommand] = []
    private var lastEnqueued: ControlCommand? = nil

    init(initial: DisplayState, store: LatestDisplayStateStore, events: EventBus) {
        self.state = initial
        self.store = store
        self.events = events

        events.subscribe(PresentationDirty.self) { [weak self] _ in
            self?.applyLatestIfChanged()
        }
    }

    func bindControlPort(_ port: PresentationControlPort?) {
        self.controlPort = port
    }

    private func applyLatestIfChanged() {
        let candidate = store.read()
        guard candidate != state else { return }
        let old = state
        state = candidate
        events.publish(PresentationChanged(old: old, new: candidate))
    }

    func enqueueOrientationLock(_ lock: OrientationLock) { enqueue(.setOrientationLock(lock)) }
    func enqueueWindowLogicalSize(_ size: CGSize) { enqueue(.setWindowLogicalSize(size)) }
    func enqueuePointerCapture(_ mode: PointerCaptureMode) { enqueue(.setPointerCapture(mode)) }

    private func enqueue(_ cmd: ControlCommand) {
        if lastEnqueued == cmd { return }
        lastEnqueued = cmd
        pendingCommands.append(cmd)
    }

    /// Safe boundary: call after `events.drain()`.
    func flushControlCommands() {
        guard let controlPort else {
            pendingCommands.removeAll(keepingCapacity: true)
            lastEnqueued = nil
            return
        }
        guard !pendingCommands.isEmpty else { return }

        let cmds = pendingCommands
        pendingCommands.removeAll(keepingCapacity: true)
        lastEnqueued = nil

        for c in cmds {
            switch c {
            case .setOrientationLock(let lock):
                _ = controlPort.requestOrientationLock(lock)
            case .setWindowLogicalSize(let size):
                _ = controlPort.requestWindowLogicalSize(size)
            case .setPointerCapture(let mode):
                _ = controlPort.requestPointerCapture(mode)
            }
        }
    }
}
