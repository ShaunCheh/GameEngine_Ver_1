#if canImport(UIKit) && !os(watchOS)
import UIKit

/// A simple split container for Editor UI:
/// - Portrait: Metal on top, panel at bottom
/// - Landscape: Metal on left, panel on right
/// - Drag divider to resize panel (ratio-based, with min/max constraints).
final class EditorSplitContainerView_iOS: UIView {
    enum AxisMode: Equatable { case vertical, horizontal }

    let metalHostView = UIView()
    let panelHostView = UIView()

    private let dividerView = UIView()
    private let dividerGrip = UIView()

    private var axisMode: AxisMode = .vertical

    // Sizing policy
    var minPanelSizePt: CGFloat = 220
    var maxPanelRatio: CGFloat = 0.60
    private var panelRatio: CGFloat = 0.33

    private var verticalConstraints: [NSLayoutConstraint] = []
    private var horizontalConstraints: [NSLayoutConstraint] = []
    private var fullscreenConstraints: [NSLayoutConstraint] = []

    private var panelHeightConstraint: NSLayoutConstraint?
    private var panelWidthConstraint: NSLayoutConstraint?

    private var isPanelVisible: Bool = true

    override init(frame: CGRect) {
        super.init(frame: frame)
        commonInit()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        commonInit()
    }

