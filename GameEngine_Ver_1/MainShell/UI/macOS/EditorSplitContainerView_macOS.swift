#if os(macOS)
import AppKit

/// Desktop editor split container:
/// - fixed-width toolbar on the left
/// - optional side panel in the middle
/// - render surface on the right
/// - draggable divider that changes only the panel width
final class EditorSplitContainerView_macOS: NSView {
    let toolbarHostView = NSView()
    let panelHostView = NSView()
    let metalHostView = NSView()

    var toolbarWidth: CGFloat {
        get { _toolbarWidth }
        set {
            let clamped = max(1, newValue)
            if abs(_toolbarWidth - clamped) <= 0.5 { return }
            _toolbarWidth = clamped
            toolbarWidthConstraint?.constant = clamped
            needsLayout = true
        }
    }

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
    private let dividerLine = NSView()
    private let dividerGrip = NSView()

    private var _toolbarWidth: CGFloat = 60
    private var _minPanelWidth: CGFloat = 220
    private var _maxPanelWidthRatio: CGFloat = 0.60
    private var _dividerThickness: CGFloat = 10

    private var toolbarAndPanelConstraints: [NSLayoutConstraint] = []
    private var toolbarOnlyConstraints: [NSLayoutConstraint] = []
    private var fullscreenConstraints: [NSLayoutConstraint] = []
    private var toolbarWidthConstraint: NSLayoutConstraint?
    private var panelWidthConstraint: NSLayoutConstraint?
    private var dividerWidthConstraint: NSLayoutConstraint?

    private var isToolbarVisible: Bool = false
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

    func setToolbarVisible(_ visible: Bool, animated: Bool = false) {
        _ = animated
        if isToolbarVisible == visible {
            if visible, isPanelVisible { applyDesiredPanelWidthIfNeeded() }
            return
        }

        isToolbarVisible = visible
        updateChildHiddenState()
        updateConstraintsForVisibility()
        if visible, isPanelVisible {
            applyDesiredPanelWidthIfNeeded()
        }
        needsLayout = true
        layoutSubtreeIfNeeded()
    }

    func setToolbarContentView(_ v: NSView?) {
        toolbarHostView.subviews.forEach { $0.removeFromSuperview() }
        guard let v else { return }
        v.translatesAutoresizingMaskIntoConstraints = false
        toolbarHostView.addSubview(v)
        NSLayoutConstraint.activate([
            v.leadingAnchor.constraint(equalTo: toolbarHostView.leadingAnchor),
            v.trailingAnchor.constraint(equalTo: toolbarHostView.trailingAnchor),
            v.topAnchor.constraint(equalTo: toolbarHostView.topAnchor),
            v.bottomAnchor.constraint(equalTo: toolbarHostView.bottomAnchor),
        ])
    }

