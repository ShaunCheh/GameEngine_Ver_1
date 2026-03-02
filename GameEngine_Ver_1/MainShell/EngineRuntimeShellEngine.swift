import Foundation
import MetalKit

#if os(iOS) || os(visionOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

/// Adapter that wraps an `EngineRuntime` and exposes it as a `ShellEngine`.
///
/// Notes:
/// - This is a transitional adapter while we design a dedicated MotionEditor engine/runtime.
/// - Platform presentation backends are owned here so switching engines can cleanly bind/unbind.
final class EngineRuntimeShellEngine: ShellEngine {
    private let runtime: EngineRuntime

#if os(iOS) || os(visionOS)
    private var feedBackend: IOSPresentationFeedBackend?
    private var controlBackend: IOSPresentationControlBackend?
#elseif os(macOS)
    private var feedBackend: MacPresentationFeedBackend?
    private var controlBackend: MacPresentationControlBackend?
#endif

    init(
        mtkView: MTKView,
        viewportPolicy: ViewportSystem.ViewportPolicy,
        inputSamplingMode: InputSystem.InputSamplingMode = .frameSampled,
        game: GameInstance
    ) {
        // Create backends via init-time local variables to avoid capturing `self` before init completes.
#if os(iOS) || os(visionOS)
        var feedLocal: IOSPresentationFeedBackend?
        var controlLocal: IOSPresentationControlBackend?
#elseif os(macOS)
        var feedLocal: MacPresentationFeedBackend?
        var controlLocal: MacPresentationControlBackend?
#endif

        let rt = EngineRuntime(
            mtkView: mtkView,
            viewportPolicy: viewportPolicy,
            inputSamplingMode: inputSamplingMode,
            game: game,
            makePresentationFeed: { store, events in
#if os(iOS) || os(visionOS)
                let b = IOSPresentationFeedBackend(store: store, events: events)
                feedLocal = b
                return b
#elseif os(macOS)
                let b = MacPresentationFeedBackend(store: store, events: events)
                feedLocal = b
                return b
#else
                // Fallback: a no-op feed is not provided in this codebase; we must build for supported platforms.
                fatalError("Unsupported platform for EngineRuntimeShellEngine")
#endif
            },
            makePresentationControl: { _events in
#if os(iOS) || os(visionOS)
                let b = IOSPresentationControlBackend()
                controlLocal = b
                return b
#elseif os(macOS)
                let b = MacPresentationControlBackend()
                controlLocal = b
                return b
#else
                return nil
#endif
            }
        )
        self.runtime = rt

#if os(iOS) || os(visionOS)
        self.feedBackend = feedLocal
        self.controlBackend = controlLocal
#elseif os(macOS)
        self.feedBackend = feedLocal
        self.controlBackend = controlLocal
#endif
    }

    // MARK: - ShellEngine

    var inputIngress: InputIngressPort? { runtime.inputIngress }

    func tickRenderFrame() { runtime.tickRenderFrame() }
    func refreshPresentationSample() { runtime.refreshPresentationSample() }
    func onFocusLost() { runtime.onFocusLost() }

    func requestOrientationLock(_ lock: PresentationSystem.OrientationLock) {
        runtime.presentation.enqueueOrientationLock(lock)
        runtime.presentation.flushControlCommands()
    }

    func shutdown() {
        // Ensure we detach from window delegates / platform objects.
        unbind()
    }

#if os(iOS) || os(visionOS)
    func bind(view: UIView, scene: UIWindowScene?, rootViewController: UIViewController?) {
        feedBackend?.bind(view: view, scene: scene)
        controlBackend?.bind(scene: scene, rootViewController: rootViewController)
    }

    func unbind() {
        feedBackend?.unbind()
        controlBackend?.bind(scene: nil, rootViewController: nil)
    }
#elseif os(macOS)
    func bind(view: NSView, window: NSWindow) {
        feedBackend?.bind(view: view, window: window)
        controlBackend?.bind(window: window, view: view)
    }

    func unbind() {
        feedBackend?.unbind()
        controlBackend?.bind(window: nil, view: nil)
    }
#else
    func unbind() {}
#endif
}
