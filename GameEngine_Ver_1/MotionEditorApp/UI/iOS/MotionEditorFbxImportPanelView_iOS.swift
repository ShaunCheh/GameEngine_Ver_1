#if os(iOS) || os(visionOS)
import UIKit

final class MotionEditorFbxImportPanelView_iOS: UIView, UITableViewDataSource, UITableViewDelegate {
    private let tools: MotionEditorToolState

    var onRequestClose: (() -> Void)?

    private let textView = UITextView()
    private let statusLabel = UILabel()
    private let scaleLabel = UILabel()
    private let scaleSlider = UISlider()
    private let skinnedLabel = UILabel()
    private let skinnedSwitch = UISwitch()
    private let skeletonEditableLabel = UILabel()
    private let skeletonEditableSwitch = UISwitch()
    private let testPoseLabel = UILabel()
    private let testPoseSwitch = UISwitch()
    private let cullingLabel = UILabel()
    private let cullingSwitch = UISwitch()
    private let shadingLabel = UILabel()
    private let shadingControl = UISegmentedControl(items: ["Smooth", "Flat", "Unlit", "MatCap", "Normals"])
    private let lightingLabel = UILabel()
    private let lightingControl = UISegmentedControl(items: ["Head", "Boost", "3Pt"])
    private let meshTable = UITableView(frame: .zero, style: .plain)
    private var meshList: [MotionEditorToolState.PreviewMeshListItem] = []
    private var selectedMeshResource: RenderMeshResource? = nil
    private var lastScaleCommitTs: CFAbsoluteTime = 0

