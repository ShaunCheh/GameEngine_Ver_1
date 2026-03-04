#if os(macOS)
import AppKit

final class MotionEditorGizmoPanelView_macOS: NSView {
    private let tools: MotionEditorToolState

    private let selectedLabel = NSTextField(labelWithString: "")
    private let pickingControl = NSSegmentedControl(labels: ["A1", "B", "C"], trackingMode: .selectOne, target: nil, action: nil)
    private let facingControl = NSSegmentedControl(labels: ["Local", "Screen"], trackingMode: .selectOne, target: nil, action: nil)
    private let skeletonStyleControl = NSSegmentedControl(labels: ["Legacy", "White"], trackingMode: .selectOne, target: nil, action: nil)
    private let fixedSizeCheck = NSButton(checkboxWithTitle: "Fixed Size", target: nil, action: nil)
    private let fixedSizeLabel = NSTextField(labelWithString: "")
    private let fixedSizeSlider = NSSlider(value: 160, minValue: 80, maxValue: 320, target: nil, action: nil)

    private let sliderX = TrackingSlider()
    private let sliderY = TrackingSlider()
    private let sliderZ = TrackingSlider()

    // Pose UI (Scheme D)
    private let poseTitle = NSTextField(labelWithString: "Pose")
    private let poseNameField = NSTextField(string: "")
    private let posePopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let poseStatusLabel = NSTextField(labelWithString: "")
    private let poseSaveButton = NSButton(title: "Save", target: nil, action: nil)
    private let poseRefreshButton = NSButton(title: "Refresh", target: nil, action: nil)
    private let poseLoadButton = NSButton(title: "Load", target: nil, action: nil)
    private let poseDeleteButton = NSButton(title: "Delete", target: nil, action: nil)

