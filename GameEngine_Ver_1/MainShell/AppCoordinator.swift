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
    }
}

