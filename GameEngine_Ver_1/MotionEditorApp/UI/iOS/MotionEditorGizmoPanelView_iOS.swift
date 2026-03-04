#if os(iOS) || os(visionOS)
import UIKit

final class MotionEditorGizmoPanelView_iOS: UIView {
    private let tools: MotionEditorToolState

    private let selectedLabel = UILabel()
    private let pickingControl = UISegmentedControl(items: ["A1", "B", "C"])
    private let facingControl = UISegmentedControl(items: ["Local", "Screen"])
    private let skeletonStyleControl = UISegmentedControl(items: ["Legacy", "White"])
    private let fixedSizeSwitch = UISwitch()
    private let fixedSizeLabel = UILabel()
    private let fixedSizeSlider = UISlider()
    private let sliderX = UISlider()
    private let sliderY = UISlider()
    private let sliderZ = UISlider()

    // Pose UI (Scheme D)
    private let poseTitle = UILabel()
    private let poseNameField = UITextField()
    private let posePicker = UISegmentedControl(items: [])
    private let poseStatusLabel = UILabel()
    private let poseSaveButton = UIButton(type: .system)
    private let poseRefreshButton = UIButton(type: .system)
    private let poseLoadButton = UIButton(type: .system)
    private let poseDeleteButton = UIButton(type: .system)