    init(tools: MotionEditorToolState) {
        self.tools = tools
        super.init(frame: .zero)
        wantsLayer = true
        buildUI()

        tools.onSelectedJointChanged = { [weak self] idx in
            self?.selectedLabel.stringValue = "Selected: " + (idx.map(String.init) ?? "-")
        }
        selectedLabel.stringValue = "Selected: " + (tools.getSelectedJointIndex().map(String.init) ?? "-")

        tools.onBonePickingStrategyChanged = { [weak self] s in
            self?.setPickingSelection(s)
        }
        setPickingSelection(tools.getBonePickingStrategy())

        tools.onGizmoFacingModeChanged = { [weak self] m in
            self?.setFacingSelection(m)
        }
        setFacingSelection(tools.getGizmoFacingMode())

        tools.onGizmoFixedSizeEnabledChanged = { [weak self] on in
            self?.setFixedSizeEnabled(on)
        }
        setFixedSizeEnabled(tools.getGizmoFixedSizeEnabled())

        tools.onGizmoFixedDiameterPxChanged = { [weak self] px in
            self?.setFixedDiameterPx(px)
        }
        setFixedDiameterPx(tools.getGizmoFixedDiameterPx())

        tools.onSkeletonStyleModeChanged = { [weak self] m in
            self?.setSkeletonStyleSelection(m)
        }
        setSkeletonStyleSelection(tools.getSkeletonStyleMode())

        tools.onPoseListChanged = { [weak self] items in
            self?.applyPoseList(items)
        }
        tools.onSelectedPoseChanged = { [weak self] id in
            self?.applySelectedPoseId(id)
        }
        tools.onPoseStatusMessageChanged = { [weak self] msg in
            self?.poseStatusLabel.stringValue = msg
        }
        applyPoseList(tools.getPoseList())
        applySelectedPoseId(tools.getSelectedPoseId())
        poseStatusLabel.stringValue = tools.getPoseStatusMessage()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        if tools.onSelectedJointChanged != nil {
            tools.onSelectedJointChanged = nil
        }
        if tools.onBonePickingStrategyChanged != nil {
            tools.onBonePickingStrategyChanged = nil
        }
        if tools.onGizmoFacingModeChanged != nil {
            tools.onGizmoFacingModeChanged = nil
        }
        if tools.onGizmoFixedSizeEnabledChanged != nil {
            tools.onGizmoFixedSizeEnabledChanged = nil
        }
        if tools.onGizmoFixedDiameterPxChanged != nil {
            tools.onGizmoFixedDiameterPxChanged = nil
        }
        if tools.onSkeletonStyleModeChanged != nil {
            tools.onSkeletonStyleModeChanged = nil
        }
        if tools.onPoseListChanged != nil {
            tools.onPoseListChanged = nil
        }
        if tools.onSelectedPoseChanged != nil {
            tools.onSelectedPoseChanged = nil
        }
        if tools.onPoseStatusMessageChanged != nil {
            tools.onPoseStatusMessageChanged = nil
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

        pickingControl.target = self
        pickingControl.action = #selector(onPickingChanged(_:))
        pickingControl.selectedSegment = 0
        pickingControl.setEnabled(false, forSegment: 1) // B reserved
        pickingControl.setEnabled(false, forSegment: 2) // C reserved

        facingControl.target = self
        facingControl.action = #selector(onFacingChanged(_:))
        facingControl.selectedSegment = 1 // Screen

        skeletonStyleControl.target = self
        skeletonStyleControl.action = #selector(onSkeletonStyleChanged(_:))
        skeletonStyleControl.selectedSegment = 0

        fixedSizeCheck.target = self
        fixedSizeCheck.action = #selector(onFixedSizeCheckChanged(_:))
        fixedSizeCheck.state = .off

        fixedSizeLabel.font = NSFont.systemFont(ofSize: 11, weight: .regular)
        fixedSizeLabel.textColor = .secondaryLabelColor
        fixedSizeLabel.stringValue = "Diameter: 160 px"

        fixedSizeSlider.target = self
        fixedSizeSlider.action = #selector(onFixedSizeSliderChanged(_:))
        fixedSizeSlider.isContinuous = true
        fixedSizeSlider.controlSize = .small
        fixedSizeSlider.setContentHuggingPriority(.defaultLow, for: .horizontal)
        fixedSizeSlider.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let stack = NSStackView()
        stack.orientation = .vertical
        // NSStackView.alignment is NSLayoutConstraint.Attribute (no `.fill`).
        // We keep `.leading` and force arranged subviews to match stack width via constraints.
        stack.alignment = .leading
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        effect.addSubview(stack)

        stack.addArrangedSubview(title)
        stack.addArrangedSubview(selectedLabel)
        stack.addArrangedSubview(pickingControl)
        stack.addArrangedSubview(facingControl)
        stack.addArrangedSubview(skeletonStyleControl)
        stack.addArrangedSubview(fixedSizeCheck)
        stack.addArrangedSubview(fixedSizeLabel)
        stack.addArrangedSubview(fixedSizeSlider)
        let rowX = makeAxisRow(axis: .x, label: "X (deg)", color: .systemRed, slider: sliderX)
        let rowY = makeAxisRow(axis: .y, label: "Y (deg)", color: .systemGreen, slider: sliderY)
        let rowZ = makeAxisRow(axis: .z, label: "Z (deg)", color: .systemBlue, slider: sliderZ)
        stack.addArrangedSubview(rowX)
        stack.addArrangedSubview(rowY)
        stack.addArrangedSubview(rowZ)

        // Pose UI
        poseTitle.font = NSFont.systemFont(ofSize: 12, weight: .semibold)
        poseNameField.placeholderString = "Pose name (optional)"
        poseNameField.font = NSFont.systemFont(ofSize: 11, weight: .regular)
        posePopup.target = self
        posePopup.action = #selector(onPosePopupChanged(_:))

        poseStatusLabel.font = NSFont.systemFont(ofSize: 11, weight: .regular)
        poseStatusLabel.textColor = .secondaryLabelColor
        poseStatusLabel.maximumNumberOfLines = 2
        poseStatusLabel.lineBreakMode = .byTruncatingTail

        poseSaveButton.bezelStyle = .rounded
        poseRefreshButton.bezelStyle = .rounded
        poseLoadButton.bezelStyle = .rounded
        poseDeleteButton.bezelStyle = .rounded

        poseSaveButton.target = self
        poseSaveButton.action = #selector(onPoseSaveTapped)
        poseRefreshButton.target = self
        poseRefreshButton.action = #selector(onPoseRefreshTapped)
        poseLoadButton.target = self
        poseLoadButton.action = #selector(onPoseLoadTapped)
        poseDeleteButton.target = self
        poseDeleteButton.action = #selector(onPoseDeleteTapped)

        let poseBtnRow = NSStackView(views: [poseSaveButton, poseRefreshButton, poseLoadButton, poseDeleteButton])
        poseBtnRow.orientation = .horizontal
        poseBtnRow.alignment = .centerY
        poseBtnRow.distribution = .fillEqually
        poseBtnRow.spacing = 8

        stack.addArrangedSubview(poseTitle)
        stack.addArrangedSubview(poseNameField)
        stack.addArrangedSubview(posePopup)
        stack.addArrangedSubview(poseBtnRow)
        stack.addArrangedSubview(poseStatusLabel)

        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: effect.leadingAnchor, constant: 12),
            stack.trailingAnchor.constraint(equalTo: effect.trailingAnchor, constant: -12),
            stack.topAnchor.constraint(equalTo: effect.topAnchor, constant: 12),
            stack.bottomAnchor.constraint(equalTo: effect.bottomAnchor, constant: -12),
        ])

        // Force arranged subviews to fill available width (so NSSlider stretches).
        for v in stack.arrangedSubviews {
            v.translatesAutoresizingMaskIntoConstraints = false
            v.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
    }

    private func makeAxisRow(axis: MotionEditorGizmoAxis, label: String, color: NSColor, slider: TrackingSlider) -> NSView {
        let l = NSTextField(labelWithString: label)
        l.font = NSFont.systemFont(ofSize: 11, weight: .medium)
        l.textColor = color
        l.setContentHuggingPriority(.required, for: .horizontal)
        l.setContentCompressionResistancePriority(.required, for: .horizontal)

        slider.minValue = -180
        slider.maxValue = 180
        slider.doubleValue = 0
        slider.isContinuous = true
        slider.controlSize = .small
        slider.sliderType = .linear
        slider.axis = axis
        slider.target = self
        slider.action = #selector(onSliderChanged(_:))
        slider.setContentHuggingPriority(.defaultLow, for: .horizontal)
        slider.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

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

        // Stretch slider to row width (row itself is constrained to stack width).
        slider.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            slider.leadingAnchor.constraint(equalTo: row.leadingAnchor),
            slider.trailingAnchor.constraint(equalTo: row.trailingAnchor),
        ])
        return row
    }

    @objc private func onSliderChanged(_ sender: TrackingSlider) {
        guard let axis = sender.axis else { return }
        tools.enqueue(.gizmoSliderChanged(axis: axis, valueDeg: Float(sender.doubleValue)))
    }

    private func setPickingSelection(_ s: MotionEditorBonePickingStrategy) {
        let idx: Int = {
            switch s {
            case .rayCappedCylinderA1: return 0
            case .triangleMeshReserved: return 1
            case .gpuPickReserved: return 2
            }
        }()
        pickingControl.selectedSegment = idx
    }

    @objc private func onPickingChanged(_ sender: NSSegmentedControl) {
        let s: MotionEditorBonePickingStrategy = {
            switch sender.selectedSegment {
            case 1: return .triangleMeshReserved
            case 2: return .gpuPickReserved
            default: return .rayCappedCylinderA1
            }
        }()
        tools.setBonePickingStrategy(s)
    }

    private func setFacingSelection(_ m: RenderGizmoFacingMode) {
        let idx: Int = {
            switch m {
            case .local: return 0
            case .screen: return 1
            }
        }()
        facingControl.selectedSegment = idx
    }

    @objc private func onFacingChanged(_ sender: NSSegmentedControl) {
        let m: RenderGizmoFacingMode = (sender.selectedSegment == 0) ? .local : .screen
        tools.setGizmoFacingMode(m)
    }

    private func setFixedSizeEnabled(_ on: Bool) {
        fixedSizeCheck.state = on ? .on : .off
        fixedSizeSlider.isEnabled = on
        fixedSizeLabel.textColor = on ? .labelColor : .secondaryLabelColor
    }

    @objc private func onFixedSizeCheckChanged(_ sender: NSButton) {
        tools.setGizmoFixedSizeEnabled(sender.state == .on)
    }

    private func setFixedDiameterPx(_ px: Float) {
        let clamped = min(Float(fixedSizeSlider.maxValue), max(Float(fixedSizeSlider.minValue), px))
        fixedSizeSlider.doubleValue = Double(clamped)
        fixedSizeLabel.stringValue = String(format: "Fixed Size (Ø %.0f px)", clamped)
    }

    @objc private func onFixedSizeSliderChanged(_ sender: NSSlider) {
        tools.setGizmoFixedDiameterPx(Float(sender.doubleValue))
    }

    // MARK: - Pose UI

    private func applyPoseList(_ items: [MotionEditorToolState.PoseMenuItem]) {
        posePopup.removeAllItems()
        for it in items {
            posePopup.addItem(withTitle: it.title)
        }
        posePopup.isEnabled = !items.isEmpty
    }

    private func applySelectedPoseId(_ id: String?) {
        let items = tools.getPoseList()
        guard let id, let idx = items.firstIndex(where: { $0.id == id }) else {
            if !items.isEmpty {
                posePopup.selectItem(at: 0)
            }
            return
        }
        posePopup.selectItem(at: idx)
    }

    private func selectedPoseIdFromUI() -> String? {
        let idx = posePopup.indexOfSelectedItem
        if idx < 0 { return nil }
        let items = tools.getPoseList()
        if idx >= items.count { return nil }
        return items[idx].id
    }

    @objc private func onPosePopupChanged(_ sender: NSPopUpButton) {
        _ = sender
        tools.setSelectedPoseId(selectedPoseIdFromUI())
    }

    @objc private func onPoseSaveTapped() {
        tools.enqueue(.poseSave(name: poseNameField.stringValue))
    }

    @objc private func onPoseRefreshTapped() {
        tools.enqueue(.poseRefreshList)
    }

    @objc private func onPoseLoadTapped() {
        if let id = selectedPoseIdFromUI() {
            tools.enqueue(.poseLoad(id: id))
        }
    }

    @objc private func onPoseDeleteTapped() {
        if let id = selectedPoseIdFromUI() {
            tools.enqueue(.poseDelete(id: id))
        }
    }

    private func setSkeletonStyleSelection(_ m: MotionEditorToolState.SkeletonStyleMode) {
        let idx: Int = {
            switch m {
            case .legacyGreenRods: return 0
            case .whiteRodsWithSpheres: return 1
            }
        }()
        skeletonStyleControl.selectedSegment = idx
    }

    @objc private func onSkeletonStyleChanged(_ sender: NSSegmentedControl) {
        let m: MotionEditorToolState.SkeletonStyleMode = (sender.selectedSegment == 1) ? .whiteRodsWithSpheres : .legacyGreenRods
        tools.setSkeletonStyleMode(m)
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

