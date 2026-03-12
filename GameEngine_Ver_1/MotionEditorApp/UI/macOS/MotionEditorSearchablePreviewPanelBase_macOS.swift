#if os(macOS)
import AppKit

class MotionEditorSearchablePreviewPanelBase_macOS: NSView, NSTableViewDataSource, NSTableViewDelegate, NSTextFieldDelegate, NSSearchFieldDelegate {
    let tools: MotionEditorToolState
    let layoutState: MotionEditorLayoutState
    let previewSource: MotionEditorToolState.PreviewSource

    var onRequestClose: (() -> Void)?

    let statusLabel = NSTextField(labelWithString: "")
    let searchField = NSSearchField()
    let searchNavigationControl = NSSegmentedControl(labels: ["Prev", "Next"], trackingMode: .momentary, target: nil, action: nil)
    let matchCountLabel = NSTextField(labelWithString: "0 matches")
    let textView = NSTextView()
    let scrollView = NSScrollView()
    let meshTableView = NSTableView()
    let meshScrollView = NSScrollView()
    let splitView = VerticalSplitContainerView_macOS()

    private let effectView = NSVisualEffectView()
    private let contentStack = NSStackView()
    private let meshSectionView = NSStackView()
    private let logSectionView = NSStackView()
    private let meshSectionHeaderButton = NSButton(title: "", target: nil, action: nil)
    private let logSectionHeaderButton = NSButton(title: "", target: nil, action: nil)
    private let logContainerView = NSView()
    private let logStackView = NSStackView()
    private var meshList: [MotionEditorToolState.PreviewMeshListItem] = []
    private var selectedMeshResource: RenderMeshResource? = nil
    private var lastScrollWidth: CGFloat = -1
    private var lastLayoutDiagnosticsSignature: String = ""
    private var didInstallCommonUI = false
    private var didBindSharedObservers = false
    private let searchNavigator = MotionEditorLogSearchNavigator_macOS()

    private enum LogScrollMode {
        case scrollToEnd
        case preservePosition
        case scrollToActiveMatch
    }

    private static let sectionHeaderHeight: CGFloat = 26

    init(
        tools: MotionEditorToolState,
        layoutState: MotionEditorLayoutState,
        previewSource: MotionEditorToolState.PreviewSource
    ) {
        self.tools = tools
        self.layoutState = layoutState
        self.previewSource = previewSource
        super.init(frame: .zero)
        wantsLayer = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        unbindSharedPreviewObservers()
    }

    // Subclasses finish constructing their own controls first, then install the shared shell once.
    final func installCommonUI(
        title: String,
        initialStatusText: String = " ",
        actionButtonPrefixViews: [NSView] = [],
        contentViewsBeforeStatus: [NSView] = []
    ) {
        guard !didInstallCommonUI else { return }
        didInstallCommonUI = true

        buildCommonUI(
            title: title,
            actionButtonPrefixViews: actionButtonPrefixViews,
            contentViewsBeforeStatus: contentViewsBeforeStatus
        )
        bindSharedPreviewObservers()
        reloadSharedPreviewState()
        statusLabel.stringValue = initialStatusText
        layoutSubtreeIfNeeded()
        logAutomaticLayoutDiagnostics(reason: "installCommonUI", force: true)
    }

    final func makeActionButton(title: String, action: Selector) -> NSButton {
        let button = NSButton(title: title, target: self, action: action)
        button.bezelStyle = .texturedRounded
        button.font = NSFont.systemFont(ofSize: 11, weight: .semibold)
        return button
    }

    final func setLogText(_ text: String) {
        searchNavigator.setText(text, preserveActiveMatch: true)
        let scrollMode: LogScrollMode = searchNavigator.isSearchActive ? .preservePosition : .scrollToEnd
        refreshLogPresentation(scrollMode: scrollMode)
    }

    override func layout() {
        super.layout()
        let width = scrollView.contentSize.width
        if width.isFinite, width > 1, abs(width - lastScrollWidth) > 0.5 {
            lastScrollWidth = width
            if let textContainer = textView.textContainer {
                textContainer.containerSize = NSSize(width: width, height: CGFloat.greatestFiniteMagnitude)
            }
        }
        logAutomaticLayoutDiagnostics(reason: "layout", force: false)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        layoutSubtreeIfNeeded()
        logAutomaticLayoutDiagnostics(reason: "viewDidMoveToWindow", force: true)
    }

