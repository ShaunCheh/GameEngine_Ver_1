#if os(macOS)
import AppKit
import CoreGraphics

final class MacPresentationFeedBackend: NSObject, PresentationSystem.PresentationFeedPort, NSWindowDelegate {
    private let store: PresentationSystem.LatestDisplayStateStore
    private let events: EventBus

    private weak var view: NSView?
    private weak var window: NSWindow?

    init(store: PresentationSystem.LatestDisplayStateStore, events: EventBus) {
        self.store = store
        self.events = events
        super.init()
    }

    func bind(view: NSView, window: NSWindow) {
        self.view = view
        self.window = window
        window.delegate = self
        refreshSample()
    }

    func refreshSample() {
        guard let view, let window else { return }

        let logical = view.bounds.size
        let scale = CGFloat(window.backingScaleFactor)
        let orientation: PresentationSystem.Orientation2D = (logical.width >= logical.height) ? .landscape : .portrait

        store.write(.init(
            windowLogicalSize: logical,
            scale: scale,
            safeAreaInsets: .init(),
            orientation: orientation
        ))
        events.publish(PresentationSystem.PresentationDirty())
    }

    func unbind() {
        window?.delegate = nil
        view = nil
        window = nil
    }

    func windowDidResize(_ notification: Notification) {
        refreshSample()
    }
}

final class MacPresentationControlBackend: PresentationSystem.PresentationControlPort {
    private weak var window: NSWindow?
    private weak var view: NSView?
    private var isPointerCaptured: Bool = false
    private var didHideCursor: Bool = false

    func bind(window: NSWindow?, view: NSView?) {
        self.window = window
        self.view = view
    }

    func requestOrientationLock(_ lock: PresentationSystem.OrientationLock) -> PresentationSystem.RequestResult {
        .unsupported
    }

    func requestWindowLogicalSize(_ size: CGSize) -> PresentationSystem.RequestResult {
        guard let window else { return .failed("No NSWindow bound") }
        window.setContentSize(size)
        return .ok
    }

    func requestPointerCapture(_ mode: PresentationSystem.PointerCaptureMode) -> PresentationSystem.RequestResult {
        switch mode {
        case .free:
            return releasePointerCapture()
        case .lockedCenter:
            return acquirePointerCaptureLockedCenter()
        }
    }

    private func acquirePointerCaptureLockedCenter() -> PresentationSystem.RequestResult {
        guard let window else { return .failed("No NSWindow bound") }
        guard let view else { return .failed("No NSView bound") }
        if isPointerCaptured { return .ok }

        // 1) Warp cursor to view center (CoreGraphics uses a different coordinate system than Cocoa).
        let centerInView = CGPoint(x: view.bounds.midX, y: view.bounds.midY)
        let centerInWindow = view.convert(centerInView, to: nil)
        let cocoaScreenPoint = window.convertPoint(toScreen: centerInWindow) // origin: bottom-left, y up

        // CoreGraphics global display coordinates: origin at top-left of primary display, y down.
        let primaryFrame = NSScreen.screens.first(where: { $0.frame.origin == .zero })?.frame
            ?? NSScreen.main?.frame
            ?? .zero
        let cgScreenPoint = CGPoint(x: cocoaScreenPoint.x, y: primaryFrame.height - cocoaScreenPoint.y)

        if CGWarpMouseCursorPosition(cgScreenPoint) != .success {
            return .failed("CGWarpMouseCursorPosition failed (check Accessibility permissions if needed)")
        }

        // 2) Dissociate mouse and cursor so the cursor stays centered while we still receive deltas.
        if CGAssociateMouseAndMouseCursorPosition(0) != .success {
            return .failed("CGAssociateMouseAndMouseCursorPosition(false) failed")
        }

        // 3) Hide cursor (FPS-style).
        if !didHideCursor {
            NSCursor.hide()
            didHideCursor = true
        }

        isPointerCaptured = true
        return .ok
    }

    private func releasePointerCapture() -> PresentationSystem.RequestResult {
        // Idempotent release.
        if isPointerCaptured {
            _ = CGAssociateMouseAndMouseCursorPosition(1)
            isPointerCaptured = false
        }
        if didHideCursor {
            NSCursor.unhide()
            didHideCursor = false
        }
        return .ok
    }
}
#endif