    init(tools: MotionEditorToolState) {
        self.tools = tools
        super.init(frame: .zero)
        buildUI()

        tools.onSelectedJointChanged = { [weak self] idx in
            self?.selectedLabel.text = "Selected: " + (idx.map(String.init) ?? "-")
        }
        selectedLabel.text = "Selected: " + (tools.getSelectedJointIndex().map(String.init) ?? "-")

        tools.onBonePickingStrategyChanged = { [weak self] s in
            self?.setPickingSelection(s, animated: false)
        }
        setPickingSelection(tools.getBonePickingStrategy(), animated: false)

        tools.onGizmoFacingModeChanged = { [weak self] m in
            self?.setFacingSelection(m, animated: false)
        }
        setFacingSelection(tools.getGizmoFacingMode(), animated: false)

        tools.onGizmoFixedSizeEnabledChanged = { [weak self] on in
            self?.setFixedSizeEnabled(on, animated: false)
        }
        setFixedSizeEnabled(tools.getGizmoFixedSizeEnabled(), animated: false)

        tools.onGizmoFixedDiameterPxChanged = { [weak self] px in
            self?.setFixedDiameterPx(px, animated: false)
        }
        setFixedDiameterPx(tools.getGizmoFixedDiameterPx(), animated: false)

        tools.onSkeletonStyleModeChanged = { [weak self] m in
            self?.setSkeletonStyleSelection(m, animated: false)
        }
        setSkeletonStyleSelection(tools.getSkeletonStyleMode(), animated: false)

        tools.onPoseListChanged = { [weak self] items in
            self?.applyPoseList(items)
        }
        tools.onSelectedPoseChanged = { [weak self] id in
            self?.applySelectedPoseId(id)
        }
        tools.onPoseStatusMessageChanged = { [weak self] msg in
            self?.poseStatusLabel.text = msg
        }
        applyPoseList(tools.getPoseList())
        applySelectedPoseId(tools.getSelectedPoseId())
        poseStatusLabel.text = tools.getPoseStatusMessage()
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
        let blur = UIVisualEffectView(effect: UIBlurEffect(style: .systemMaterial))
        blur.translatesAutoresizingMaskIntoConstraints = false
        blur.layer.cornerRadius = 12
        blur.clipsToBounds = true
        addSubview(blur)

        NSLayoutConstraint.activate([
            blur.leadingAnchor.constraint(equalTo: leadingAnchor),
            blur.trailingAnchor.constraint(equalTo: trailingAnchor),
            blur.topAnchor.constraint(equalTo: topAnchor),
            blur.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])

        let title = UILabel()
        title.text = "Gizmo"
        title.font = .systemFont(ofSize: 13, weight: .semibold)

        selectedLabel.font = .systemFont(ofSize: 12, weight: .regular)

        pickingControl.selectedSegmentIndex = 0
        pickingControl.addTarget(self, action: #selector(onPickingChanged(_:)), for: .valueChanged)
        pickingControl.setEnabled(false, forSegmentAt: 1) // B reserved
        pickingControl.setEnabled(false, forSegmentAt: 2) // C reserved

        facingControl.selectedSegmentIndex = 1 // Screen
        facingControl.addTarget(self, action: #selector(onFacingChanged(_:)), for: .valueChanged)

        skeletonStyleControl.selectedSegmentIndex = 0
        skeletonStyleControl.addTarget(self, action: #selector(onSkeletonStyleChanged(_:)), for: .valueChanged)

        fixedSizeLabel.text = "Fixed Size"
        fixedSizeLabel.font = .systemFont(ofSize: 12, weight: .medium)
        fixedSizeLabel.textColor = .secondaryLabel

        fixedSizeSwitch.isOn = false
        fixedSizeSwitch.addTarget(self, action: #selector(onFixedSizeSwitchChanged(_:)), for: .valueChanged)

        fixedSizeSlider.minimumValue = 80
        fixedSizeSlider.maximumValue = 320
        fixedSizeSlider.value = 160
        fixedSizeSlider.isContinuous = true
        fixedSizeSlider.addTarget(self, action: #selector(onFixedSizeSliderChanged(_:)), for: .valueChanged)

        let fixedRow = UIStackView(arrangedSubviews: [fixedSizeLabel, fixedSizeSwitch])
        fixedRow.axis = .horizontal
        fixedRow.alignment = .center
        fixedRow.distribution = .equalSpacing

        // Pose UI
        poseTitle.text = "Pose"
        poseTitle.font = .systemFont(ofSize: 13, weight: .semibold)

        poseNameField.placeholder = "Pose name (optional)"
        poseNameField.borderStyle = .roundedRect
        poseNameField.autocorrectionType = .no
        poseNameField.autocapitalizationType = .none
        poseNameField.clearButtonMode = .whileEditing

        posePicker.addTarget(self, action: #selector(onPosePickerChanged(_:)), for: .valueChanged)
        posePicker.selectedSegmentIndex = UISegmentedControl.noSegment

        poseStatusLabel.font = .systemFont(ofSize: 11, weight: .regular)
        poseStatusLabel.textColor = .secondaryLabel
        poseStatusLabel.numberOfLines = 2
        poseStatusLabel.text = ""

        poseSaveButton.setTitle("Save", for: .normal)
        poseSaveButton.addTarget(self, action: #selector(onPoseSaveTapped), for: .touchUpInside)

        poseRefreshButton.setTitle("Refresh", for: .normal)
        poseRefreshButton.addTarget(self, action: #selector(onPoseRefreshTapped), for: .touchUpInside)

        poseLoadButton.setTitle("Load", for: .normal)
        poseLoadButton.addTarget(self, action: #selector(onPoseLoadTapped), for: .touchUpInside)

        poseDeleteButton.setTitle("Delete", for: .normal)
        poseDeleteButton.addTarget(self, action: #selector(onPoseDeleteTapped), for: .touchUpInside)

        let poseBtnRow = UIStackView(arrangedSubviews: [poseSaveButton, poseRefreshButton, poseLoadButton, poseDeleteButton])
        poseBtnRow.axis = .horizontal
        poseBtnRow.alignment = .center
        poseBtnRow.distribution = .fillEqually
        poseBtnRow.spacing = 8

        let stack = UIStackView(arrangedSubviews: [
            title,
            selectedLabel,
            pickingControl,
            facingControl,
            skeletonStyleControl,
            fixedRow,
            fixedSizeSlider,
            makeAxisRow(axis: .x, label: "X (deg)", color: .systemRed, slider: sliderX),
            makeAxisRow(axis: .y, label: "Y (deg)", color: .systemGreen, slider: sliderY),
            makeAxisRow(axis: .z, label: "Z (deg)", color: .systemBlue, slider: sliderZ),
            poseTitle,
            poseNameField,
            posePicker,
            poseBtnRow,
            poseStatusLabel,
        ])
        stack.axis = .vertical
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        blur.contentView.addSubview(stack)

        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: blur.contentView.leadingAnchor, constant: 12),
            stack.trailingAnchor.constraint(equalTo: blur.contentView.trailingAnchor, constant: -12),
            stack.topAnchor.constraint(equalTo: blur.contentView.topAnchor, constant: 12),
            stack.bottomAnchor.constraint(equalTo: blur.contentView.bottomAnchor, constant: -12),
        ])
    }

    private func makeAxisRow(axis: MotionEditorGizmoAxis, label: String, color: UIColor, slider: UISlider) -> UIView {
        let l = UILabel()
        l.text = label
        l.font = .systemFont(ofSize: 12, weight: .medium)
        l.textColor = color

        slider.minimumValue = -180
        slider.maximumValue = 180
        slider.value = 0
        slider.isContinuous = true
        slider.tintColor = color

        slider.addTarget(self, action: #selector(onTouchDown(_:)), for: .touchDown)
        slider.addTarget(self, action: #selector(onValueChanged(_:)), for: .valueChanged)
        slider.addTarget(self, action: #selector(onTouchEnded(_:)), for: .touchUpInside)
        slider.addTarget(self, action: #selector(onTouchEnded(_:)), for: .touchUpOutside)
        slider.addTarget(self, action: #selector(onTouchCancelled(_:)), for: .touchCancel)

        slider.accessibilityIdentifier = axis.rawValue

        let row = UIStackView(arrangedSubviews: [l, slider])
        row.axis = .vertical
        row.spacing = 4
        return row
    }

    private func setPickingSelection(_ s: MotionEditorBonePickingStrategy, animated: Bool) {
        let idx: Int = {
            switch s {
            case .rayCappedCylinderA1: return 0
            case .triangleMeshReserved: return 1
            case .gpuPickReserved: return 2
            }
        }()
        pickingControl.selectedSegmentIndex = idx
        _ = animated
    }

    @objc private func onPickingChanged(_ sender: UISegmentedControl) {
        let s: MotionEditorBonePickingStrategy = {
            switch sender.selectedSegmentIndex {
            case 1: return .triangleMeshReserved
            case 2: return .gpuPickReserved
            default: return .rayCappedCylinderA1
            }
        }()
        // B/C are reserved and currently disabled, but keep the mapping safe.
        tools.setBonePickingStrategy(s)
    }

    private func setFacingSelection(_ m: RenderGizmoFacingMode, animated: Bool) {
        let idx: Int = {
            switch m {
            case .local: return 0
            case .screen: return 1
            }
        }()
        facingControl.selectedSegmentIndex = idx
        _ = animated
    }

    @objc private func onFacingChanged(_ sender: UISegmentedControl) {
        let m: RenderGizmoFacingMode = (sender.selectedSegmentIndex == 0) ? .local : .screen
        tools.setGizmoFacingMode(m)
    }

    private func setFixedSizeEnabled(_ on: Bool, animated: Bool) {
        fixedSizeSwitch.setOn(on, animated: animated)
        fixedSizeSlider.isEnabled = on
        fixedSizeLabel.textColor = on ? .label : .secondaryLabel
    }

    @objc private func onFixedSizeSwitchChanged(_ sender: UISwitch) {
        tools.setGizmoFixedSizeEnabled(sender.isOn)
    }

    private func setFixedDiameterPx(_ px: Float, animated: Bool) {
        let v = max(fixedSizeSlider.minimumValue, min(fixedSizeSlider.maximumValue, px))
        fixedSizeSlider.setValue(v, animated: animated)
        fixedSizeLabel.text = String(format: "Fixed Size (Ø %.0f px)", v)
    }

    @objc private func onFixedSizeSliderChanged(_ sender: UISlider) {
        tools.setGizmoFixedDiameterPx(sender.value)
    }

    private func setSkeletonStyleSelection(_ m: MotionEditorToolState.SkeletonStyleMode, animated: Bool) {
        let idx: Int = {
            switch m {
            case .legacyGreenRods: return 0
            case .whiteRodsWithSpheres: return 1
            }
        }()
        skeletonStyleControl.selectedSegmentIndex = idx
        _ = animated
    }

    @objc private func onSkeletonStyleChanged(_ sender: UISegmentedControl) {
        let m: MotionEditorToolState.SkeletonStyleMode = (sender.selectedSegmentIndex == 1) ? .whiteRodsWithSpheres : .legacyGreenRods
        tools.setSkeletonStyleMode(m)
    }

    // MARK: - Pose UI

    private func applyPoseList(_ items: [MotionEditorToolState.PoseMenuItem]) {
        posePicker.removeAllSegments()
        let maxItems = min(items.count, 4)
        for i in 0..<maxItems {
            posePicker.insertSegment(withTitle: items[i].title, at: i, animated: false)
        }
        posePicker.isEnabled = (maxItems > 0)
        if maxItems == 0 {
            posePicker.selectedSegmentIndex = UISegmentedControl.noSegment
        }
    }

    private func applySelectedPoseId(_ id: String?) {
        let items = tools.getPoseList()
        let maxItems = min(items.count, 4)
        guard maxItems > 0, let id else {
            posePicker.selectedSegmentIndex = UISegmentedControl.noSegment
            return
        }
        if let idx = items.prefix(maxItems).firstIndex(where: { $0.id == id }) {
            posePicker.selectedSegmentIndex = idx
        } else {
            posePicker.selectedSegmentIndex = 0
        }
    }

    private func selectedPoseIdFromUI() -> String? {
        let items = tools.getPoseList()
        let idx = posePicker.selectedSegmentIndex
        if idx < 0 { return nil }
        let maxItems = min(items.count, 4)
        if idx >= maxItems { return nil }
        return items[idx].id
    }

    @objc private func onPosePickerChanged(_ sender: UISegmentedControl) {
        _ = sender
        tools.setSelectedPoseId(selectedPoseIdFromUI())
    }

    @objc private func onPoseSaveTapped() {
        let name = poseNameField.text ?? ""
        tools.enqueue(.poseSave(name: name))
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

    private func axisForSlider(_ s: UISlider) -> MotionEditorGizmoAxis? {
        guard let id = s.accessibilityIdentifier else { return nil }
        return MotionEditorGizmoAxis(rawValue: id)
    }

    @objc private func onTouchDown(_ sender: UISlider) {
        guard let axis = axisForSlider(sender) else { return }
        sender.setValue(0, animated: false)
        tools.enqueue(.gizmoSliderBegan(axis: axis))
    }

    @objc private func onValueChanged(_ sender: UISlider) {
        guard let axis = axisForSlider(sender) else { return }
        tools.enqueue(.gizmoSliderChanged(axis: axis, valueDeg: sender.value))
    }

    @objc private func onTouchEnded(_ sender: UISlider) {
        guard let axis = axisForSlider(sender) else { return }
        tools.enqueue(.gizmoSliderEnded(axis: axis))
        sender.setValue(0, animated: false)
    }

    @objc private func onTouchCancelled(_ sender: UISlider) {
        guard let axis = axisForSlider(sender) else { return }
        tools.enqueue(.gizmoSliderEnded(axis: axis))
        sender.setValue(0, animated: false)
    }
}

#endif