    func setPanelVisible(_ visible: Bool, animated: Bool = false) {
        _ = animated
        if isPanelVisible == visible {
            if visible, isToolbarVisible { applyDesiredPanelWidthIfNeeded() }
            return
        }

        isPanelVisible = visible
        updateChildHiddenState()
        updateConstraintsForVisibility()
        if visible, isToolbarVisible {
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
        if isToolbarVisible, isPanelVisible, !isDraggingDivider {
            applyDesiredPanelWidthIfNeeded()
            needsLayout = true
            layoutSubtreeIfNeeded()
        }
    }

    override func layout() {
        super.layout()
        if isToolbarVisible, isPanelVisible, !isDraggingDivider {
            applyDesiredPanelWidthIfNeeded()
        }
    }

    private func commonInit() {
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor

        toolbarHostView.translatesAutoresizingMaskIntoConstraints = false
        metalHostView.translatesAutoresizingMaskIntoConstraints = false
        panelHostView.translatesAutoresizingMaskIntoConstraints = false
        dividerView.translatesAutoresizingMaskIntoConstraints = false
        dividerLine.translatesAutoresizingMaskIntoConstraints = false
        dividerGrip.translatesAutoresizingMaskIntoConstraints = false

        dividerView.wantsLayer = true
        dividerView.layer?.backgroundColor = NSColor.clear.cgColor

        dividerLine.wantsLayer = true
        dividerLine.layer?.backgroundColor = NSColor.separatorColor.withAlphaComponent(0.9).cgColor

        dividerGrip.wantsLayer = true
        dividerGrip.layer?.backgroundColor = NSColor.tertiaryLabelColor.withAlphaComponent(0.35).cgColor
        dividerGrip.layer?.cornerRadius = 1.5

        addSubview(toolbarHostView)
        addSubview(panelHostView)
        addSubview(dividerView)
        addSubview(metalHostView)
        dividerView.addSubview(dividerLine)
        dividerView.addSubview(dividerGrip)

        NSLayoutConstraint.activate([
            // Keep the 10pt divider view as the drag hit target, but only
            // render a thin centered line so the split looks visually lighter.
            dividerLine.centerXAnchor.constraint(equalTo: dividerView.centerXAnchor),
            dividerLine.topAnchor.constraint(equalTo: dividerView.topAnchor),
            dividerLine.bottomAnchor.constraint(equalTo: dividerView.bottomAnchor),
            dividerLine.widthAnchor.constraint(equalToConstant: 1.0),

            dividerGrip.centerXAnchor.constraint(equalTo: dividerView.centerXAnchor),
            dividerGrip.centerYAnchor.constraint(equalTo: dividerView.centerYAnchor),
            dividerGrip.widthAnchor.constraint(equalToConstant: 3),
            dividerGrip.heightAnchor.constraint(equalToConstant: 32),
        ])

        let pan = NSPanGestureRecognizer(target: self, action: #selector(onDividerPan(_:)))
        dividerView.addGestureRecognizer(pan)

        rebuildConstraints()
        updateChildHiddenState()
        updateConstraintsForVisibility()
    }

    private func rebuildConstraints() {
        NSLayoutConstraint.deactivate(toolbarAndPanelConstraints + toolbarOnlyConstraints + fullscreenConstraints)
        toolbarAndPanelConstraints.removeAll(keepingCapacity: true)
        toolbarOnlyConstraints.removeAll(keepingCapacity: true)
        fullscreenConstraints.removeAll(keepingCapacity: true)

        let toolbarW = toolbarHostView.widthAnchor.constraint(equalToConstant: toolbarWidth)
        toolbarWidthConstraint = toolbarW

        let panelW = panelHostView.widthAnchor.constraint(equalToConstant: desiredPanelWidth)
        panelWidthConstraint = panelW

        let dividerW = dividerView.widthAnchor.constraint(equalToConstant: dividerThickness)
        dividerWidthConstraint = dividerW

        toolbarAndPanelConstraints = [
            toolbarHostView.leadingAnchor.constraint(equalTo: leadingAnchor),
            toolbarHostView.topAnchor.constraint(equalTo: topAnchor),
            toolbarHostView.bottomAnchor.constraint(equalTo: bottomAnchor),
            toolbarW,

            panelHostView.leadingAnchor.constraint(equalTo: toolbarHostView.trailingAnchor),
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

        toolbarOnlyConstraints = [
            toolbarHostView.leadingAnchor.constraint(equalTo: leadingAnchor),
            toolbarHostView.topAnchor.constraint(equalTo: topAnchor),
            toolbarHostView.bottomAnchor.constraint(equalTo: bottomAnchor),
            toolbarW,

            metalHostView.leadingAnchor.constraint(equalTo: toolbarHostView.trailingAnchor),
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

    private func updateChildHiddenState() {
        toolbarHostView.isHidden = !isToolbarVisible
        let showPanel = (isToolbarVisible && isPanelVisible)
        panelHostView.isHidden = !showPanel
        dividerView.isHidden = !showPanel
    }

    private func updateConstraintsForVisibility() {
        NSLayoutConstraint.deactivate(toolbarAndPanelConstraints + toolbarOnlyConstraints + fullscreenConstraints)
        if !isToolbarVisible {
            NSLayoutConstraint.activate(fullscreenConstraints)
            return
        }
        if isPanelVisible {
            NSLayoutConstraint.activate(toolbarAndPanelConstraints)
        } else {
            NSLayoutConstraint.activate(toolbarOnlyConstraints)
        }
    }

    private func availableWidthForPanel() -> CGFloat {
        let toolbarReserved = isToolbarVisible ? toolbarWidth : 0
        return max(0, bounds.width - toolbarReserved - dividerThickness)
    }

    private func clampPanelWidth(_ desired: CGFloat, availableWidth: CGFloat) -> CGFloat {
        guard availableWidth > 0 else { return 0 }

        let maxAllowed = min(availableWidth, max(minPanelWidth, availableWidth * maxPanelWidthRatio))
        let minAllowed = min(minPanelWidth, maxAllowed)
        return min(maxAllowed, max(minAllowed, desired))
    }

    private func applyDesiredPanelWidthIfNeeded() {
        guard isToolbarVisible, isPanelVisible else { return }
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
        guard isToolbarVisible, isPanelVisible else { return }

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