    @objc private func onClearClicked() {
        tools.enqueue(.previewClearLog)
        statusLabel.stringValue = "Cleared."
    }

    @objc private func onCopyClicked() {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(textView.string, forType: .string)
        statusLabel.stringValue = "Copied."
    }

    @objc private func onCloseClicked() {
        onRequestClose?()
    }

    @objc private func onMeshSectionHeaderClicked() {
        toggleSectionLayout(isMeshSection: true)
    }

    @objc private func onLogSectionHeaderClicked() {
        toggleSectionLayout(isMeshSection: false)
    }

    func numberOfRows(in tableView: NSTableView) -> Int {
        meshList.count
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let cellIdentifier = NSUserInterfaceItemIdentifier("PreviewMeshCell_\(previewSource.rawValue)")
        let view: NSTextField
        if let existing = tableView.makeView(withIdentifier: cellIdentifier, owner: self) as? NSTextField {
            view = existing
        } else {
            view = NSTextField(labelWithString: "")
            view.identifier = cellIdentifier
            view.font = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
            view.textColor = .labelColor
            view.lineBreakMode = .byTruncatingMiddle
        }
        let item = meshList[row]
        view.stringValue = "\(item.index): \(item.displayName)  tris=\(item.triangleCount)"
        return view
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        let row = meshTableView.selectedRow
        if row >= 0, row < meshList.count {
            let item = meshList[row]
            if selectedMeshResource == item.meshResource { return }
            tools.setPreviewSelectedMeshResource(item.meshResource, source: previewSource)
            tools.enqueue(.previewSelectMesh(resource: item.meshResource))
            statusLabel.stringValue = "Selected mesh #\(item.index)"
        }
    }

    private func buildCommonUI(
        title: String,
        actionButtonPrefixViews: [NSView],
        contentViewsBeforeStatus: [NSView]
    ) {
        effectView.material = .hudWindow
        effectView.blendingMode = .withinWindow
        effectView.state = .active
        effectView.wantsLayer = true
        effectView.layer?.cornerRadius = 12
        effectView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(effectView)

        NSLayoutConstraint.activate([
            effectView.leadingAnchor.constraint(equalTo: leadingAnchor),
            effectView.trailingAnchor.constraint(equalTo: trailingAnchor),
            effectView.topAnchor.constraint(equalTo: topAnchor),
            effectView.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])

        let titleLabel = NSTextField(labelWithString: title)
        titleLabel.font = NSFont.systemFont(ofSize: 12, weight: .semibold)

        statusLabel.stringValue = " "
        statusLabel.font = NSFont.systemFont(ofSize: 11, weight: .regular)
        statusLabel.textColor = .secondaryLabelColor

        configureTextView()
        configureSearchUI()
        configureMeshTableView()
        configureScrollViews()
        configureLogContainer()
        configureSectionContainers()
        configureSplitView()

        contentStack.orientation = .vertical
        contentStack.alignment = .leading
        contentStack.spacing = 10
        contentStack.translatesAutoresizingMaskIntoConstraints = false
        effectView.addSubview(contentStack)

        contentStack.addArrangedSubview(titleLabel)
        contentStack.addArrangedSubview(makeActionRow(prefixViews: actionButtonPrefixViews))
        for view in contentViewsBeforeStatus {
            contentStack.addArrangedSubview(view)
        }
        contentStack.addArrangedSubview(statusLabel)
        contentStack.addArrangedSubview(splitView)

        NSLayoutConstraint.activate([
            contentStack.leadingAnchor.constraint(equalTo: effectView.leadingAnchor, constant: 12),
            contentStack.trailingAnchor.constraint(equalTo: effectView.trailingAnchor, constant: -12),
            contentStack.topAnchor.constraint(equalTo: effectView.topAnchor, constant: 12),
            contentStack.bottomAnchor.constraint(equalTo: effectView.bottomAnchor, constant: -12),
        ])

        for view in contentStack.arrangedSubviews {
            view.translatesAutoresizingMaskIntoConstraints = false
            view.widthAnchor.constraint(equalTo: contentStack.widthAnchor).isActive = true
        }

        applyPreviewPanelLayoutState()
    }

