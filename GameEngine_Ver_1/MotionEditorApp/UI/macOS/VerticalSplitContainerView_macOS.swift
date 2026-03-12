#if os(macOS)
import AppKit

/// A simple vertical split container for AppKit:
/// - top content
/// - draggable divider (with resize cursor)
/// - bottom content
///
/// Uses an internal height constraint for the top host and updates it via pan gesture.
/// Can also collapse either or both panes while remembering the last expanded split ratio.
final class VerticalSplitContainerView_macOS: NSView {
    let topHostView = NSView()
    let bottomHostView = NSView()

    var minTopSizePt: CGFloat = 120 {
        didSet { invalidateSplitLayout() }
    }
    var minBottomSizePt: CGFloat = 200 {
        didSet { invalidateSplitLayout() }
    }

    /// Height kept for the top pane while collapsed.
    var collapsedTopSizePt: CGFloat = 0 {
        didSet { invalidateSplitLayout() }
    }

    /// Height kept for the bottom pane while collapsed.
    var collapsedBottomSizePt: CGFloat = 0 {
        didSet { invalidateSplitLayout() }
    }

    /// Thickness of the interactive divider area.
    var dividerThickness: CGFloat = 10 {
        didSet { invalidateSplitLayout() }
    }

    /// Ratio of top height over available split height (excluding divider).
    /// Value is clamped into [0.05, 0.95] and only applies while both panes are expanded.
    var topRatio: CGFloat {
        get { storedExpandedTopRatio }
        set { setExpandedTopRatio(newValue, notify: true) }
    }

    var onExpandedTopRatioChanged: ((CGFloat) -> Void)?

    private(set) var isTopCollapsed: Bool = false
    private(set) var isBottomCollapsed: Bool = false

    private let dividerView = DividerView()
    private let dividerLine = NSView()
    private let dividerGrip = NSView()

    private var topHeightConstraint: NSLayoutConstraint?
    private var bottomHeightConstraint: NSLayoutConstraint?
    private var dividerThicknessConstraint: NSLayoutConstraint?
    private var bottomToBottomConstraint: NSLayoutConstraint?

