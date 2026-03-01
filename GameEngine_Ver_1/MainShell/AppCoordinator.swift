import Foundation
import MetalKit

/// Runtime interface expected by the shell coordinator.
///
/// Notes:
/// - In background/paused states, the coordinator will NOT call `tickRenderFrame()`.
/// - Implementations should treat `onFocusLost()` as a cue to reset input + release pointer capture.
protocol ShellRuntime: AnyObject {
    func tickRenderFrame()
    func refreshPresentationSample()
    func onFocusLost()

    /// Background work tick (must NOT submit rendering).
    ///
    /// The coordinator calls this only when the runtime is in `.backgroundRunning` state.
    /// Use this for non-rendering work such as IO, parsing, baking, saving, etc.
    func backgroundTick(now: TimeInterval, deadline: TimeInterval)

    /// Optional teardown hook for releasing resources / cancelling work.
    func shutdown()
}

extension ShellRuntime {
    func backgroundTick(now: TimeInterval, deadline: TimeInterval) {
        _ = now
        _ = deadline
    }

    func shutdown() {}
}

extension EngineRuntime: ShellRuntime {}

enum AppMode: Equatable {
    case game
    case editor
}

enum RuntimeExitPolicy: Equatable {
    case pause
    case backgroundContinue
    case terminate
}

enum RuntimeSlotState: Equatable {
    case foregroundActive
    case paused
    case backgroundRunning
    case terminated
}

final class RuntimeSlot {
    var runtime: ShellRuntime?
    var state: RuntimeSlotState = .terminated

    init(runtime: ShellRuntime? = nil, state: RuntimeSlotState = .terminated) {
        self.runtime = runtime
        self.state = state
    }
}

/// App-level coordinator that routes MTKView ticks to the active mode runtime.
///
/// Design intent:
/// - Game and Editor are treated like two separate apps sharing a platform shell.
/// - Switching supports: pause / background-continue / terminate of the outgoing runtime.
final class AppCoordinator: NSObject, EngineLoopDriver {
    private(set) var activeMode: AppMode = .game

    let gameSlot: RuntimeSlot
    let editorSlot: RuntimeSlot

    /// Factories are optional so the shell can remain operational with only Game implemented.
    ///
    /// NOTE:
    /// The factories return optional runtimes to allow weak-capture patterns like:
    /// `guard let self else { return nil }`.
    var makeGameRuntime: (() -> ShellRuntime?)?
    var makeEditorRuntime: (() -> ShellRuntime?)?

    // Background tick timer for slots in `.backgroundRunning`.
    private var backgroundTimer: DispatchSourceTimer?
    private let backgroundQueue = DispatchQueue(label: "MainShell.BackgroundTick", qos: .utility)

    // Platform lifecycle state.
    private var appIsForegroundActive: Bool = true

    init(gameRuntime: ShellRuntime) {
        self.gameSlot = RuntimeSlot(runtime: gameRuntime, state: .foregroundActive)
        self.editorSlot = RuntimeSlot(runtime: nil, state: .terminated)
        super.init()
    }

    private var activeSlot: RuntimeSlot {
        switch activeMode {
        case .game: return gameSlot
        case .editor: return editorSlot
        }
    }

    // MARK: - EngineLoopDriver

    func engineLoopDraw(in view: MTKView) {
        _ = view
        guard appIsForegroundActive else { return }
        guard activeSlot.state == .foregroundActive else { return }
        activeSlot.runtime?.tickRenderFrame()
    }

    func engineLoop(_ view: MTKView, drawableSizeWillChange size: CGSize) {
        _ = view
        _ = size
        // Presentation sampling is safe even if we are paused; it updates cached display facts.
        activeSlot.runtime?.refreshPresentationSample()
    }

    // MARK: - Shell calls (platform lifecycle)

    func refreshPresentationSample() {
        activeSlot.runtime?.refreshPresentationSample()
    }

    func onFocusLost() {
        // Always forward to the active runtime so it can reset input and release pointer capture.
        activeSlot.runtime?.onFocusLost()
    }

    /// Platform lifecycle: app/window becomes inactive.
    ///
    /// Policy:
    /// - Always stop rendering.
    /// - Reset input / release pointer capture via `onFocusLost()`.
    func onAppWillResignActive() {
        appIsForegroundActive = false
        activeSlot.runtime?.onFocusLost()
        // Keep state as-is (pause/background/terminated are owned by switch policy), but ensure
        // we don't accidentally render in the background.
    }

    /// Platform lifecycle: app/window becomes active again.
    func onAppDidBecomeActive() {
        appIsForegroundActive = true
        activeSlot.runtime?.refreshPresentationSample()
    }

    // MARK: - Mode switching

    func switchMode(to newMode: AppMode, leavingPolicy: RuntimeExitPolicy) {
        if newMode == activeMode { return }

        // Deactivate current.
        let leavingSlot = activeSlot
        leavingSlot.runtime?.onFocusLost()
        switch leavingPolicy {
        case .pause:
            leavingSlot.state = .paused
        case .backgroundContinue:
            leavingSlot.state = .backgroundRunning
        case .terminate:
            leavingSlot.state = .terminated
            leavingSlot.runtime?.shutdown()
            leavingSlot.runtime = nil
        }

        // Activate entering.
        activeMode = newMode
        let enteringSlot = activeSlot
        if enteringSlot.runtime == nil {
            switch newMode {
            case .game:
                enteringSlot.runtime = makeGameRuntime?() ?? nil
            case .editor:
                enteringSlot.runtime = makeEditorRuntime?() ?? nil
            }
        }
        enteringSlot.state = (enteringSlot.runtime == nil) ? .terminated : .foregroundActive
        enteringSlot.runtime?.refreshPresentationSample()

        updateBackgroundTimerIfNeeded()
    }

    // MARK: - Background ticking

    private func anyBackgroundRunningSlots() -> Bool {
        let slots = [gameSlot, editorSlot]
        return slots.contains(where: { $0.state == .backgroundRunning && $0.runtime != nil })
    }

    private func updateBackgroundTimerIfNeeded() {
        if anyBackgroundRunningSlots() {
            startBackgroundTimerIfNeeded()
        } else {
            stopBackgroundTimer()
        }
    }

    private func startBackgroundTimerIfNeeded() {
        if backgroundTimer != nil { return }

        let t = DispatchSource.makeTimerSource(queue: backgroundQueue)
        // 10Hz background tick is enough for IO/bake progress while keeping CPU usage modest.
        t.schedule(deadline: .now() + 0.1, repeating: 0.1, leeway: .milliseconds(50))
        t.setEventHandler { [weak self] in
            guard let self else { return }
            self.runBackgroundTicks()
        }
        backgroundTimer = t
        t.resume()
    }

    private func stopBackgroundTimer() {
        guard let t = backgroundTimer else { return }
        backgroundTimer = nil
        t.cancel()
    }

    private func runBackgroundTicks() {
        let now = Date().timeIntervalSince1970
        let deadline = now + 0.08

        // Hard gate: never call `tickRenderFrame()` here.
        if gameSlot.state == .backgroundRunning, let rt = gameSlot.runtime {
            rt.backgroundTick(now: now, deadline: deadline)
        }
        if editorSlot.state == .backgroundRunning, let rt = editorSlot.runtime {
            rt.backgroundTick(now: now, deadline: deadline)
        }

        // Auto-stop timer if states have changed.
        if !anyBackgroundRunningSlots() {
            stopBackgroundTimer()
        }
    }
}

