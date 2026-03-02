#if os(macOS)
import AppKit

final class MotionEditorGizmoPanelView_macOS: NSView {
    private let tools: MotionEditorToolState

    private let selectedLabel = NSTextField(labelWithString: "")

    private let sliderX = TrackingSlider()
    private let sliderY = TrackingSlider()
    private let sliderZ = TrackingSlider()

    init(tools: MotionEditorToolState) {
        self.tools = tools
        super.init(frame: .zero)
        wantsLayer = true
        buildUI()

        tools.onSelectedJointChanged = { [weak self] idx in
            self?.selectedLabel.stringValue = "Selected: " + (idx.map(String.init) ?? "-")
        }
        selectedLabel.stringValue = "Selected: " + (tools.getSelectedJointIndex().map(String.init) ?? "-")
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        if tools.onSelectedJointChanged != nil {
            tools.onSelectedJointChanged = nil
        }
    }

    private func buildUI() {
        let effect = NSVisualEffectView()
        effect.material = .hudWindow
        effect.blendingMode = .withinWindow
        effect.state = .active
        effect.wantsLayer = true
        effect.layer?.cornerRadius = 12
        effect.translatesAutoresizingMaskIntoConstraints = false
        addSubview(effect)

        NSLayoutConstraint.activate([
            effect.leadingAnchor.constraint(equalTo: leadingAnchor),
            effect.trailingAnchor.constraint(equalTo: trailingAnchor),
            effect.topAnchor.constraint(equalTo: topAnchor),
            effect.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])

        let title = NSTextField(labelWithString: "Gizmo")
        title.font = NSFont.systemFont(ofSize: 12, weight: .semibold)

        selectedLabel.font = NSFont.systemFont(ofSize: 11, weight: .regular)

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        effect.addSubview(stack)

        stack.addArrangedSubview(title)
        stack.addArrangedSubview(selectedLabel)
        stack.addArrangedSubview(makeAxisRow(axis: .x, label: "X (deg)", color: .systemRed, slider: sliderX))
        stack.addArrangedSubview(makeAxisRow(axis: .y, label: "Y (deg)", color: .systemGreen, slider: sliderY))
        stack.addArrangedSubview(makeAxisRow(axis: .z, label: "Z (deg)", color: .systemBlue, slider: sliderZ))

        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: effect.leadingAnchor, constant: 12),
            stack.trailingAnchor.constraint(equalTo: effect.trailingAnchor, constant: -12),
            stack.topAnchor.constraint(equalTo: effect.topAnchor, constant: 12),
            stack.bottomAnchor.constraint(equalTo: effect.bottomAnchor, constant: -12),
        ])
    }

    private func makeAxisRow(axis: MotionEditorGizmoAxis, label: String, color: NSColor, slider: TrackingSlider) -> NSView {
        let l = NSTextField(labelWithString: label)
        l.font = NSFont.systemFont(ofSize: 11, weight: .medium)
        l.textColor = color

        slider.minValue = -180
        slider.maxValue = 180
        slider.doubleValue = 0
        slider.isContinuous = true
        slider.controlSize = .small
        slider.sliderType = .linear
        slider.axis = axis
        slider.target = self
        slider.action = #selector(onSliderChanged(_:))

        slider.onTrackingBegan = { [weak self] axis in
            self?.tools.enqueue(.gizmoSliderBegan(axis: axis))
        }
        slider.onTrackingEnded = { [weak self] axis in
            self?.tools.enqueue(.gizmoSliderEnded(axis: axis))
            slider.doubleValue = 0
        }

        let row = NSStackView(views: [l, slider])
        row.orientation = .vertical
        row.alignment = .leading
        row.spacing = 4
        return row
    }

    @objc private func onSliderChanged(_ sender: TrackingSlider) {
        guard let axis = sender.axis else { return }
        tools.enqueue(.gizmoSliderChanged(axis: axis, valueDeg: Float(sender.doubleValue)))
    }
}

private final class TrackingSlider: NSSlider {
    var axis: MotionEditorGizmoAxis?
    var onTrackingBegan: ((MotionEditorGizmoAxis) -> Void)?
    var onTrackingEnded: ((MotionEditorGizmoAxis) -> Void)?

    override func mouseDown(with event: NSEvent) {
        if let axis { onTrackingBegan?(axis) }
        super.mouseDown(with: event)
        if let axis { onTrackingEnded?(axis) }
    }
}

#endif

