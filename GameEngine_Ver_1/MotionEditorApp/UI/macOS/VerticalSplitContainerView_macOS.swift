#if os(macOS)
import AppKit

/// A simple vertical split container for AppKit:
/// - top content
/// - draggable divider (with resize cursor)
/// - bottom content
///
/// Uses manual internal frame layout so pane collapse/restore and divider drags
/// take effect in the same layout pass instead of waiting for another Auto Layout round.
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
        let topHeight = topHostView.frame.height
        let bottomHeight = bottomHostView.frame.height
        let dividerHeight = dividerView.frame.height
        let dividerVisible = !dividerView.isHidden
        return "bounds=\(fmtRect(bounds)) topHost=\(fmtRect(topHostView.frame)) bottomHost=\(fmtRect(bottomHostView.frame)) divider=\(fmtRect(dividerView.frame)) topCollapsed=\(isTopCollapsed) bottomCollapsed=\(isBottomCollapsed) dividerVisible=\(dividerVisible) topH=\(fmtScalar(topHeight)) bottomH=\(fmtScalar(bottomHeight)) dividerH=\(fmtScalar(dividerHeight)) storedRatio=\(fmtScalar(storedExpandedTopRatio))"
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
        applyPaneFrames()
    }

    private func commonInit() {
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor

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

        NSLayoutConstraint.activate([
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

    private struct PaneFrames {
        let top: CGRect
        let divider: CGRect
        let bottom: CGRect
    }

    private func applyPaneFrames() {
        let frames = resolvePaneFrames()
        topHostView.frame = frames.top
        dividerView.frame = frames.divider
        bottomHostView.frame = frames.bottom
        updateDividerVisibility()
    }

    private func resolvePaneFrames() -> PaneFrames {
        let totalHeight = max(0, bounds.height)
        let width = max(0, bounds.width)

        if isTopCollapsed && isBottomCollapsed {
            let topHeight = min(max(0, collapsedTopSizePt), totalHeight)
            let remaining = max(0, totalHeight - topHeight)
            let bottomHeight = min(max(0, collapsedBottomSizePt), remaining)
            return stackedPaneFrames(
                width: width,
                totalHeight: totalHeight,
                topHeight: topHeight,
                dividerHeight: 0,
                bottomHeight: bottomHeight
            )
        }

        let dividerHeight = currentDividerThickness()
        let topHeight: CGFloat
        let bottomHeight: CGFloat
        if isTopCollapsed {
            topHeight = min(max(0, collapsedTopSizePt), max(0, totalHeight - dividerHeight))
            bottomHeight = max(0, totalHeight - topHeight - dividerHeight)
        } else if isBottomCollapsed {
            bottomHeight = min(max(0, collapsedBottomSizePt), max(0, totalHeight - dividerHeight))
            topHeight = max(0, totalHeight - bottomHeight - dividerHeight)
        } else {
            let avail = max(0, totalHeight - dividerHeight)
            let desiredTopHeight = avail * storedExpandedTopRatio
            topHeight = clampTopHeight(desiredTopHeight, avail: avail)
            bottomHeight = max(0, totalHeight - topHeight - dividerHeight)
        }

        return stackedPaneFrames(
            width: width,
            totalHeight: totalHeight,
            topHeight: topHeight,
            dividerHeight: dividerHeight,
            bottomHeight: bottomHeight
        )
    }

    private func stackedPaneFrames(
        width: CGFloat,
        totalHeight: CGFloat,
        topHeight: CGFloat,
        dividerHeight: CGFloat,
        bottomHeight: CGFloat
    ) -> PaneFrames {
        var cursorY = totalHeight
        let resolvedTopHeight = max(0, topHeight)
        let resolvedDividerHeight = max(0, dividerHeight)
        let resolvedBottomHeight = max(0, bottomHeight)

        let topFrame = CGRect(
            x: 0,
            y: max(0, cursorY - resolvedTopHeight),
            width: width,
            height: resolvedTopHeight
        )
        cursorY -= resolvedTopHeight

        let dividerFrame = CGRect(
            x: 0,
            y: max(0, cursorY - resolvedDividerHeight),
            width: width,
            height: resolvedDividerHeight
        )
        cursorY -= resolvedDividerHeight

        let bottomFrame = CGRect(
            x: 0,
            y: max(0, cursorY - resolvedBottomHeight),
            width: width,
            height: resolvedBottomHeight
        )

        return PaneFrames(
            top: topFrame,
            divider: dividerFrame,
            bottom: bottomFrame
        )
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

        let cur = topHostView.frame.height > 0
            ? topHostView.frame.height
            : clampTopHeight(avail * storedExpandedTopRatio, avail: avail)
        // AppKit view coordinates: +Y is up. Dragging down usually yields negative translation.y.
        // We want divider to follow the mouse: drag down => divider down => top bigger.
        let next = clampTopHeight(cur - t.y, avail: avail)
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

    private func updateDividerVisibility() {
        let visible = (!isTopCollapsed && !isBottomCollapsed)
        dividerView.isHidden = !visible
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

