import Foundation
import CoreGraphics

/// Derived presentation facts (policy -> viewports layout).
/// Pure logic: does not touch platform APIs or Metal.
final class ViewportSystem {

    struct ViewportId: Hashable { let raw: String }
    enum ContentMode { case fitNoCrop, fillCrop, stretch }

    enum ViewportPolicy: Equatable {
        case singleFullScreen(ContentMode)
        case splitVertical(leftRatio: CGFloat, leftMode: ContentMode, rightMode: ContentMode)
    }

    struct Viewport: Equatable {
        let id: ViewportId
        /// Pixel rect in a top-left origin coordinate (y down), matching common UI coordinates.
        let rectPxTopLeft: CGRect
        let contentMode: ContentMode
    }

    struct ViewportLayout: Equatable {
        let windowPixelSize: CGSize
        let viewports: [Viewport]
    }

    struct ViewportLayoutChanged: Event { let layout: ViewportLayout }

    private(set) var policy: ViewportPolicy
    private(set) var layout: ViewportLayout
    private let events: EventBus

    init(initialDisplay: PresentationSystem.DisplayState, policy: ViewportPolicy, events: EventBus) {
        self.policy = policy
        self.events = events
        self.layout = Self.compute(display: initialDisplay, policy: policy)

        events.subscribe(PresentationSystem.PresentationChanged.self) { [weak self] e in
            guard let self else { return }
            let newLayout = Self.compute(display: e.new, policy: self.policy)
            if newLayout != self.layout {
                self.layout = newLayout
                self.events.publish(ViewportLayoutChanged(layout: newLayout))
            }
        }
    }

    private static func compute(display: PresentationSystem.DisplayState, policy: ViewportPolicy) -> ViewportLayout {
        let W = display.windowPixelSize.width
        let H = display.windowPixelSize.height

        switch policy {
        case .singleFullScreen(let mode):
            return .init(
                windowPixelSize: display.windowPixelSize,
                viewports: [
                    .init(
                        id: .init(raw: "main"),
                        rectPxTopLeft: .init(x: 0, y: 0, width: W, height: H),
                        contentMode: mode
                    )
                ]
            )

        case .splitVertical(let leftRatio, let leftMode, let rightMode):
            let leftW = max(0, min(W, W * leftRatio))
            let rightW = max(0, W - leftW)
            return .init(
                windowPixelSize: display.windowPixelSize,
                viewports: [
                    .init(id: .init(raw: "left"),
                          rectPxTopLeft: .init(x: 0, y: 0, width: leftW, height: H),
                          contentMode: leftMode),
                    .init(id: .init(raw: "right"),
                          rectPxTopLeft: .init(x: leftW, y: 0, width: rightW, height: H),
                          contentMode: rightMode),
                ]
            )
        }
    }
}
