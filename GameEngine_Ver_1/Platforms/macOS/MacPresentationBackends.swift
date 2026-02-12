#if os(macOS)
import AppKit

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

    func bind(window: NSWindow?) { self.window = window }

    func requestOrientationLock(_ lock: PresentationSystem.OrientationLock) -> PresentationSystem.RequestResult {
        .unsupported
    }

    func requestWindowLogicalSize(_ size: CGSize) -> PresentationSystem.RequestResult {
        guard let window else { return .failed("No NSWindow bound") }
        window.setContentSize(size)
        return .ok
    }
}
#endif
