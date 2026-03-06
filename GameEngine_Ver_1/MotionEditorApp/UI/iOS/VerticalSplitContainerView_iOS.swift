#if os(iOS) || os(visionOS)
import UIKit

/// A simple vertical split container:
/// - top content
/// - draggable divider
/// - bottom content
///
/// Uses an internal height constraint for the top host and updates it via pan gesture.
final class VerticalSplitContainerView_iOS: UIView {
    let topHostView = UIView()
    let bottomHostView = UIView()

    var minTopSizePt: CGFloat = 120
    var minBottomSizePt: CGFloat = 180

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
                setNeedsLayout()
            }
        }
    }

    private let dividerView = UIView()
    private let dividerLine = UIView()
    private let dividerGrip = UIView()

    private var topHeightConstraint: NSLayoutConstraint?
    private var dividerThicknessConstraint: NSLayoutConstraint?

    private var isDraggingDivider: Bool = false
    private var lastAppliedAvail: CGFloat = -1

    override init(frame: CGRect) {
        super.init(frame: frame)
        commonInit()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        commonInit()
    }

    func setTopContentView(_ v: UIView?) {
        for sub in topHostView.subviews { sub.removeFromSuperview() }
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

    func setBottomContentView(_ v: UIView?) {
        for sub in bottomHostView.subviews { sub.removeFromSuperview() }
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

    override func layoutSubviews() {
        super.layoutSubviews()
        applyTopHeightFromRatioIfNeeded()
    }

    private func commonInit() {
        backgroundColor = .clear

        topHostView.translatesAutoresizingMaskIntoConstraints = false
        bottomHostView.translatesAutoresizingMaskIntoConstraints = false
        dividerView.translatesAutoresizingMaskIntoConstraints = false
        dividerLine.translatesAutoresizingMaskIntoConstraints = false
        dividerGrip.translatesAutoresizingMaskIntoConstraints = false

        dividerView.backgroundColor = .clear
        dividerLine.backgroundColor = UIColor.separator.withAlphaComponent(0.9)
        dividerGrip.backgroundColor = UIColor.tertiaryLabel.withAlphaComponent(0.35)
        dividerGrip.layer.cornerRadius = 2
        dividerGrip.layer.masksToBounds = true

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
            dividerLine.heightAnchor.constraint(equalToConstant: 1.0 / UIScreen.main.scale),

            // Small grip in the center.
            dividerGrip.centerXAnchor.constraint(equalTo: dividerView.centerXAnchor),
            dividerGrip.centerYAnchor.constraint(equalTo: dividerView.centerYAnchor),
            dividerGrip.widthAnchor.constraint(equalToConstant: 36),
            dividerGrip.heightAnchor.constraint(equalToConstant: 4),
        ])

        let pan = UIPanGestureRecognizer(target: self, action: #selector(onDividerPan(_:)))
        dividerView.addGestureRecognizer(pan)
        dividerView.isUserInteractionEnabled = true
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

    @objc private func onDividerPan(_ g: UIPanGestureRecognizer) {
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
        let next = clampTopHeight(cur + t.y, avail: avail) // drag down => top bigger
        topHeightConstraint?.constant = next
        topRatio = min(0.95, max(0.05, next / avail))

        setNeedsLayout()
        layoutIfNeeded()
    }
}

#endif

