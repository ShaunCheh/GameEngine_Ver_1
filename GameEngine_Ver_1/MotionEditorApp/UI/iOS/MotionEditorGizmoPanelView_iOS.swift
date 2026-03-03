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

