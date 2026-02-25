import CoreGraphics
import Foundation

/// Virtual controls element ids that are user-configurable in the layout editor.
enum VirtualControlsElementId: String, Codable, CaseIterable {
    case dpad
    case buttonA
}

/// Anchor reference for positioning elements relative to safe-area corners.
enum VirtualControlsAnchor: String, Codable {
    case bottomLeft
    case bottomRight
}

/// Persistent (points-space) layout for a single virtual controls element.
///
/// Coordinate conventions:
/// - Offsets are in points (not pixels), and are interpreted relative to the anchor's SAFE-AREA corner.
/// - `centerOffsetXPts` is always "inward" from the anchor:
///   - bottomLeft: +X moves right
///   - bottomRight: +X moves left
/// - `centerOffsetYPts` is always upward from bottom anchors: +Y moves up.
struct VirtualControlsElementLayout: Codable, Equatable {
    var anchor: VirtualControlsAnchor
    var centerOffsetXPts: Double
    var centerOffsetYPts: Double
    var radiusPts: Double

    init(anchor: VirtualControlsAnchor, centerOffsetXPts: Double, centerOffsetYPts: Double, radiusPts: Double) {
        self.anchor = anchor
        self.centerOffsetXPts = centerOffsetXPts
        self.centerOffsetYPts = centerOffsetYPts
        self.radiusPts = radiusPts
    }
}

/// Persistent (points-space) layout for all supported virtual controls.
struct VirtualControlsLayout: Codable, Equatable {
    var version: Int
    var dpad: VirtualControlsElementLayout
    var buttonA: VirtualControlsElementLayout

    static func `default`(
        marginPts: Double = 18,
        dpadRadiusPts: Double = 84,
        buttonARadiusPts: Double = 58
    ) -> VirtualControlsLayout {
        VirtualControlsLayout(
            version: 1,
            dpad: VirtualControlsElementLayout(
                anchor: .bottomLeft,
                centerOffsetXPts: marginPts + dpadRadiusPts,
                centerOffsetYPts: marginPts + dpadRadiusPts,
                radiusPts: dpadRadiusPts
            ),
            buttonA: VirtualControlsElementLayout(
                anchor: .bottomRight,
                centerOffsetXPts: marginPts + buttonARadiusPts,
                centerOffsetYPts: marginPts + buttonARadiusPts,
                radiusPts: buttonARadiusPts
            )
        )
    }
}

struct VirtualControlsElementGeometry: Equatable {
    var centerPx: CGPoint
    var radiusPx: CGFloat
    var containerRectPx: CGRect
}

enum VirtualControlsLayoutMath {
    static func anchorOriginPx(
        anchor: VirtualControlsAnchor,
        display: PresentationSystem.DisplayState,
        windowSizePx: CGSize
    ) -> CGPoint {
        let s = max(1.0, display.scale)
        let safeLeftPx = display.safeAreaInsets.left * s
        let safeRightPx = display.safeAreaInsets.right * s
        let safeBottomPx = display.safeAreaInsets.bottom * s

        switch anchor {
        case .bottomLeft:
            return CGPoint(x: safeLeftPx, y: windowSizePx.height - safeBottomPx)
        case .bottomRight:
            return CGPoint(x: windowSizePx.width - safeRightPx, y: windowSizePx.height - safeBottomPx)
        }
    }

    static func geometry(
        layout: VirtualControlsElementLayout,
        display: PresentationSystem.DisplayState,
        windowSizePx: CGSize
    ) -> VirtualControlsElementGeometry {
        let s = max(1.0, display.scale)
        let origin = anchorOriginPx(anchor: layout.anchor, display: display, windowSizePx: windowSizePx)

        let dx = CGFloat(layout.centerOffsetXPts) * s
        let dy = CGFloat(layout.centerOffsetYPts) * s
        let r = max(1.0, CGFloat(layout.radiusPts) * s)

        let center: CGPoint = {
            switch layout.anchor {
            case .bottomLeft:
                return CGPoint(x: origin.x + dx, y: origin.y - dy)
            case .bottomRight:
                return CGPoint(x: origin.x - dx, y: origin.y - dy)
            }
        }()

        let rect = CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2)
        return VirtualControlsElementGeometry(centerPx: center, radiusPx: r, containerRectPx: rect)
    }

    static func clampCenterPx(
        centerPx: CGPoint,
        radiusPx: CGFloat,
        display: PresentationSystem.DisplayState,
        windowSizePx: CGSize
    ) -> CGPoint {
        let s = max(1.0, display.scale)
        let safeLeftPx = display.safeAreaInsets.left * s
        let safeRightPx = display.safeAreaInsets.right * s
        let safeTopPx = display.safeAreaInsets.top * s
        let safeBottomPx = display.safeAreaInsets.bottom * s

        let minX = safeLeftPx + radiusPx
        let maxX = (windowSizePx.width - safeRightPx) - radiusPx
        let minY = safeTopPx + radiusPx
        let maxY = (windowSizePx.height - safeBottomPx) - radiusPx

        let x = min(max(centerPx.x, minX), maxX)
        let y = min(max(centerPx.y, minY), maxY)
        return CGPoint(x: x, y: y)
    }

    static func setCenterPx(
        _ centerPx: CGPoint,
        layout: inout VirtualControlsElementLayout,
        display: PresentationSystem.DisplayState,
        windowSizePx: CGSize
    ) {
        let s = max(1.0, display.scale)
        let origin = anchorOriginPx(anchor: layout.anchor, display: display, windowSizePx: windowSizePx)

        let dxPx: CGFloat
        switch layout.anchor {
        case .bottomLeft:
            dxPx = centerPx.x - origin.x
        case .bottomRight:
            dxPx = origin.x - centerPx.x
        }
        let dyPx = origin.y - centerPx.y

        layout.centerOffsetXPts = Double(dxPx / s)
        layout.centerOffsetYPts = Double(dyPx / s)
    }
}

