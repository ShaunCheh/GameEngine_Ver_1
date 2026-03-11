#if os(macOS)
import AppKit

final class MotionEditorFbxImportPanelView_macOS: NSView, NSTableViewDataSource, NSTableViewDelegate {
    private let tools: MotionEditorToolState

    var onRequestClose: (() -> Void)?

    private let statusLabel = NSTextField(labelWithString: "")
    private let scaleLabel = NSTextField(labelWithString: "")
    private let textView = NSTextView()
    private let scrollView = NSScrollView()
    private let meshTableView = NSTableView()
    private let meshScrollView = NSScrollView()
    private var meshList: [MotionEditorToolState.PreviewMeshListItem] = []
    private var selectedMeshResource: RenderMeshResource? = nil
    private var lastScrollWidth: CGFloat = -1
    private var lastScaleCommitTs: CFAbsoluteTime = 0

    private let skinnedCheck = NSButton(checkboxWithTitle: "Skinned Preview", target: nil, action: nil)
    private let skeletonEditableCheck = NSButton(checkboxWithTitle: "Skeleton Editable", target: nil, action: nil)
    private let testPoseCheck = NSButton(checkboxWithTitle: "Test Pose (auto rotate)", target: nil, action: nil)
    private let cullingCheck = NSButton(checkboxWithTitle: "Backface Culling", target: nil, action: nil)
    private let shadingLabel = NSTextField(labelWithString: "Shading")
    private let shadingPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let lightingLabel = NSTextField(labelWithString: "Lighting")
    private let lightingPopup = NSPopUpButton(frame: .zero, pullsDown: false)

    private final class FbxScaleSlider: NSSlider {
        var onMouseUp: (() -> Void)?
        override func mouseUp(with event: NSEvent) {
            super.mouseUp(with: event)
            onMouseUp?()
        }
    }

    private let scaleSlider = FbxScaleSlider(value: 0.0, minValue: 0.0, maxValue: 1.0, target: nil, action: nil)

