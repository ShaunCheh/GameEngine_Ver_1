#if os(macOS)
import AppKit

final class MotionEditorFbxImportPanelView_macOS: MotionEditorSearchablePreviewPanelBase_macOS {
    private let scaleLabel = NSTextField(labelWithString: "")
    private var lastScaleCommitTs: CFAbsoluteTime = 0

    private let skinnedCheck = NSButton(checkboxWithTitle: "Skinned Preview", target: nil, action: nil)
    private let skeletonEditableCheck = NSButton(checkboxWithTitle: "Skeleton Editable", target: nil, action: nil)
    private let testPoseCheck = NSButton(checkboxWithTitle: "Test Pose (auto rotate)", target: nil, action: nil)

    private final class FbxScaleSlider: NSSlider {
        var onMouseUp: (() -> Void)?
        override func mouseUp(with event: NSEvent) {
            super.mouseUp(with: event)
            onMouseUp?()
        }
    }

    private let scaleSlider = FbxScaleSlider(value: 0.0, minValue: 0.0, maxValue: 1.0, target: nil, action: nil)

    init(tools: MotionEditorToolState, layoutState: MotionEditorLayoutState) {
        super.init(tools: tools, layoutState: layoutState, previewSource: .fbx)
        configureControls()
        installCommonUI(
            title: "FBX Import",
            actionButtonPrefixViews: [
                makeActionButton(title: "Run (2A.fbx)", action: #selector(onRunClicked))
            ],
            contentViewsBeforeStatus: [
                makeScaleRow(),
                makeToggleStack(),
                makeDisplayHintLabel(),
            ]
        )
        bindFbxSpecificObservers()
        setScaleUI(scale: tools.getFbxPreviewScale(), setSlider: true)
        setSkinnedUI(on: tools.getFbxPreviewSkinnedEnabled())
        setSkeletonEditableUI(on: tools.getFbxPreviewSkeletonEditableEnabled())
        setTestPoseUI(on: tools.getFbxPreviewAutoTestPoseEnabled())
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        if tools.onFbxPreviewScaleChanged != nil {
            tools.onFbxPreviewScaleChanged = nil
        }
        if tools.onFbxPreviewSkinnedEnabledChanged != nil {
            tools.onFbxPreviewSkinnedEnabledChanged = nil
        }
        if tools.onFbxPreviewSkeletonEditableEnabledChanged != nil {
            tools.onFbxPreviewSkeletonEditableEnabledChanged = nil
        }
        if tools.onFbxPreviewAutoTestPoseEnabledChanged != nil {
            tools.onFbxPreviewAutoTestPoseEnabledChanged = nil
        }
    }

    private func configureControls() {
        scaleLabel.stringValue = "Scale: 1.00x"
        scaleLabel.font = NSFont.systemFont(ofSize: 11, weight: .semibold)

        scaleSlider.isContinuous = true
        scaleSlider.target = self
        scaleSlider.action = #selector(onScaleChanged)
        scaleSlider.onMouseUp = { [weak self] in
            self?.commitScale(force: true)
        }

        skinnedCheck.target = self
        skinnedCheck.action = #selector(onSkinnedToggled)
        skeletonEditableCheck.target = self
        skeletonEditableCheck.action = #selector(onSkeletonEditableToggled)
        testPoseCheck.target = self
        testPoseCheck.action = #selector(onTestPoseToggled)
    }

    private func bindFbxSpecificObservers() {
        tools.onFbxPreviewScaleChanged = { [weak self] scale in
            DispatchQueue.main.async {
                self?.setScaleUI(scale: scale, setSlider: true)
            }
        }
        tools.onFbxPreviewSkinnedEnabledChanged = { [weak self] on in
            DispatchQueue.main.async {
                self?.setSkinnedUI(on: on)
            }
        }
        tools.onFbxPreviewSkeletonEditableEnabledChanged = { [weak self] on in
            DispatchQueue.main.async {
                self?.setSkeletonEditableUI(on: on)
            }
        }
        tools.onFbxPreviewAutoTestPoseEnabledChanged = { [weak self] on in
            DispatchQueue.main.async {
                self?.setTestPoseUI(on: on)
            }
        }
    }

    @objc private func onRunClicked() {
        tools.appendFbxImportLogLine("[UI] enqueue fbxImportRunA2_2A")
        tools.enqueue(.fbxImportRunA2_2A)
        statusLabel.stringValue = "Running..."
    }

    @objc private func onSkinnedToggled() {
        let on = (skinnedCheck.state == .on)
        tools.setFbxPreviewSkinnedEnabled(on)
        tools.enqueue(.fbxPreviewSkinnedEnabledCommit)
        statusLabel.stringValue = on ? "Skinned preview enabled." : "Skinned preview disabled."
    }

    @objc private func onSkeletonEditableToggled() {
        let on = (skeletonEditableCheck.state == .on)
        tools.setFbxPreviewSkeletonEditableEnabled(on)
        tools.enqueue(.fbxPreviewSkeletonEditableEnabledCommit)
        statusLabel.stringValue = on ? "Skeleton editing enabled." : "Skeleton editing disabled."
    }

    @objc private func onTestPoseToggled() {
        let on = (testPoseCheck.state == .on)
        tools.setFbxPreviewAutoTestPoseEnabled(on)
        tools.enqueue(.fbxPreviewAutoTestPoseEnabledCommit)
        statusLabel.stringValue = on ? "Test pose enabled." : "Test pose disabled."
    }

    // MARK: - Scale UI

    @objc private func onScaleChanged() {
        let t = Float(scaleSlider.doubleValue)
        let scale = sliderTToScale(t)
        tools.setFbxPreviewScale(scale)
        commitScale(force: false)
    }

    private func commitScale(force: Bool) {
        let now = CFAbsoluteTimeGetCurrent()
        if force || (now - lastScaleCommitTs >= (1.0 / 30.0)) {
            lastScaleCommitTs = now
            tools.enqueue(.fbxPreviewScaleCommit)
        }
    }

    private func setScaleUI(scale: Float, setSlider: Bool) {
        scaleLabel.stringValue = String(format: "Scale: %.2fx", scale)
        if setSlider {
            scaleSlider.doubleValue = Double(scaleToSliderT(scale))
        }
    }

    private func setSkinnedUI(on: Bool) {
        skinnedCheck.state = on ? .on : .off
    }

    private func setSkeletonEditableUI(on: Bool) {
        skeletonEditableCheck.state = on ? .on : .off
    }

    private func setTestPoseUI(on: Bool) {
        testPoseCheck.state = on ? .on : .off
    }

    private func makeScaleRow() -> NSStackView {
        let row = NSStackView(views: [scaleLabel, scaleSlider])
        row.orientation = .horizontal
        row.spacing = 10
        row.distribution = .fill
        row.alignment = .centerY
        return row
    }

    private func makeToggleStack() -> NSStackView {
        let previewToggleRow = NSStackView(views: [skinnedCheck, skeletonEditableCheck])
        previewToggleRow.orientation = .horizontal
        previewToggleRow.spacing = 12
        previewToggleRow.distribution = .fill
        previewToggleRow.alignment = .centerY

        let behaviorToggleRow = NSStackView(views: [testPoseCheck])
        behaviorToggleRow.orientation = .horizontal
        behaviorToggleRow.spacing = 12
        behaviorToggleRow.distribution = .fill
        behaviorToggleRow.alignment = .centerY

        let stack = NSStackView(views: [previewToggleRow, behaviorToggleRow])
        stack.orientation = .vertical
        stack.spacing = 6
        stack.alignment = .leading
        return stack
    }

    private func makeDisplayHintLabel() -> NSTextField {
        let label = NSTextField(labelWithString: "Display controls moved to the Mesh panel.")
        label.font = NSFont.systemFont(ofSize: 11, weight: .regular)
        label.textColor = .secondaryLabelColor
        label.lineBreakMode = .byWordWrapping
        label.maximumNumberOfLines = 2
        return label
    }

    private func sliderTToScale(_ t: Float) -> Float {
        let tt = min(1, max(0, t))
        let exp = -2.0 + (3.0 * Double(tt))
        return Float(pow(10.0, exp))
    }

    private func scaleToSliderT(_ scale: Float) -> Float {
        let s = min(10.0, max(0.01, scale.isFinite ? scale : 1.0))
        let log10s = log10(Double(s))
        let t = (log10s - (-2.0)) / 3.0
        return Float(min(1.0, max(0.0, t)))
    }
}

#endif