    private func commonInit() {
        backgroundColor = .systemBackground

        metalHostView.translatesAutoresizingMaskIntoConstraints = false
        panelHostView.translatesAutoresizingMaskIntoConstraints = false
        dividerView.translatesAutoresizingMaskIntoConstraints = false
        dividerGrip.translatesAutoresizingMaskIntoConstraints = false

        dividerView.backgroundColor = UIColor.separator.withAlphaComponent(0.9)
        dividerGrip.backgroundColor = UIColor.tertiaryLabel.withAlphaComponent(0.35)
        dividerGrip.layer.cornerRadius = 2.0
        dividerGrip.layer.masksToBounds = true

        addSubview(metalHostView)
        addSubview(dividerView)
        addSubview(panelHostView)
        dividerView.addSubview(dividerGrip)

        NSLayoutConstraint.activate([
            dividerGrip.centerXAnchor.constraint(equalTo: dividerView.centerXAnchor),
            dividerGrip.centerYAnchor.constraint(equalTo: dividerView.centerYAnchor),
            dividerGrip.widthAnchor.constraint(equalToConstant: 36),
            dividerGrip.heightAnchor.constraint(equalToConstant: 4),
        ])

        let pan = UIPanGestureRecognizer(target: self, action: #selector(onDividerPan(_:)))
        dividerView.addGestureRecognizer(pan)
        dividerView.isUserInteractionEnabled = true

        rebuildConstraints()
        updateAxisModeAndApplyConstraints(force: true)
        applyPanelSizeFromRatio(animated: false)
    }

    func setPanelVisible(_ visible: Bool, animated: Bool = false) {
        guard visible != isPanelVisible else { return }
        isPanelVisible = visible

        if visible {
            if animated {
                panelHostView.alpha = 0
                dividerView.alpha = 0
            } else {
                panelHostView.alpha = 1
                dividerView.alpha = 1
            }

            panelHostView.isHidden = false
            dividerView.isHidden = false

            // IMPORTANT:
            // When coming from fullscreen mode, panelHostView may have an old/undefined frame.
            // If we animate the first layout pass, AutoLayout will interpolate from that old frame
            // (often x=0) to the final constraint-resolved position, which looks like the panel
            // slides in from the left before snapping to the right in landscape.
            UIView.performWithoutAnimation {
                self.updateAxisModeAndApplyConstraints(force: true)
                self.applyPanelSizeFromRatio(animated: false)
                self.layoutIfNeeded()
            }

            guard animated else { return }
            UIView.animate(withDuration: 0.18, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) {
                self.panelHostView.alpha = 1
                self.dividerView.alpha = 1
            }
        } else {
            guard animated else {
                panelHostView.isHidden = true
                dividerView.isHidden = true
                panelHostView.alpha = 1
                dividerView.alpha = 1
                updateAxisModeAndApplyConstraints(force: true)
                return
            }

            UIView.animate(withDuration: 0.14, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) {
                self.panelHostView.alpha = 0
                self.dividerView.alpha = 0
            } completion: { _ in
                self.panelHostView.isHidden = true
                self.dividerView.isHidden = true
                self.panelHostView.alpha = 1
                self.dividerView.alpha = 1
                UIView.performWithoutAnimation {
                    self.updateAxisModeAndApplyConstraints(force: true)
                    self.layoutIfNeeded()
                }
            }
        }
    }

    func setPanelContentView(_ v: UIView?) {
        for sub in panelHostView.subviews { sub.removeFromSuperview() }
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

    override func layoutSubviews() {
        super.layoutSubviews()
        updateAxisModeAndApplyConstraints(force: false)
        applyPanelSizeFromRatio(animated: false)
    }

    private func rebuildConstraints() {
        NSLayoutConstraint.deactivate(verticalConstraints + horizontalConstraints + fullscreenConstraints)
        verticalConstraints.removeAll(keepingCapacity: true)
        horizontalConstraints.removeAll(keepingCapacity: true)
        fullscreenConstraints.removeAll(keepingCapacity: true)

        let safe = safeAreaLayoutGuide
        let dividerThickness: CGFloat = 10

        // Fullscreen (panel hidden): metal fills safe area.
        fullscreenConstraints = [
            metalHostView.leadingAnchor.constraint(equalTo: safe.leadingAnchor),
            metalHostView.trailingAnchor.constraint(equalTo: safe.trailingAnchor),
            metalHostView.topAnchor.constraint(equalTo: safe.topAnchor),
            metalHostView.bottomAnchor.constraint(equalTo: safe.bottomAnchor),
        ]

        // Vertical (portrait): metal top, divider, panel bottom.
        let vPanelH = panelHostView.heightAnchor.constraint(equalToConstant: 260)
        panelHeightConstraint = vPanelH
        verticalConstraints = [
            metalHostView.leadingAnchor.constraint(equalTo: safe.leadingAnchor),
            metalHostView.trailingAnchor.constraint(equalTo: safe.trailingAnchor),
            metalHostView.topAnchor.constraint(equalTo: safe.topAnchor),

            dividerView.leadingAnchor.constraint(equalTo: safe.leadingAnchor),
            dividerView.trailingAnchor.constraint(equalTo: safe.trailingAnchor),
            dividerView.topAnchor.constraint(equalTo: metalHostView.bottomAnchor),
            dividerView.heightAnchor.constraint(equalToConstant: dividerThickness),

            panelHostView.leadingAnchor.constraint(equalTo: safe.leadingAnchor),
            panelHostView.trailingAnchor.constraint(equalTo: safe.trailingAnchor),
            panelHostView.topAnchor.constraint(equalTo: dividerView.bottomAnchor),
            panelHostView.bottomAnchor.constraint(equalTo: safe.bottomAnchor),
            vPanelH,
        ]

        // Horizontal (landscape): metal left, divider, panel right.
        let hPanelW = panelHostView.widthAnchor.constraint(equalToConstant: 320)
        panelWidthConstraint = hPanelW
        horizontalConstraints = [
            metalHostView.leadingAnchor.constraint(equalTo: safe.leadingAnchor),
            metalHostView.topAnchor.constraint(equalTo: safe.topAnchor),
            metalHostView.bottomAnchor.constraint(equalTo: safe.bottomAnchor),

            dividerView.leadingAnchor.constraint(equalTo: metalHostView.trailingAnchor),
            dividerView.topAnchor.constraint(equalTo: safe.topAnchor),
            dividerView.bottomAnchor.constraint(equalTo: safe.bottomAnchor),
            dividerView.widthAnchor.constraint(equalToConstant: dividerThickness),

            panelHostView.leadingAnchor.constraint(equalTo: dividerView.trailingAnchor),
            panelHostView.trailingAnchor.constraint(equalTo: safe.trailingAnchor),
            panelHostView.topAnchor.constraint(equalTo: safe.topAnchor),
            panelHostView.bottomAnchor.constraint(equalTo: safe.bottomAnchor),
            hPanelW,
        ]
    }

    private func desiredAxisMode() -> AxisMode {
        // Use bounds (not device orientation) so it works with split-screen / resizing.
        let w = bounds.size.width
        let h = bounds.size.height
        return (w >= h) ? .horizontal : .vertical
    }

    private func updateAxisModeAndApplyConstraints(force: Bool) {
        let next = desiredAxisMode()
        if !force, next == axisMode { return }
        axisMode = next

        NSLayoutConstraint.deactivate(verticalConstraints + horizontalConstraints + fullscreenConstraints)

        if !isPanelVisible {
            NSLayoutConstraint.activate(fullscreenConstraints)
            return
        }

        switch axisMode {
        case .vertical:
            NSLayoutConstraint.activate(verticalConstraints)
        case .horizontal:
            NSLayoutConstraint.activate(horizontalConstraints)
        }
    }

    private func availableLengthForPanel() -> CGFloat {
        let safeFrame = safeAreaLayoutGuide.layoutFrame
        let dividerThickness: CGFloat = 10
        switch axisMode {
        case .vertical:
            return max(0, safeFrame.height - dividerThickness)
        case .horizontal:
            return max(0, safeFrame.width - dividerThickness)
        }
    }

    private func clampPanelLength(_ desired: CGFloat) -> CGFloat {
        let avail = availableLengthForPanel()
        let maxLen = max(minPanelSizePt, avail * maxPanelRatio)
        return min(maxLen, max(minPanelSizePt, desired))
    }

    private func applyPanelSizeFromRatio(animated: Bool) {
        guard isPanelVisible else { return }
        let avail = availableLengthForPanel()
        if avail <= 1 { return }
        let desiredLen = clampPanelLength(avail * panelRatio)

        let apply = {
            switch self.axisMode {
            case .vertical:
                self.panelHeightConstraint?.constant = desiredLen
            case .horizontal:
                self.panelWidthConstraint?.constant = desiredLen
            }
            self.layoutIfNeeded()
        }
        if animated {
            UIView.animate(withDuration: 0.18, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) {
                apply()
            }
        } else {
            apply()
        }
    }

    @objc private func onDividerPan(_ g: UIPanGestureRecognizer) {
        guard isPanelVisible else { return }
        let t = g.translation(in: self)
        g.setTranslation(.zero, in: self)

        let avail = availableLengthForPanel()
        guard avail > 1 else { return }

        switch axisMode {
        case .horizontal:
            let cur = panelWidthConstraint?.constant ?? (avail * panelRatio)
            let next = clampPanelLength(cur - t.x) // drag left => panel bigger
            panelWidthConstraint?.constant = next
            panelRatio = max(0.05, min(0.95, next / avail))
        case .vertical:
            let cur = panelHeightConstraint?.constant ?? (avail * panelRatio)
            let next = clampPanelLength(cur - t.y) // drag up => panel bigger
            panelHeightConstraint?.constant = next
            panelRatio = max(0.05, min(0.95, next / avail))
        }

        if g.state == .began || g.state == .changed {
            setNeedsLayout()
            layoutIfNeeded()
        }
    }
}

#endif