    init(tools: MotionEditorToolState) {
        self.tools = tools
        super.init(frame: .zero)
        buildUI()
        tools.setActivePreviewSource(.fbx)

        tools.onFbxImportLogTextChanged = { [weak self] text in
            DispatchQueue.main.async {
                self?.setLogText(text)
            }
        }
        tools.onFbxPreviewScaleChanged = { [weak self] scale in
            DispatchQueue.main.async {
                self?.setScaleUI(scale: scale, setSlider: true)
            }
        }
        tools.onFbxPreviewMeshListChanged = { [weak self] list in
            DispatchQueue.main.async {
                self?.meshList = list
                self?.meshTable.reloadData()
                self?.syncMeshSelectionUI()
            }
        }
        tools.onFbxPreviewSelectedMeshResourceChanged = { [weak self] resource in
            DispatchQueue.main.async {
                self?.selectedMeshResource = resource
                self?.syncMeshSelectionUI()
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
        tools.onFbxPreviewShadingModeChanged = { [weak self] mode in
            DispatchQueue.main.async {
                self?.setShadingUI(mode: mode)
            }
        }
        tools.onFbxPreviewLightingPresetChanged = { [weak self] preset in
            DispatchQueue.main.async {
                self?.setLightingUI(preset: preset)
            }
        }
        tools.onFbxPreviewBackfaceCullingEnabledChanged = { [weak self] on in
            DispatchQueue.main.async {
                self?.setBackfaceCullingUI(on: on)
            }
        }
        setLogText(tools.getPreviewLogText(source: .fbx))
        setScaleUI(scale: tools.getFbxPreviewScale(), setSlider: true)
        setSkinnedUI(on: tools.getFbxPreviewSkinnedEnabled())
        setSkeletonEditableUI(on: tools.getFbxPreviewSkeletonEditableEnabled())
        setTestPoseUI(on: tools.getFbxPreviewAutoTestPoseEnabled())
        setShadingUI(mode: tools.getFbxPreviewShadingMode())
        setLightingUI(preset: tools.getFbxPreviewLightingPreset())
        setBackfaceCullingUI(on: tools.getFbxPreviewBackfaceCullingEnabled())
        meshList = tools.getPreviewMeshList(source: .fbx)
        selectedMeshResource = tools.getPreviewSelectedMeshResource(source: .fbx)
        meshTable.reloadData()
        syncMeshSelectionUI()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        if tools.onFbxImportLogTextChanged != nil {
            tools.onFbxImportLogTextChanged = nil
        }
        if tools.onFbxPreviewScaleChanged != nil {
            tools.onFbxPreviewScaleChanged = nil
        }
        if tools.onFbxPreviewMeshListChanged != nil {
            tools.onFbxPreviewMeshListChanged = nil
        }
        if tools.onFbxPreviewSelectedMeshResourceChanged != nil {
            tools.onFbxPreviewSelectedMeshResourceChanged = nil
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
        if tools.onFbxPreviewShadingModeChanged != nil {
            tools.onFbxPreviewShadingModeChanged = nil
        }
        if tools.onFbxPreviewLightingPresetChanged != nil {
            tools.onFbxPreviewLightingPresetChanged = nil
        }
        if tools.onFbxPreviewBackfaceCullingEnabledChanged != nil {
            tools.onFbxPreviewBackfaceCullingEnabledChanged = nil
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
        title.text = "FBX Import"
        title.font = .systemFont(ofSize: 13, weight: .semibold)

        statusLabel.text = " "
        statusLabel.font = .systemFont(ofSize: 11, weight: .regular)
        statusLabel.textColor = .secondaryLabel
        statusLabel.numberOfLines = 1

        let btnRun = makeButton(title: "Run (2A.fbx)", action: #selector(onRunTapped))
        let btnClear = makeButton(title: "Clear", action: #selector(onClearTapped))
        let btnCopy = makeButton(title: "Copy All", action: #selector(onCopyTapped))
        let btnClose = makeButton(title: "Close", action: #selector(onCloseTapped))

        let row = UIStackView(arrangedSubviews: [btnRun, btnClear, btnCopy, btnClose])
        row.axis = .horizontal
        row.spacing = 8
        row.distribution = .fillEqually

        scaleLabel.text = "Scale: 1.00x"
        scaleLabel.font = .systemFont(ofSize: 12, weight: .semibold)

        scaleSlider.minimumValue = 0
        scaleSlider.maximumValue = 1
        scaleSlider.isContinuous = true
        scaleSlider.addTarget(self, action: #selector(onScaleChanged), for: .valueChanged)
        scaleSlider.addTarget(self, action: #selector(onScaleCommit), for: [.touchUpInside, .touchUpOutside, .touchCancel])

        let scaleRow = UIStackView(arrangedSubviews: [scaleLabel, scaleSlider])
        scaleRow.axis = .horizontal
        scaleRow.spacing = 10
        scaleRow.alignment = .center
        scaleRow.distribution = .fill
        scaleLabel.setContentHuggingPriority(.required, for: .horizontal)

        meshTable.translatesAutoresizingMaskIntoConstraints = false
        meshTable.dataSource = self
        meshTable.delegate = self
        meshTable.backgroundColor = .clear
        meshTable.separatorStyle = .singleLine
        meshTable.separatorInset = UIEdgeInsets(top: 0, left: 10, bottom: 0, right: 10)
        meshTable.rowHeight = 22
        meshTable.register(UITableViewCell.self, forCellReuseIdentifier: "MeshCell")

        textView.isEditable = false
        textView.isSelectable = true
        textView.isScrollEnabled = true
        textView.alwaysBounceVertical = true
        textView.backgroundColor = .clear
        textView.textColor = .label
        textView.textContainerInset = UIEdgeInsets(top: 10, left: 10, bottom: 10, right: 10)
        textView.font = .monospacedSystemFont(ofSize: 11, weight: .regular)

        let split = VerticalSplitContainerView_iOS()
        split.translatesAutoresizingMaskIntoConstraints = false
        split.minTopSizePt = 120
        split.minBottomSizePt = 180
        split.topRatio = 0.40
        split.setTopContentView(meshTable)
        split.setBottomContentView(textView)
        split.setContentHuggingPriority(.defaultLow, for: .vertical)
        split.setContentCompressionResistancePriority(.defaultLow, for: .vertical)

        skinnedLabel.text = "Skinned Preview"
        skinnedLabel.font = .systemFont(ofSize: 12, weight: .semibold)
        skinnedSwitch.addTarget(self, action: #selector(onSkinnedToggled), for: .valueChanged)

        skeletonEditableLabel.text = "Skeleton Editable"
        skeletonEditableLabel.font = .systemFont(ofSize: 12, weight: .semibold)
        skeletonEditableSwitch.addTarget(self, action: #selector(onSkeletonEditableToggled), for: .valueChanged)

        testPoseLabel.text = "Test Pose"
        testPoseLabel.font = .systemFont(ofSize: 12, weight: .semibold)
        testPoseSwitch.addTarget(self, action: #selector(onTestPoseToggled), for: .valueChanged)

        cullingLabel.text = "Backface Culling"
        cullingLabel.font = .systemFont(ofSize: 12, weight: .semibold)
        cullingSwitch.addTarget(self, action: #selector(onBackfaceCullingToggled), for: .valueChanged)

        shadingLabel.text = "Shading"
        shadingLabel.font = .systemFont(ofSize: 12, weight: .semibold)
        shadingControl.selectedSegmentIndex = 0
        shadingControl.addTarget(self, action: #selector(onShadingChanged), for: .valueChanged)

        lightingLabel.text = "Lighting"
        lightingLabel.font = .systemFont(ofSize: 12, weight: .semibold)
        lightingControl.selectedSegmentIndex = 0
        lightingControl.addTarget(self, action: #selector(onLightingChanged), for: .valueChanged)

        let skinnedRow = UIStackView(arrangedSubviews: [skinnedLabel, skinnedSwitch])
        skinnedRow.axis = .horizontal
        skinnedRow.spacing = 10
        skinnedRow.alignment = .center
        skinnedLabel.setContentHuggingPriority(.required, for: .horizontal)

        let skeletonEditableRow = UIStackView(arrangedSubviews: [skeletonEditableLabel, skeletonEditableSwitch])
        skeletonEditableRow.axis = .horizontal
        skeletonEditableRow.spacing = 10
        skeletonEditableRow.alignment = .center
        skeletonEditableLabel.setContentHuggingPriority(.required, for: .horizontal)

        let testPoseRow = UIStackView(arrangedSubviews: [testPoseLabel, testPoseSwitch])
        testPoseRow.axis = .horizontal
        testPoseRow.spacing = 10
        testPoseRow.alignment = .center
        testPoseLabel.setContentHuggingPriority(.required, for: .horizontal)

        let cullingRow = UIStackView(arrangedSubviews: [cullingLabel, cullingSwitch])
        cullingRow.axis = .horizontal
        cullingRow.spacing = 10
        cullingRow.alignment = .center
        cullingLabel.setContentHuggingPriority(.required, for: .horizontal)

        let shadingRow = UIStackView(arrangedSubviews: [shadingLabel, shadingControl])
        shadingRow.axis = .horizontal
        shadingRow.spacing = 10
        shadingRow.alignment = .center
        shadingLabel.setContentHuggingPriority(.required, for: .horizontal)

        let lightingRow = UIStackView(arrangedSubviews: [lightingLabel, lightingControl])
        lightingRow.axis = .horizontal
        lightingRow.spacing = 10
        lightingRow.alignment = .center
        lightingLabel.setContentHuggingPriority(.required, for: .horizontal)

        let stack = UIStackView(arrangedSubviews: [title, row, scaleRow, statusLabel, split])
        stack.axis = .vertical
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        blur.contentView.addSubview(stack)

        // Insert toggles between scale and status.
        stack.insertArrangedSubview(skinnedRow, at: 3)
        stack.insertArrangedSubview(skeletonEditableRow, at: 4)
        stack.insertArrangedSubview(testPoseRow, at: 5)
        stack.insertArrangedSubview(cullingRow, at: 6)
        stack.insertArrangedSubview(shadingRow, at: 7)
        stack.insertArrangedSubview(lightingRow, at: 8)

        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: blur.contentView.leadingAnchor, constant: 12),
            stack.trailingAnchor.constraint(equalTo: blur.contentView.trailingAnchor, constant: -12),
            stack.topAnchor.constraint(equalTo: blur.contentView.topAnchor, constant: 12),
            stack.bottomAnchor.constraint(equalTo: blur.contentView.bottomAnchor, constant: -12),
        ])
    }

    private func makeButton(title: String, action: Selector) -> UIButton {
        let b = UIButton(type: .system)
        b.setTitle(title, for: .normal)
        b.titleLabel?.font = .systemFont(ofSize: 12, weight: .semibold)
        b.layer.cornerRadius = 10
        b.backgroundColor = UIColor.tertiarySystemFill
        b.addTarget(self, action: action, for: .touchUpInside)
        b.contentEdgeInsets = UIEdgeInsets(top: 8, left: 10, bottom: 8, right: 10)
        return b
    }

    private func setLogText(_ text: String) {
        textView.text = text
        // Scroll to bottom if already near the end.
        let len = (text as NSString).length
        if len > 0 {
            let r = NSRange(location: max(0, len - 1), length: 1)
            textView.scrollRangeToVisible(r)
        }
    }

    @objc private func onRunTapped() {
        tools.appendFbxImportLogLine("[UI] enqueue fbxImportRunA2_2A")
        tools.enqueue(.fbxImportRunA2_2A)
        statusLabel.text = "Running..."
    }

    @objc private func onClearTapped() {
        tools.enqueue(.previewClearLog)
        statusLabel.text = "Cleared."
    }

    @objc private func onCopyTapped() {
        UIPasteboard.general.string = textView.text
        statusLabel.text = "Copied."
    }

    @objc private func onCloseTapped() {
        onRequestClose?()
    }

    @objc private func onSkinnedToggled() {
        let on = skinnedSwitch.isOn
        tools.setFbxPreviewSkinnedEnabled(on)
        tools.enqueue(.fbxPreviewSkinnedEnabledCommit)
        statusLabel.text = on ? "Skinned preview enabled." : "Skinned preview disabled."
    }

    @objc private func onSkeletonEditableToggled() {
        let on = skeletonEditableSwitch.isOn
        tools.setFbxPreviewSkeletonEditableEnabled(on)
        tools.enqueue(.fbxPreviewSkeletonEditableEnabledCommit)
        statusLabel.text = on ? "Skeleton editing enabled." : "Skeleton editing disabled."
    }

    @objc private func onTestPoseToggled() {
        let on = testPoseSwitch.isOn
        tools.setFbxPreviewAutoTestPoseEnabled(on)
        tools.enqueue(.fbxPreviewAutoTestPoseEnabledCommit)
        statusLabel.text = on ? "Test pose enabled." : "Test pose disabled."
    }

    @objc private func onShadingChanged() {
        let mode: MotionEditorToolState.FbxPreviewShadingMode = {
            switch shadingControl.selectedSegmentIndex {
            case 1: return .solidFlat
            case 2: return .unlit
            case 3: return .matcap
            case 4: return .normalDebug
            default: return .solidSmooth
            }
        }()
        tools.setFbxPreviewShadingMode(mode)
        tools.enqueue(.fbxPreviewShadingModeCommit)
        statusLabel.text = "Shading updated."
    }

    @objc private func onLightingChanged() {
        let preset: MotionEditorToolState.FbxPreviewLightingPreset = {
            switch lightingControl.selectedSegmentIndex {
            case 1: return .boostedHeadlight
            case 2: return .threePointPreview
            default: return .headlight
            }
        }()
        tools.setFbxPreviewLightingPreset(preset)
        tools.enqueue(.fbxPreviewLightingPresetCommit)
        statusLabel.text = "Lighting updated."
    }

    @objc private func onBackfaceCullingToggled() {
        let on = cullingSwitch.isOn
        tools.setFbxPreviewBackfaceCullingEnabled(on)
        tools.enqueue(.fbxPreviewBackfaceCullingCommit)
        statusLabel.text = on ? "Backface culling enabled." : "Backface culling disabled."
    }

    // MARK: - Mesh list (UITableView)

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        meshList.count
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "MeshCell", for: indexPath)
        let it = meshList[indexPath.row]
        var cfg = cell.defaultContentConfiguration()
        cfg.text = "\(it.index): \(it.displayName)  tris=\(it.triangleCount)"
        cfg.textProperties.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        cfg.textProperties.color = .label
        cell.contentConfiguration = cfg
        cell.backgroundColor = .clear
        cell.selectionStyle = .default
        return cell
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        let item = meshList[indexPath.row]
        if selectedMeshResource == item.meshResource { return }
        tools.setPreviewSelectedMeshResource(item.meshResource, source: .fbx)
        tools.enqueue(.previewSelectMesh(resource: item.meshResource))
        statusLabel.text = "Selected mesh #\(item.index)"
    }

    private func syncMeshSelectionUI() {
        guard let selectedMeshResource,
              let idx = meshList.firstIndex(where: { $0.meshResource == selectedMeshResource }) else {
            if let sel = meshTable.indexPathForSelectedRow {
                meshTable.deselectRow(at: sel, animated: false)
            }
            return
        }
        let ip = IndexPath(row: idx, section: 0)
        if meshTable.indexPathForSelectedRow != ip {
            meshTable.selectRow(at: ip, animated: false, scrollPosition: .none)
        }
    }

    // MARK: - Scale UI

    @objc private func onScaleChanged() {
        let t = scaleSlider.value
        let scale = sliderTToScale(t)
        tools.setFbxPreviewScale(scale)

        // 30Hz throttled commit so Runtime can cache without pulling every frame.
        let now = CFAbsoluteTimeGetCurrent()
        if now - lastScaleCommitTs >= (1.0 / 30.0) {
            lastScaleCommitTs = now
            tools.enqueue(.fbxPreviewScaleCommit)
        }
    }

    @objc private func onScaleCommit() {
        lastScaleCommitTs = CFAbsoluteTimeGetCurrent()
        tools.enqueue(.fbxPreviewScaleCommit)
    }

    private func setScaleUI(scale: Float, setSlider: Bool) {
        scaleLabel.text = String(format: "Scale: %.2fx", scale)
        if setSlider {
            scaleSlider.value = scaleToSliderT(scale)
        }
    }

    private func setSkinnedUI(on: Bool) {
        skinnedSwitch.isOn = on
    }

    private func setSkeletonEditableUI(on: Bool) {
        skeletonEditableSwitch.isOn = on
    }

    private func setTestPoseUI(on: Bool) {
        testPoseSwitch.isOn = on
    }

    private func setShadingUI(mode: MotionEditorToolState.FbxPreviewShadingMode) {
        let idx: Int = {
            switch mode {
            case .solidSmooth: return 0
            case .solidFlat: return 1
            case .unlit: return 2
            case .matcap: return 3
            case .normalDebug: return 4
            }
        }()
        if shadingControl.selectedSegmentIndex != idx {
            shadingControl.selectedSegmentIndex = idx
        }
    }

    private func setLightingUI(preset: MotionEditorToolState.FbxPreviewLightingPreset) {
        let idx: Int = {
            switch preset {
            case .headlight: return 0
            case .boostedHeadlight: return 1
            case .threePointPreview: return 2
            }
        }()
        if lightingControl.selectedSegmentIndex != idx {
            lightingControl.selectedSegmentIndex = idx
        }
    }

    private func setBackfaceCullingUI(on: Bool) {
        cullingSwitch.isOn = on
    }

    // t in [0,1] -> scale in [0.01, 10] using log mapping.
    private func sliderTToScale(_ t: Float) -> Float {
        let tt = min(1, max(0, t))
        let exp = -2.0 + (3.0 * Double(tt)) // log10(0.01)=-2, log10(10)=1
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