    init(tools: MotionEditorToolState) {
        self.tools = tools
        super.init(frame: .zero)
        wantsLayer = true
        buildUI()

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
                self?.meshTableView.reloadData()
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
        meshTableView.reloadData()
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

        let title = NSTextField(labelWithString: "FBX Import")
        title.font = NSFont.systemFont(ofSize: 12, weight: .semibold)

        statusLabel.stringValue = " "
        statusLabel.font = NSFont.systemFont(ofSize: 11, weight: .regular)
        statusLabel.textColor = .secondaryLabelColor

        scaleLabel.stringValue = "Scale: 1.00x"
        scaleLabel.font = NSFont.systemFont(ofSize: 11, weight: .semibold)

        scaleSlider.isContinuous = true
        scaleSlider.target = self
        scaleSlider.action = #selector(onScaleChanged)
        scaleSlider.onMouseUp = { [weak self] in
            self?.commitScale(force: true)
        }

        let scaleRow = NSStackView(views: [scaleLabel, scaleSlider])
        scaleRow.orientation = .horizontal
        scaleRow.spacing = 10
        scaleRow.distribution = .fill
        scaleRow.alignment = .centerY

        let btnRun = makeButton(title: "Run (2A.fbx)", action: #selector(onRunClicked))
        let btnClear = makeButton(title: "Clear", action: #selector(onClearClicked))
        let btnCopy = makeButton(title: "Copy All", action: #selector(onCopyClicked))
        let btnClose = makeButton(title: "Close", action: #selector(onCloseClicked))

        let row = NSStackView(views: [btnRun, btnClear, btnCopy, btnClose])
        skinnedCheck.target = self
        skinnedCheck.action = #selector(onSkinnedToggled)
        skeletonEditableCheck.target = self
        skeletonEditableCheck.action = #selector(onSkeletonEditableToggled)
        testPoseCheck.target = self
        testPoseCheck.action = #selector(onTestPoseToggled)
        cullingCheck.target = self
        cullingCheck.action = #selector(onBackfaceCullingToggled)

        let previewToggleRow = NSStackView(views: [skinnedCheck, skeletonEditableCheck])
        previewToggleRow.orientation = .horizontal
        previewToggleRow.spacing = 12
        previewToggleRow.distribution = .fill
        previewToggleRow.alignment = .centerY

        let behaviorToggleRow = NSStackView(views: [testPoseCheck, cullingCheck])
        behaviorToggleRow.orientation = .horizontal
        behaviorToggleRow.spacing = 12
        behaviorToggleRow.distribution = .fill
        behaviorToggleRow.alignment = .centerY

        let togglesStack = NSStackView(views: [previewToggleRow, behaviorToggleRow])
        togglesStack.orientation = .vertical
        togglesStack.spacing = 6
        togglesStack.alignment = .leading

        shadingLabel.font = NSFont.systemFont(ofSize: 11, weight: .semibold)
        shadingPopup.target = self
        shadingPopup.action = #selector(onShadingChanged)
        shadingPopup.addItems(withTitles: ["Solid Smooth", "Solid Flat", "Unlit", "MatCap", "Normals"])

        let shadingRow = NSStackView(views: [shadingLabel, shadingPopup])
        shadingRow.orientation = .horizontal
        shadingRow.spacing = 10
        shadingRow.alignment = .centerY
        shadingLabel.setContentHuggingPriority(.required, for: .horizontal)

        lightingLabel.font = NSFont.systemFont(ofSize: 11, weight: .semibold)
        lightingPopup.target = self
        lightingPopup.action = #selector(onLightingChanged)
        lightingPopup.addItems(withTitles: ["Headlight", "Boosted", "Three Point"])

        let lightingRow = NSStackView(views: [lightingLabel, lightingPopup])
        lightingRow.orientation = .horizontal
        lightingRow.spacing = 10
        lightingRow.alignment = .centerY
        lightingLabel.setContentHuggingPriority(.required, for: .horizontal)

        row.orientation = .horizontal
        row.spacing = 8
        row.distribution = .fillEqually
        row.alignment = .centerY

        textView.isEditable = false
        textView.isSelectable = true
        textView.isRichText = false
        textView.font = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
        textView.drawsBackground = false
        textView.textColor = .labelColor
        textView.textContainerInset = NSSize(width: 10, height: 10)
        textView.isHorizontallyResizable = false
        textView.isVerticallyResizable = true
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.containerSize = NSSize(width: 1, height: CGFloat.greatestFiniteMagnitude)

        let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("MeshCol"))
        col.title = "Meshes"
        col.resizingMask = .autoresizingMask
        meshTableView.addTableColumn(col)
        meshTableView.headerView = nil
        meshTableView.dataSource = self
        meshTableView.delegate = self
        meshTableView.allowsTypeSelect = false
        meshTableView.allowsEmptySelection = true
        meshTableView.rowHeight = 18
        meshTableView.intercellSpacing = NSSize(width: 6, height: 2)

        meshScrollView.documentView = meshTableView
        meshScrollView.hasVerticalScroller = true
        meshScrollView.drawsBackground = false
        meshScrollView.translatesAutoresizingMaskIntoConstraints = false

        scrollView.documentView = textView
        scrollView.hasVerticalScroller = true
        scrollView.drawsBackground = false
        scrollView.translatesAutoresizingMaskIntoConstraints = false

        let split = VerticalSplitContainerView_macOS()
        split.translatesAutoresizingMaskIntoConstraints = false
        split.minTopSizePt = 120
        split.minBottomSizePt = 200
        split.topRatio = 0.40
        split.setTopContentView(meshScrollView)
        split.setBottomContentView(scrollView)
        split.setContentHuggingPriority(NSLayoutConstraint.Priority.defaultLow, for: .vertical)
        split.setContentCompressionResistancePriority(NSLayoutConstraint.Priority.defaultLow, for: .vertical)

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        effect.addSubview(stack)

        stack.addArrangedSubview(title)
        stack.addArrangedSubview(row)
        stack.addArrangedSubview(scaleRow)
        stack.addArrangedSubview(togglesStack)
        stack.addArrangedSubview(shadingRow)
        stack.addArrangedSubview(lightingRow)
        stack.addArrangedSubview(statusLabel)
        stack.addArrangedSubview(split)

        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: effect.leadingAnchor, constant: 12),
            stack.trailingAnchor.constraint(equalTo: effect.trailingAnchor, constant: -12),
            stack.topAnchor.constraint(equalTo: effect.topAnchor, constant: 12),
            stack.bottomAnchor.constraint(equalTo: effect.bottomAnchor, constant: -12),
        ])

        // Force arranged subviews to fill available width.
        for v in stack.arrangedSubviews {
            v.translatesAutoresizingMaskIntoConstraints = false
            v.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
    }

    private func makeButton(title: String, action: Selector) -> NSButton {
        let b = NSButton(title: title, target: self, action: action)
        b.bezelStyle = .texturedRounded
        b.font = NSFont.systemFont(ofSize: 11, weight: .semibold)
        return b
    }

    private func setLogText(_ text: String) {
        textView.string = text
        // Ensure layout before scrolling.
        if let c = textView.textContainer, let lm = textView.layoutManager {
            lm.ensureLayout(for: c)
        }
        textView.scrollToEndOfDocument(nil)
    }

    override func layout() {
        super.layout()
        let w = scrollView.contentSize.width
        if w.isFinite, w > 1, abs(w - lastScrollWidth) > 0.5 {
            lastScrollWidth = w
            if let tc = textView.textContainer {
                tc.containerSize = NSSize(width: w, height: CGFloat.greatestFiniteMagnitude)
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

    @objc private func onShadingChanged() {
        let mode: MotionEditorToolState.FbxPreviewShadingMode = {
            switch shadingPopup.indexOfSelectedItem {
            case 1: return .solidFlat
            case 2: return .unlit
            case 3: return .matcap
            case 4: return .normalDebug
            default: return .solidSmooth
            }
        }()
        tools.setFbxPreviewShadingMode(mode)
        tools.enqueue(.fbxPreviewShadingModeCommit)
        statusLabel.stringValue = "Shading: \(shadingPopup.titleOfSelectedItem ?? "Solid Smooth")"
    }

    @objc private func onLightingChanged() {
        let preset: MotionEditorToolState.FbxPreviewLightingPreset = {
            switch lightingPopup.indexOfSelectedItem {
            case 1: return .boostedHeadlight
            case 2: return .threePointPreview
            default: return .headlight
            }
        }()
        tools.setFbxPreviewLightingPreset(preset)
        tools.enqueue(.fbxPreviewLightingPresetCommit)
        statusLabel.stringValue = "Lighting: \(lightingPopup.titleOfSelectedItem ?? "Headlight")"
    }

    @objc private func onBackfaceCullingToggled() {
        let on = (cullingCheck.state == .on)
        tools.setFbxPreviewBackfaceCullingEnabled(on)
        tools.enqueue(.fbxPreviewBackfaceCullingCommit)
        statusLabel.stringValue = on ? "Backface culling enabled." : "Backface culling disabled."
    }

    @objc private func onClearClicked() {
        tools.enqueue(.previewClearLog)
        statusLabel.stringValue = "Cleared."
    }

    @objc private func onCopyClicked() {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(textView.string, forType: .string)
        statusLabel.stringValue = "Copied."
    }

    @objc private func onCloseClicked() {
        onRequestClose?()
    }

    // MARK: - Mesh list (NSTableView)

    func numberOfRows(in tableView: NSTableView) -> Int {
        meshList.count
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let id = NSUserInterfaceItemIdentifier("MeshCell")
        let v: NSTextField
        if let existing = tableView.makeView(withIdentifier: id, owner: self) as? NSTextField {
            v = existing
        } else {
            v = NSTextField(labelWithString: "")
            v.identifier = id
            v.font = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
            v.textColor = .labelColor
            v.lineBreakMode = .byTruncatingMiddle
        }
        let it = meshList[row]
        v.stringValue = "\(it.index): \(it.displayName)  tris=\(it.triangleCount)"
        return v
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        let row = meshTableView.selectedRow
        if row >= 0, row < meshList.count {
            let item = meshList[row]
            if selectedMeshResource == item.meshResource { return }
            tools.setPreviewSelectedMeshResource(item.meshResource, source: .fbx)
            tools.enqueue(.previewSelectMesh(resource: item.meshResource))
            statusLabel.stringValue = "Selected mesh #\(item.index)"
        }
    }

    private func syncMeshSelectionUI() {
        guard let selectedMeshResource,
              let idx = meshList.firstIndex(where: { $0.meshResource == selectedMeshResource }) else {
            if meshTableView.selectedRow >= 0 {
                meshTableView.deselectAll(nil)
            }
            return
        }
        if meshTableView.selectedRow != idx {
            meshTableView.selectRowIndexes(IndexSet(integer: idx), byExtendingSelection: false)
            meshTableView.scrollRowToVisible(idx)
        }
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
        if shadingPopup.indexOfSelectedItem != idx {
            shadingPopup.selectItem(at: idx)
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
        if lightingPopup.indexOfSelectedItem != idx {
            lightingPopup.selectItem(at: idx)
        }
    }

    private func setBackfaceCullingUI(on: Bool) {
        cullingCheck.state = on ? .on : .off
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

