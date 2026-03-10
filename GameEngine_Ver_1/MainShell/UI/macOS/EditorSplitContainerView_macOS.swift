#if os(macOS)
import AppKit

/// Desktop editor split container:
/// - render surface on the right
/// - optional side panel on the left
/// - draggable divider that changes the panel width
final class EditorSplitContainerView_macOS: NSView {
    let metalHostView = NSView()
    let panelHostView = NSView()

    var minPanelWidth: CGFloat {
        get { _minPanelWidth }
        set {
            let clamped = max(1, newValue)
            if abs(_minPanelWidth - clamped) <= 0.5 { return }
            _minPanelWidth = clamped
            needsLayout = true
        }
    }

    var maxPanelWidthRatio: CGFloat {
        get { _maxPanelWidthRatio }
        set {
            let clamped = min(0.95, max(0.05, newValue))
            if abs(_maxPanelWidthRatio - clamped) <= 0.0001 { return }
            _maxPanelWidthRatio = clamped
            needsLayout = true
        }
    }

    var dividerThickness: CGFloat {
        get { _dividerThickness }
        set {
            let clamped = max(1, newValue)
            if abs(_dividerThickness - clamped) <= 0.5 { return }
            _dividerThickness = clamped
            dividerWidthConstraint?.constant = clamped
            needsLayout = true
        }
    }

    var onPanelWidthChanged: ((CGFloat) -> Void)?

    private let dividerView = DividerView()
    private let dividerGrip = NSView()

    private var _minPanelWidth: CGFloat = 220
    private var _maxPanelWidthRatio: CGFloat = 0.60
    private var _dividerThickness: CGFloat = 10

    private var splitConstraints: [NSLayoutConstraint] = []
    private var fullscreenConstraints: [NSLayoutConstraint] = []
    private var panelWidthConstraint: NSLayoutConstraint?
    private var dividerWidthConstraint: NSLayoutConstraint?

