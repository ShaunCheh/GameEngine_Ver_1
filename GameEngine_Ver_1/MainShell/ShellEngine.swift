import Foundation
import MetalKit

#if os(iOS) || os(visionOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

/// Engine interface expected by the shell coordinator.
///
/// Design intent:
/// - Game and Editor are treated like two separate apps sharing a platform shell.
/// - Each mode owns its own engine instance (resources, backends, runtime), and can be paused/backgrounded/terminated.
/// - Platform-specific presentation backends are owned by the engine and bound/unbound by the shell view controller.
protocol ShellEngine: AnyObject {
    /// Platform input ingress endpoint that MTKView subclasses forward events into.
    var inputIngress: InputIngressPort? { get }

    // MARK: - Render / presentation sampling
    func tickRenderFrame()
    func refreshPresentationSample()

    // MARK: - Lifecycle
    func onFocusLost()

    /// Background work tick (must NOT submit rendering).
    ///
    /// The coordinator calls this only when the engine is in `.backgroundRunning` state.
    /// Use this for non-rendering work such as IO, parsing, baking, saving, etc.
    func backgroundTick(now: TimeInterval, deadline: TimeInterval)

    /// Optional teardown hook for releasing resources / cancelling work.
    func shutdown()

    // MARK: - Optional shell requests
    ///
    /// Shell-level request (not coming from the runtime) to force an orientation lock.
    /// Engines that don't support orientation control may ignore this.
    func requestOrientationLock(_ lock: PresentationSystem.OrientationLock)

    // MARK: - Platform binding
#if os(iOS) || os(visionOS)
    func bind(view: UIView, scene: UIWindowScene?, rootViewController: UIViewController?)
    func unbind()
#elseif os(macOS)
    func bind(view: NSView, window: NSWindow)
    func unbind()
#else
    func unbind()
#endif
}

extension ShellEngine {
    func backgroundTick(now: TimeInterval, deadline: TimeInterval) {
        _ = now
        _ = deadline
    }

    func shutdown() {}

    func requestOrientationLock(_ lock: PresentationSystem.OrientationLock) {
        _ = lock
    }
}