    private func makeActionRow(prefixViews: [NSView]) -> NSStackView {
        let clearButton = makeActionButton(title: "Clear", action: #selector(onClearClicked))
        let copyButton = makeActionButton(title: "Copy All", action: #selector(onCopyClicked))
        let closeButton = makeActionButton(title: "Close", action: #selector(onCloseClicked))

        let row = NSStackView(views: prefixViews + [clearButton, copyButton, closeButton])
        row.orientation = .horizontal
        row.spacing = 8
        row.distribution = .fillEqually
        row.alignment = .centerY
        return row
    }

    private func configureTextView() {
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
    }

    private func configureSearchUI() {
        searchField.placeholderString = "Search logs"
        searchField.delegate = self
        searchField.font = NSFont.systemFont(ofSize: 12, weight: .regular)
        searchField.sendsWholeSearchString = false
        searchField.translatesAutoresizingMaskIntoConstraints = false
        searchField.setContentHuggingPriority(NSLayoutConstraint.Priority.defaultLow, for: .horizontal)
        searchField.setContentCompressionResistancePriority(NSLayoutConstraint.Priority.defaultLow, for: .horizontal)

        searchNavigationControl.target = self
        searchNavigationControl.action = #selector(onSearchNavigationClicked(_:))
        searchNavigationControl.controlSize = .small
        searchNavigationControl.translatesAutoresizingMaskIntoConstraints = false
        searchNavigationControl.setContentHuggingPriority(.required, for: .horizontal)
        searchNavigationControl.setContentCompressionResistancePriority(.required, for: .horizontal)
        updateSearchNavigationUI(snapshot: searchNavigator.snapshot)

        matchCountLabel.font = NSFont.systemFont(ofSize: 11, weight: .regular)
        matchCountLabel.textColor = .secondaryLabelColor
        matchCountLabel.alignment = .right
        matchCountLabel.translatesAutoresizingMaskIntoConstraints = false
        matchCountLabel.setContentHuggingPriority(.required, for: .horizontal)
        matchCountLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
    }

    private func configureMeshTableView() {
        let columnIdentifier = NSUserInterfaceItemIdentifier("PreviewMeshCol_\(previewSource.rawValue)")
        let column = NSTableColumn(identifier: columnIdentifier)
        column.title = "Meshes"
        column.resizingMask = .autoresizingMask
        meshTableView.addTableColumn(column)
        meshTableView.headerView = nil
        meshTableView.dataSource = self
        meshTableView.delegate = self
        meshTableView.allowsTypeSelect = false
        meshTableView.allowsEmptySelection = true
        meshTableView.rowHeight = 18
        meshTableView.intercellSpacing = NSSize(width: 6, height: 2)
    }

    private func configureScrollViews() {
        meshScrollView.documentView = meshTableView
        meshScrollView.hasVerticalScroller = true
        meshScrollView.drawsBackground = false
        meshScrollView.translatesAutoresizingMaskIntoConstraints = false
        meshScrollView.setContentHuggingPriority(.defaultLow, for: .vertical)
        meshScrollView.setContentCompressionResistancePriority(.defaultLow, for: .vertical)

        scrollView.documentView = textView
        scrollView.hasVerticalScroller = true
        scrollView.drawsBackground = false
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.setContentHuggingPriority(.defaultLow, for: .vertical)
        scrollView.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
    }

    private func configureLogContainer() {
        let searchRow = NSStackView(views: [searchField, searchNavigationControl, matchCountLabel])
        searchRow.orientation = .horizontal
        searchRow.spacing = 8
        searchRow.alignment = .centerY
        searchRow.translatesAutoresizingMaskIntoConstraints = false

        logStackView.orientation = .vertical
        logStackView.alignment = .leading
        logStackView.spacing = 8
        logStackView.translatesAutoresizingMaskIntoConstraints = false

        logContainerView.translatesAutoresizingMaskIntoConstraints = false
        logContainerView.addSubview(logStackView)

        logStackView.addArrangedSubview(searchRow)
        logStackView.addArrangedSubview(scrollView)

        NSLayoutConstraint.activate([
            logStackView.leadingAnchor.constraint(equalTo: logContainerView.leadingAnchor),
            logStackView.trailingAnchor.constraint(equalTo: logContainerView.trailingAnchor),
            logStackView.topAnchor.constraint(equalTo: logContainerView.topAnchor),
            logStackView.bottomAnchor.constraint(equalTo: logContainerView.bottomAnchor),
        ])

        for view in logStackView.arrangedSubviews {
            view.translatesAutoresizingMaskIntoConstraints = false
            view.widthAnchor.constraint(equalTo: logStackView.widthAnchor).isActive = true
        }
    }

    private func configureSectionContainers() {
        configureSectionView(
            meshSectionView,
            headerButton: meshSectionHeaderButton,
            action: #selector(onMeshSectionHeaderClicked),
            bodyView: meshScrollView
        )
        configureSectionView(
            logSectionView,
            headerButton: logSectionHeaderButton,
            action: #selector(onLogSectionHeaderClicked),
            bodyView: logContainerView
        )
    }

    private func configureSectionView(
        _ sectionView: NSStackView,
        headerButton: NSButton,
        action: Selector,
        bodyView: NSView
    ) {
        sectionView.orientation = .vertical
        sectionView.alignment = .leading
        sectionView.spacing = 6
        sectionView.translatesAutoresizingMaskIntoConstraints = false
        sectionView.detachesHiddenViews = true
        sectionView.setContentHuggingPriority(.defaultLow, for: .vertical)
        sectionView.setContentCompressionResistancePriority(.defaultLow, for: .vertical)

        headerButton.target = self
        headerButton.action = action
        headerButton.isBordered = false
        headerButton.font = NSFont.systemFont(ofSize: 11, weight: .semibold)
        headerButton.alignment = .left
        headerButton.translatesAutoresizingMaskIntoConstraints = false
        headerButton.heightAnchor.constraint(equalToConstant: Self.sectionHeaderHeight).isActive = true

        sectionView.addArrangedSubview(headerButton)
        sectionView.addArrangedSubview(bodyView)

        for view in sectionView.arrangedSubviews {
            view.translatesAutoresizingMaskIntoConstraints = false
            view.widthAnchor.constraint(equalTo: sectionView.widthAnchor).isActive = true
        }
    }

    private func configureSplitView() {
        splitView.translatesAutoresizingMaskIntoConstraints = false
        splitView.minTopSizePt = 120
        splitView.minBottomSizePt = 200
        splitView.collapsedTopSizePt = Self.sectionHeaderHeight
        splitView.collapsedBottomSizePt = Self.sectionHeaderHeight
        splitView.onExpandedTopRatioChanged = { [weak self] ratio in
            guard let self else { return }
            var state = self.layoutState.getPreviewPanelLayout(source: self.previewSource)
            guard abs(state.expandedTopRatio - ratio) > 0.0001 else { return }
            state.expandedTopRatio = ratio
            self.layoutState.setPreviewPanelLayout(state, source: self.previewSource)
        }
        splitView.setTopContentView(meshSectionView)
        splitView.setBottomContentView(logSectionView)
        splitView.setContentHuggingPriority(NSLayoutConstraint.Priority.defaultLow, for: .vertical)
        splitView.setContentCompressionResistancePriority(NSLayoutConstraint.Priority.defaultLow, for: .vertical)
    }

    private func bindSharedPreviewObservers() {
        guard !didBindSharedObservers else { return }
        didBindSharedObservers = true

        switch previewSource {
        case .glb:
            tools.onGlbPreviewLogTextChanged = { [weak self] text in
                DispatchQueue.main.async {
                    self?.setLogText(text)
                }
            }
            tools.onGlbPreviewMeshListChanged = { [weak self] list in
                DispatchQueue.main.async {
                    self?.meshList = list
                    self?.meshTableView.reloadData()
                    self?.syncMeshSelectionUI()
                }
            }
            tools.onGlbPreviewSelectedMeshResourceChanged = { [weak self] resource in
                DispatchQueue.main.async {
                    self?.selectedMeshResource = resource
                    self?.syncMeshSelectionUI()
                }
            }
        case .fbx:
            tools.onFbxImportLogTextChanged = { [weak self] text in
                DispatchQueue.main.async {
                    self?.setLogText(text)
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
        }
    }

    private func unbindSharedPreviewObservers() {
        guard didBindSharedObservers else { return }
        didBindSharedObservers = false

        switch previewSource {
        case .glb:
            if tools.onGlbPreviewLogTextChanged != nil {
                tools.onGlbPreviewLogTextChanged = nil
            }
            if tools.onGlbPreviewMeshListChanged != nil {
                tools.onGlbPreviewMeshListChanged = nil
            }
            if tools.onGlbPreviewSelectedMeshResourceChanged != nil {
                tools.onGlbPreviewSelectedMeshResourceChanged = nil
            }
        case .fbx:
            if tools.onFbxImportLogTextChanged != nil {
                tools.onFbxImportLogTextChanged = nil
            }
            if tools.onFbxPreviewMeshListChanged != nil {
                tools.onFbxPreviewMeshListChanged = nil
            }
            if tools.onFbxPreviewSelectedMeshResourceChanged != nil {
                tools.onFbxPreviewSelectedMeshResourceChanged = nil
            }
        }
    }

    private func reloadSharedPreviewState() {
        setLogText(tools.getPreviewLogText(source: previewSource))
        meshList = tools.getPreviewMeshList(source: previewSource)
        selectedMeshResource = tools.getPreviewSelectedMeshResource(source: previewSource)
        meshTableView.reloadData()
        syncMeshSelectionUI()
    }

    private func applyPreviewPanelLayoutState() {
        let state = layoutState.getPreviewPanelLayout(source: previewSource)
        meshScrollView.isHidden = !state.isMeshSectionExpanded
        logContainerView.isHidden = !state.isLogSectionExpanded
        splitView.applyPaneState(
            topCollapsed: !state.isMeshSectionExpanded,
            bottomCollapsed: !state.isLogSectionExpanded,
            expandedTopRatio: state.expandedTopRatio
        )
        updateSectionHeaderTitles(state: state)
    }

    private func updateSectionHeaderTitles(state: MotionEditorLayoutState.PreviewPanelLayoutState) {
        meshSectionHeaderButton.title = state.isMeshSectionExpanded ? "v Meshes" : "> Meshes"
        logSectionHeaderButton.title = state.isLogSectionExpanded ? "v Logs" : "> Logs"
        meshSectionHeaderButton.toolTip = state.isMeshSectionExpanded ? "Collapse mesh list" : "Expand mesh list"
        logSectionHeaderButton.toolTip = state.isLogSectionExpanded ? "Collapse logs" : "Expand logs"
    }

    private func toggleSectionLayout(isMeshSection: Bool) {
        let beforeState = layoutState.getPreviewPanelLayout(source: previewSource)
        var state = beforeState
        if isMeshSection {
            let next = !state.isMeshSectionExpanded
            state.isMeshSectionExpanded = next
            layoutState.setPreviewPanelLayout(state, source: previewSource)
            applyPreviewPanelLayoutState()
            statusLabel.stringValue = panelSectionStatusText(
                expanded: next,
                expandedText: "Meshes expanded.",
                collapsedText: "Meshes collapsed."
            )
            logSectionToggleDiagnostics(
                sectionName: "mesh",
                beforeState: beforeState,
                requestedState: state
            )
            return
        }

        let next = !state.isLogSectionExpanded
        state.isLogSectionExpanded = next
        layoutState.setPreviewPanelLayout(state, source: previewSource)
        applyPreviewPanelLayoutState()
        statusLabel.stringValue = panelSectionStatusText(
            expanded: next,
            expandedText: "Logs expanded.",
            collapsedText: "Logs collapsed."
        )
        logSectionToggleDiagnostics(
            sectionName: "log",
            beforeState: beforeState,
            requestedState: state
        )
    }

    private func panelSectionStatusText(
        expanded: Bool,
        expandedText: String,
        collapsedText: String
    ) -> String {
        let state = layoutState.getPreviewPanelLayout(source: previewSource)
        if !state.isMeshSectionExpanded && !state.isLogSectionExpanded {
            return "All sections collapsed."
        }
        return expanded ? expandedText : collapsedText
    }

    private func logSectionToggleDiagnostics(
        sectionName: String,
        beforeState: MotionEditorLayoutState.PreviewPanelLayoutState,
        requestedState: MotionEditorLayoutState.PreviewPanelLayoutState
    ) {
        layoutSubtreeIfNeeded()
        let appliedState = layoutState.getPreviewPanelLayout(source: previewSource)
        tools.appendPreviewLogLine(
            """
            [PreviewSectionToggleDiag] source=\(previewSource.rawValue) section=\(sectionName) before{mesh=\(beforeState.isMeshSectionExpanded) log=\(beforeState.isLogSectionExpanded) ratio=\(fmtScalar(beforeState.expandedTopRatio))} requested{mesh=\(requestedState.isMeshSectionExpanded) log=\(requestedState.isLogSectionExpanded) ratio=\(fmtScalar(requestedState.expandedTopRatio))} applied{mesh=\(appliedState.isMeshSectionExpanded) log=\(appliedState.isLogSectionExpanded) ratio=\(fmtScalar(appliedState.expandedTopRatio))}
            \(layoutDiagnosticsLines(reason: "toggle:\(sectionName)"))
            """,
            source: previewSource
        )
    }

    private func logAutomaticLayoutDiagnostics(reason: String, force: Bool) {
        guard didInstallCommonUI else { return }
        let signature = layoutDiagnosticsSignature()
        if !force, signature == lastLayoutDiagnosticsSignature {
            return
        }
        lastLayoutDiagnosticsSignature = signature
        tools.appendPreviewLogLine(
            """
            [PreviewSectionAutoLayoutDiag] source=\(previewSource.rawValue) reason=\(reason)
            \(layoutDiagnosticsLines(reason: reason))
            """,
            source: previewSource
        )
    }

    private func layoutDiagnosticsLines(reason: String) -> String {
        """
        [PreviewSectionLayoutDiag] source=\(previewSource.rawValue) reason=\(reason) panelBounds=\(fmtRect(bounds)) effect=\(fmtRect(effectView.frame)) contentStack=\(fmtRect(contentStack.frame)) split=\(fmtRect(splitView.frame)) splitState{\(splitView.debugLayoutSummary())}
        [PreviewSectionLayoutDiag] source=\(previewSource.rawValue) reason=\(reason) splitTopHost.panel=\(fmtRectInSelf(splitView.topHostView)) splitBottomHost.panel=\(fmtRectInSelf(splitView.bottomHostView))
        [PreviewSectionLayoutDiag] source=\(previewSource.rawValue) reason=\(reason) meshHeader.title=\"\(meshSectionHeaderButton.title)\" hidden=\(meshSectionHeaderButton.isHidden) alpha=\(fmtScalar(meshSectionHeaderButton.alphaValue)) panel=\(fmtRectInSelf(meshSectionHeaderButton)) meshSection.panel=\(fmtRectInSelf(meshSectionView)) meshHidden=\(meshScrollView.isHidden) meshBody.panel=\(fmtRectInSelf(meshScrollView))
        [PreviewSectionLayoutDiag] source=\(previewSource.rawValue) reason=\(reason) logHeader.title=\"\(logSectionHeaderButton.title)\" hidden=\(logSectionHeaderButton.isHidden) alpha=\(fmtScalar(logSectionHeaderButton.alphaValue)) panel=\(fmtRectInSelf(logSectionHeaderButton)) logSection.panel=\(fmtRectInSelf(logSectionView)) logHidden=\(logContainerView.isHidden) logBody.panel=\(fmtRectInSelf(logContainerView))
        """
    }

    private func layoutDiagnosticsSignature() -> String {
        [
            fmtRect(bounds),
            fmtRect(effectView.frame),
            fmtRect(contentStack.frame),
            fmtRect(splitView.frame),
            fmtRectInSelf(splitView.topHostView),
            fmtRectInSelf(splitView.bottomHostView),
            fmtRectInSelf(meshSectionHeaderButton),
            fmtRectInSelf(logSectionHeaderButton),
            fmtRectInSelf(meshScrollView),
            fmtRectInSelf(logContainerView),
            meshSectionHeaderButton.title,
            logSectionHeaderButton.title,
            String(meshScrollView.isHidden),
            String(logContainerView.isHidden),
            splitView.debugLayoutSummary(),
        ].joined(separator: "|")
    }

    private func fmtRect(_ rect: CGRect) -> String {
        "{x=\(fmtScalar(rect.origin.x)) y=\(fmtScalar(rect.origin.y)) w=\(fmtScalar(rect.size.width)) h=\(fmtScalar(rect.size.height))}"
    }

    private func fmtRectInSelf(_ view: NSView) -> String {
        fmtRect(convert(view.bounds, from: view))
    }

    private func fmtScalar(_ value: CGFloat) -> String {
        String(format: "%.1f", Double(value))
    }

    func controlTextDidChange(_ obj: Notification) {
        guard obj.object as AnyObject? === searchField else { return }
        searchNavigator.setQuery(searchField.stringValue)
        let scrollMode: LogScrollMode = searchNavigator.isSearchActive ? .scrollToActiveMatch : .scrollToEnd
        refreshLogPresentation(scrollMode: scrollMode)
    }

    @objc private func onSearchNavigationClicked(_ sender: NSSegmentedControl) {
        defer { sender.selectedSegment = -1 }

        let didMove: Bool
        switch sender.selectedSegment {
        case 0:
            didMove = searchNavigator.movePrevious()
        case 1:
            didMove = searchNavigator.moveNext()
        default:
            didMove = false
        }

        if didMove {
            refreshLogPresentation(scrollMode: .scrollToActiveMatch)
        }
    }

    private func refreshLogPresentation(scrollMode: LogScrollMode) {
        let snapshot = searchNavigator.snapshot
        let attributed = NSMutableAttributedString(
            string: snapshot.text,
            attributes: baseLogAttributes()
        )
        for range in snapshot.matchRanges {
            attributed.addAttributes(searchHighlightAttributes(), range: range)
        }
        if let activeRange = snapshot.activeRange {
            attributed.addAttributes(activeMatchHighlightAttributes(), range: activeRange)
        }

        if let textStorage = textView.textStorage {
            textStorage.setAttributedString(attributed)
        } else {
            textView.string = snapshot.text
        }
        updateSearchNavigationUI(snapshot: snapshot)

        if let container = textView.textContainer, let layoutManager = textView.layoutManager {
            layoutManager.ensureLayout(for: container)
        }

        switch scrollMode {
        case .scrollToEnd:
            textView.scrollToEndOfDocument(nil)
        case .preservePosition:
            break
        case .scrollToActiveMatch:
            scrollToActiveMatch(range: snapshot.preferredScrollRange)
        }
    }

    private func baseLogAttributes() -> [NSAttributedString.Key: Any] {
        [
            .font: NSFont.monospacedSystemFont(ofSize: 11, weight: .regular),
            .foregroundColor: NSColor.labelColor,
        ]
    }

    private func searchHighlightAttributes() -> [NSAttributedString.Key: Any] {
        [
            .backgroundColor: NSColor.systemYellow.withAlphaComponent(0.35),
        ]
    }

    private func activeMatchHighlightAttributes() -> [NSAttributedString.Key: Any] {
        [
            .backgroundColor: NSColor.systemOrange.withAlphaComponent(0.55),
        ]
    }

    private func updateSearchNavigationUI(snapshot: MotionEditorLogSearchNavigator_macOS.Snapshot) {
        matchCountLabel.stringValue = snapshot.countText
        searchNavigationControl.setEnabled(snapshot.canMovePrevious, forSegment: 0)
        searchNavigationControl.setEnabled(snapshot.canMoveNext, forSegment: 1)
    }

    private func scrollToActiveMatch(range: NSRange?) {
        if let range {
            textView.scrollRangeToVisible(range)
        }
    }

    private func syncMeshSelectionUI() {
        guard let selectedMeshResource,
              let index = meshList.firstIndex(where: { $0.meshResource == selectedMeshResource }) else {
            if meshTableView.selectedRow >= 0 {
                meshTableView.deselectAll(nil)
            }
            return
        }
        if meshTableView.selectedRow != index {
            meshTableView.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
            meshTableView.scrollRowToVisible(index)
        }
    }
}

#endif