    private var isPanelVisible: Bool = false
    private var desiredPanelWidth: CGFloat = 360
    private var lastReportedPanelWidth: CGFloat = -1
    private var isDraggingDivider: Bool = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        commonInit()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        commonInit()
    }

    func setPanelVisible(_ visible: Bool, animated: Bool = false) {
        _ = animated
        if isPanelVisible == visible {
            if visible { applyDesiredPanelWidthIfNeeded() }
            return
        }

        isPanelVisible = visible
        panelHostView.isHidden = !visible
        dividerView.isHidden = !visible
        updateConstraintsForVisibility()
        if visible {
            applyDesiredPanelWidthIfNeeded()
        }
        needsLayout = true
        layoutSubtreeIfNeeded()
    }

    func setPanelContentView(_ v: NSView?) {
        panelHostView.subviews.forEach { $0.removeFromSuperview() }
        guard let v else { return }
        v.translatesAutoresizingMaskIntoConstraints = false
        panelHostView.addSubview(v)
        NSLayoutConstraint.activate([
            v.leadingAnchor.constraint(equalTo: panelHostView.leadingAnchor),
            v.trailingAnchor.constraint(equalTo: panelHostView.trailingAnchor),
            v.topAnchor.constraint(equalTo: panelHostView.topAnchor),
            v.bottomAnchor.constraint(equalTo: panelHostView.bottomAnchor),
        ])
    }

    func setPanelWidth(_ width: CGFloat, animated: Bool = false) {
        _ = animated
        guard width.isFinite else { return }
        desiredPanelWidth = max(1, width)
        if isPanelVisible, !isDraggingDivider {
            applyDesiredPanelWidthIfNeeded()
            needsLayout = true
            layoutSubtreeIfNeeded()
        }
    }

    override func layout() {
        super.layout()
        if isPanelVisible, !isDraggingDivider {
            applyDesiredPanelWidthIfNeeded()
        }
    }

    private func commonInit() {
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor

        metalHostView.translatesAutoresizingMaskIntoConstraints = false
        panelHostView.translatesAutoresizingMaskIntoConstraints = false
        dividerView.translatesAutoresizingMaskIntoConstraints = false
        dividerGrip.translatesAutoresizingMaskIntoConstraints = false

        dividerView.wantsLayer = true
        dividerView.layer?.backgroundColor = NSColor.separatorColor.withAlphaComponent(0.9).cgColor

        dividerGrip.wantsLayer = true
        dividerGrip.layer?.backgroundColor = NSColor.tertiaryLabelColor.withAlphaComponent(0.35).cgColor
        dividerGrip.layer?.cornerRadius = 2.0

        addSubview(panelHostView)
        addSubview(dividerView)
        addSubview(metalHostView)
        dividerView.addSubview(dividerGrip)

        NSLayoutConstraint.activate([
            dividerGrip.centerXAnchor.constraint(equalTo: dividerView.centerXAnchor),
            dividerGrip.centerYAnchor.constraint(equalTo: dividerView.centerYAnchor),
            dividerGrip.widthAnchor.constraint(equalToConstant: 4),
            dividerGrip.heightAnchor.constraint(equalToConstant: 36),
        ])

        let pan = NSPanGestureRecognizer(target: self, action: #selector(onDividerPan(_:)))
        dividerView.addGestureRecognizer(pan)

        rebuildConstraints()
        panelHostView.isHidden = true
        dividerView.isHidden = true
        updateConstraintsForVisibility()
    }

    private func rebuildConstraints() {
        NSLayoutConstraint.deactivate(splitConstraints + fullscreenConstraints)
        splitConstraints.removeAll(keepingCapacity: true)
        fullscreenConstraints.removeAll(keepingCapacity: true)

        let panelW = panelHostView.widthAnchor.constraint(equalToConstant: desiredPanelWidth)
        panelWidthConstraint = panelW

        let dividerW = dividerView.widthAnchor.constraint(equalToConstant: dividerThickness)
        dividerWidthConstraint = dividerW

        splitConstraints = [
            panelHostView.leadingAnchor.constraint(equalTo: leadingAnchor),
            panelHostView.topAnchor.constraint(equalTo: topAnchor),
            panelHostView.bottomAnchor.constraint(equalTo: bottomAnchor),
            panelW,

            dividerView.leadingAnchor.constraint(equalTo: panelHostView.trailingAnchor),
            dividerView.topAnchor.constraint(equalTo: topAnchor),
            dividerView.bottomAnchor.constraint(equalTo: bottomAnchor),
            dividerW,

            metalHostView.leadingAnchor.constraint(equalTo: dividerView.trailingAnchor),
            metalHostView.trailingAnchor.constraint(equalTo: trailingAnchor),
            metalHostView.topAnchor.constraint(equalTo: topAnchor),
            metalHostView.bottomAnchor.constraint(equalTo: bottomAnchor),
        ]

        fullscreenConstraints = [
            metalHostView.leadingAnchor.constraint(equalTo: leadingAnchor),
            metalHostView.trailingAnchor.constraint(equalTo: trailingAnchor),
            metalHostView.topAnchor.constraint(equalTo: topAnchor),
            metalHostView.bottomAnchor.constraint(equalTo: bottomAnchor),
        ]
    }

    private func updateConstraintsForVisibility() {
        NSLayoutConstraint.deactivate(splitConstraints + fullscreenConstraints)
        if isPanelVisible {
            NSLayoutConstraint.activate(splitConstraints)
        } else {
            NSLayoutConstraint.activate(fullscreenConstraints)
        }
    }

    private func availableWidthForPanel() -> CGFloat {
        max(0, bounds.width - dividerThickness)
    }

    private func clampPanelWidth(_ desired: CGFloat, availableWidth: CGFloat) -> CGFloat {
        guard availableWidth > 0 else { return 0 }

        let maxAllowed = min(availableWidth, max(minPanelWidth, availableWidth * maxPanelWidthRatio))
        let minAllowed = min(minPanelWidth, maxAllowed)
        return min(maxAllowed, max(minAllowed, desired))
    }

    private func applyDesiredPanelWidthIfNeeded() {
        let avail = availableWidthForPanel()
        guard avail > 0 else { return }

        let next = clampPanelWidth(desiredPanelWidth, availableWidth: avail)
        if let c = panelWidthConstraint, abs(c.constant - next) > 0.5 {
            c.constant = next
        }
    }

    private func reportPanelWidthIfNeeded(_ width: CGFloat) {
        guard width.isFinite else { return }
        if lastReportedPanelWidth.isFinite, abs(lastReportedPanelWidth - width) <= 0.5 {
            return
        }
        lastReportedPanelWidth = width
        onPanelWidthChanged?(width)
    }

    @objc private func onDividerPan(_ g: NSPanGestureRecognizer) {
        guard isPanelVisible else { return }

        let t = g.translation(in: self)
        g.setTranslation(.zero, in: self)

        let avail = availableWidthForPanel()
        guard avail > 1 else { return }

        switch g.state {
        case .began:
            isDraggingDivider = true
        case .ended, .cancelled, .failed:
            isDraggingDivider = false
        default:
            break
        }

        let cur = panelWidthConstraint?.constant ?? clampPanelWidth(desiredPanelWidth, availableWidth: avail)
        let next = clampPanelWidth(cur + t.x, availableWidth: avail)
        panelWidthConstraint?.constant = next
        desiredPanelWidth = next
        reportPanelWidthIfNeeded(next)

        needsLayout = true
        layoutSubtreeIfNeeded()
    }

    private final class DividerView: NSView {
        override func resetCursorRects() {
            addCursorRect(bounds, cursor: .resizeLeftRight)
        }
    }
}

#endif