    private var storedExpandedTopRatio: CGFloat = 0.40
    private var isDraggingDivider: Bool = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        commonInit()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        commonInit()
    }

    func applyPaneState(
        topCollapsed: Bool,
        bottomCollapsed: Bool,
        expandedTopRatio: CGFloat? = nil
    ) {
        if let expandedTopRatio {
            setExpandedTopRatio(expandedTopRatio, notify: false)
        }
        isTopCollapsed = topCollapsed
        isBottomCollapsed = bottomCollapsed
        invalidateSplitLayout()
    }

    func debugLayoutSummary() -> String {
        let topHeight = topHeightConstraint?.constant ?? -1
        let bottomHeight = bottomHeightConstraint?.constant ?? -1
        let dividerHeight = dividerThicknessConstraint?.constant ?? -1
        let dividerVisible = !dividerView.isHidden
        let bottomToBottomActive = bottomToBottomConstraint?.isActive ?? false
        let bottomHeightActive = bottomHeightConstraint?.isActive ?? false
        return "bounds=\(fmtRect(bounds)) topHost=\(fmtRect(topHostView.frame)) bottomHost=\(fmtRect(bottomHostView.frame)) divider=\(fmtRect(dividerView.frame)) topCollapsed=\(isTopCollapsed) bottomCollapsed=\(isBottomCollapsed) dividerVisible=\(dividerVisible) topH=\(fmtScalar(topHeight)) bottomH=\(fmtScalar(bottomHeight)) dividerH=\(fmtScalar(dividerHeight)) bottomToBottomActive=\(bottomToBottomActive) bottomHeightActive=\(bottomHeightActive) storedRatio=\(fmtScalar(storedExpandedTopRatio))"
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
        applyTopHeightFromCurrentState()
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
        let bottomH = bottomHostView.heightAnchor.constraint(equalToConstant: 200)
        bottomHeightConstraint = bottomH
        let bottomToBottom = bottomHostView.bottomAnchor.constraint(equalTo: bottomAnchor)
        bottomToBottomConstraint = bottomToBottom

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
            bottomToBottom,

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
        updateDividerVisibility()
    }

    private func availableSplitHeight() -> CGFloat {
        max(0, bounds.height - currentDividerThickness())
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

    private func applyTopHeightFromCurrentState() {
        updateDividerVisibility()
        let totalHeight = max(0, bounds.height)
        let bothCollapsed = isTopCollapsed && isBottomCollapsed
        updateBottomHostConstraints(forBothCollapsed: bothCollapsed)

        if bothCollapsed {
            let topHeight = min(max(0, collapsedTopSizePt), totalHeight)
            let remaining = max(0, totalHeight - topHeight)
            let bottomHeight = min(max(0, collapsedBottomSizePt), remaining)
            topHeightConstraint?.constant = topHeight
            bottomHeightConstraint?.constant = bottomHeight
            return
        }

        let avail = availableSplitHeight()
        let nextTopHeight: CGFloat
        if isTopCollapsed {
            nextTopHeight = min(max(0, collapsedTopSizePt), avail)
        } else if isBottomCollapsed {
            let collapsedBottom = min(max(0, collapsedBottomSizePt), avail)
            nextTopHeight = max(0, avail - collapsedBottom)
        } else {
            let desired = avail * storedExpandedTopRatio
            nextTopHeight = clampTopHeight(desired, avail: avail)
        }
        topHeightConstraint?.constant = nextTopHeight
    }

    @objc private func onDividerPan(_ g: NSPanGestureRecognizer) {
        guard !isTopCollapsed, !isBottomCollapsed else { return }
        let t = g.translation(in: self)
        g.setTranslation(.zero, in: self)

        let avail = availableSplitHeight()
        guard avail > 1 else { return }

        switch g.state {
        case .began:
            isDraggingDivider = true
        case .ended, .cancelled, .failed:
            isDraggingDivider = false
        default:
            break
        }

        let cur = topHeightConstraint?.constant ?? clampTopHeight(avail * storedExpandedTopRatio, avail: avail)
        // AppKit view coordinates: +Y is up. Dragging down usually yields negative translation.y.
        // We want divider to follow the mouse: drag down => divider down => top bigger.
        let next = clampTopHeight(cur - t.y, avail: avail)
        topHeightConstraint?.constant = next
        setExpandedTopRatio(next / avail, notify: true)

        needsLayout = true
        layoutSubtreeIfNeeded()
    }

    private func setExpandedTopRatio(_ ratio: CGFloat, notify: Bool) {
        let next = clampedExpandedRatio(ratio)
        guard abs(next - storedExpandedTopRatio) > 0.0001 else { return }
        storedExpandedTopRatio = next
        if notify {
            onExpandedTopRatioChanged?(next)
        }
        if !isDraggingDivider {
            invalidateSplitLayout()
        }
    }

    private func clampedExpandedRatio(_ ratio: CGFloat) -> CGFloat {
        let resolved = ratio.isFinite ? ratio : storedExpandedTopRatio
        return min(0.95, max(0.05, resolved))
    }

    private func currentDividerThickness() -> CGFloat {
        (!isTopCollapsed && !isBottomCollapsed) ? max(1, dividerThickness) : 0
    }

    private func updateBottomHostConstraints(forBothCollapsed bothCollapsed: Bool) {
        bottomToBottomConstraint?.isActive = !bothCollapsed
        bottomHeightConstraint?.isActive = bothCollapsed
    }

    private func updateDividerVisibility() {
        let visible = (!isTopCollapsed && !isBottomCollapsed)
        dividerView.isHidden = !visible
        dividerThicknessConstraint?.constant = currentDividerThickness()
    }

    private func invalidateSplitLayout() {
        updateDividerVisibility()
        needsLayout = true
    }

    private func fmtRect(_ rect: CGRect) -> String {
        "{x=\(fmtScalar(rect.origin.x)) y=\(fmtScalar(rect.origin.y)) w=\(fmtScalar(rect.size.width)) h=\(fmtScalar(rect.size.height))}"
    }

    private func fmtScalar(_ value: CGFloat) -> String {
        String(format: "%.1f", Double(value))
    }

    private final class DividerView: NSView {
        override func resetCursorRects() {
            addCursorRect(bounds, cursor: .resizeUpDown)
        }
    }
}

#endif

