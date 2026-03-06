#if os(macOS)
import AppKit

/// A simple vertical split container for AppKit:
/// - top content
/// - draggable divider (with resize cursor)
/// - bottom content
///
/// Uses an internal height constraint for the top host and updates it via pan gesture.
final class VerticalSplitContainerView_macOS: NSView {
    let topHostView = NSView()
    let bottomHostView = NSView()

    var minTopSizePt: CGFloat = 120
    var minBottomSizePt: CGFloat = 200

    /// Thickness of the interactive divider area.
    var dividerThickness: CGFloat = 10 {
        didSet { dividerThicknessConstraint?.constant = dividerThickness }
    }

    /// Ratio of top height over available split height (excluding divider).
    /// Value is clamped into [0.05, 0.95] when applied.
    var topRatio: CGFloat = 0.40 {
        didSet {
            topRatio = min(0.95, max(0.05, topRatio))
            if !isDraggingDivider {
                needsLayout = true
            }
        }
    }

    private let dividerView = DividerView()
    private let dividerLine = NSView()
    private let dividerGrip = NSView()

    private var topHeightConstraint: NSLayoutConstraint?
    private var dividerThicknessConstraint: NSLayoutConstraint?

    private var isDraggingDivider: Bool = false
    private var lastAppliedAvail: CGFloat = -1

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        commonInit()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        commonInit()
    }

    func setTopContentView(_ v: NSView?) {
        topHostView.subviews.forEach { $0.removeFromSuperview() }
        guard let v else { return }
        v.translatesAutoresizingMaskIntoConstraints = false
        topHostView.addSubview(v)
        NSLayoutConstraint.activate([
            v.leadingAnchor.constraint(equalTo: topHostView.leadingAnchor),
            v.trailingAnchor.constraint(equalTo: topHostView.trailingAnchor),
            v.topAnchor.constraint(equalTo: topHostView.topAnchor),
            v.bottomAnchor.constraint(equalTo: topHostView.bottomAnchor),
        ])
    }

    func setBottomContentView(_ v: NSView?) {
        bottomHostView.subviews.forEach { $0.removeFromSuperview() }
        guard let v else { return }
        v.translatesAutoresizingMaskIntoConstraints = false
        bottomHostView.addSubview(v)
        NSLayoutConstraint.activate([
            v.leadingAnchor.constraint(equalTo: bottomHostView.leadingAnchor),
            v.trailingAnchor.constraint(equalTo: bottomHostView.trailingAnchor),
            v.topAnchor.constraint(equalTo: bottomHostView.topAnchor),
            v.bottomAnchor.constraint(equalTo: bottomHostView.bottomAnchor),
        ])
    }

    override func layout() {
        super.layout()
        applyTopHeightFromRatioIfNeeded()
    }

    private func commonInit() {
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor

        topHostView.translatesAutoresizingMaskIntoConstraints = false
        bottomHostView.translatesAutoresizingMaskIntoConstraints = false
        dividerView.translatesAutoresizingMaskIntoConstraints = false
        dividerLine.translatesAutoresizingMaskIntoConstraints = false
        dividerGrip.translatesAutoresizingMaskIntoConstraints = false

        dividerLine.wantsLayer = true
        dividerLine.layer?.backgroundColor = NSColor.separatorColor.withAlphaComponent(0.9).cgColor

        dividerGrip.wantsLayer = true
        dividerGrip.layer?.backgroundColor = NSColor.tertiaryLabelColor.withAlphaComponent(0.35).cgColor
        dividerGrip.layer?.cornerRadius = 2.0

        addSubview(topHostView)
        addSubview(dividerView)
        addSubview(bottomHostView)
        dividerView.addSubview(dividerLine)
        dividerView.addSubview(dividerGrip)

        let dividerH = dividerView.heightAnchor.constraint(equalToConstant: dividerThickness)
        dividerThicknessConstraint = dividerH

        let topH = topHostView.heightAnchor.constraint(equalToConstant: 200)
        topHeightConstraint = topH

        NSLayoutConstraint.activate([
            topHostView.leadingAnchor.constraint(equalTo: leadingAnchor),
            topHostView.trailingAnchor.constraint(equalTo: trailingAnchor),
            topHostView.topAnchor.constraint(equalTo: topAnchor),
            topH,

            dividerView.leadingAnchor.constraint(equalTo: leadingAnchor),
            dividerView.trailingAnchor.constraint(equalTo: trailingAnchor),
            dividerView.topAnchor.constraint(equalTo: topHostView.bottomAnchor),
            dividerH,

            bottomHostView.leadingAnchor.constraint(equalTo: leadingAnchor),
            bottomHostView.trailingAnchor.constraint(equalTo: trailingAnchor),
            bottomHostView.topAnchor.constraint(equalTo: dividerView.bottomAnchor),
            bottomHostView.bottomAnchor.constraint(equalTo: bottomAnchor),

            // 1px line centered in the interactive divider area.
            dividerLine.centerYAnchor.constraint(equalTo: dividerView.centerYAnchor),
            dividerLine.leadingAnchor.constraint(equalTo: dividerView.leadingAnchor),
            dividerLine.trailingAnchor.constraint(equalTo: dividerView.trailingAnchor),
            dividerLine.heightAnchor.constraint(equalToConstant: 1.0),

            // Small grip in the center.
            dividerGrip.centerXAnchor.constraint(equalTo: dividerView.centerXAnchor),
            dividerGrip.centerYAnchor.constraint(equalTo: dividerView.centerYAnchor),
            dividerGrip.widthAnchor.constraint(equalToConstant: 36),
            dividerGrip.heightAnchor.constraint(equalToConstant: 4),
        ])

        let pan = NSPanGestureRecognizer(target: self, action: #selector(onDividerPan(_:)))
        dividerView.addGestureRecognizer(pan)
    }

    private func availableSplitHeight() -> CGFloat {
        max(0, bounds.height - dividerThickness)
    }

    private func clampTopHeight(_ desired: CGFloat, avail: CGFloat) -> CGFloat {
        if avail <= 0 { return 0 }
        // If available space can't satisfy minTop+minBottom simultaneously,
        // let bottom shrink below minBottom so top never collapses to 0.
        let minTopEffective = min(minTopSizePt, avail)
        if avail >= (minTopSizePt + minBottomSizePt) {
            let minAllowedTop = minTopSizePt
            let maxAllowedTop = max(0, avail - minBottomSizePt)
            return min(maxAllowedTop, max(minAllowedTop, desired))
        } else {
            let minAllowedTop = minTopEffective
            let maxAllowedTop = avail // bottom can shrink to 0 in tight layouts
            return min(maxAllowedTop, max(minAllowedTop, desired))
        }
    }

    private func applyTopHeightFromRatioIfNeeded() {
        guard !isDraggingDivider else { return }
        let avail = availableSplitHeight()
        if avail <= 1 { return }

        if lastAppliedAvail.isFinite, abs(avail - lastAppliedAvail) <= 0.5 {
            return
        }
        lastAppliedAvail = avail

        let desired = avail * topRatio
        let h = clampTopHeight(desired, avail: avail)
        topHeightConstraint?.constant = h
        topRatio = min(0.95, max(0.05, h / avail))
    }

    @objc private func onDividerPan(_ g: NSPanGestureRecognizer) {
        let t = g.translation(in: self)
        g.setTranslation(.zero, in: self)

        let avail = availableSplitHeight()
        guard avail > 1 else { return }

        switch g.state {
        case .began:
            isDraggingDivider = true
        case .ended, .cancelled, .failed:
            isDraggingDivider = false
            lastAppliedAvail = avail
        default:
            break
        }

        let cur = topHeightConstraint?.constant ?? (avail * topRatio)
        // AppKit view coordinates: +Y is up. Dragging down usually yields negative translation.y.
        // We want divider to follow the mouse: drag down => divider down => top bigger.
        let next = clampTopHeight(cur - t.y, avail: avail)
        topHeightConstraint?.constant = next
        topRatio = min(0.95, max(0.05, next / avail))

        needsLayout = true
        layoutSubtreeIfNeeded()
    }

    private final class DividerView: NSView {
        override func resetCursorRects() {
            addCursorRect(bounds, cursor: .resizeUpDown)
        }
    }
}

#endif

