#if os(macOS)
import AppKit

class MotionEditorSearchablePreviewPanelBase_macOS: NSView, NSTableViewDataSource, NSTableViewDelegate {
    let tools: MotionEditorToolState
    let previewSource: MotionEditorToolState.PreviewSource

    var onRequestClose: (() -> Void)?

    let statusLabel = NSTextField(labelWithString: "")
    let textView = NSTextView()
    let scrollView = NSScrollView()
    let meshTableView = NSTableView()
    let meshScrollView = NSScrollView()
    let splitView = VerticalSplitContainerView_macOS()

    private let effectView = NSVisualEffectView()
    private let contentStack = NSStackView()
    private var meshList: [MotionEditorToolState.PreviewMeshListItem] = []
    private var selectedMeshResource: RenderMeshResource? = nil
    private var lastScrollWidth: CGFloat = -1
    private var didInstallCommonUI = false
    private var didBindSharedObservers = false

    init(
        tools: MotionEditorToolState,
        previewSource: MotionEditorToolState.PreviewSource
    ) {
        self.tools = tools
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
    }

    final func makeActionButton(title: String, action: Selector) -> NSButton {
        let button = NSButton(title: title, target: self, action: action)
        button.bezelStyle = .texturedRounded
        button.font = NSFont.systemFont(ofSize: 11, weight: .semibold)
        return button
    }

    final func setLogText(_ text: String) {
        textView.string = text
        if let container = textView.textContainer, let layoutManager = textView.layoutManager {
            layoutManager.ensureLayout(for: container)
        }
        textView.scrollToEndOfDocument(nil)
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
        configureMeshTableView()
        configureScrollViews()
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

        scrollView.documentView = textView
        scrollView.hasVerticalScroller = true
        scrollView.drawsBackground = false
        scrollView.translatesAutoresizingMaskIntoConstraints = false
    }

    private func configureSplitView() {
        splitView.translatesAutoresizingMaskIntoConstraints = false
        splitView.minTopSizePt = 120
        splitView.minBottomSizePt = 200
        splitView.topRatio = 0.40
        splitView.setTopContentView(meshScrollView)
        splitView.setBottomContentView(scrollView)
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
