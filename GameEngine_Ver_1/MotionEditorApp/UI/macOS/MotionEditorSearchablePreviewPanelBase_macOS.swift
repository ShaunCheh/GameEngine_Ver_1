#if os(macOS)
import AppKit

class MotionEditorSearchablePreviewPanelBase_macOS: NSView, NSTableViewDataSource, NSTableViewDelegate, NSTextFieldDelegate, NSSearchFieldDelegate {
    let tools: MotionEditorToolState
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
    private let logContainerView = NSView()
    private let logStackView = NSStackView()
    private var meshList: [MotionEditorToolState.PreviewMeshListItem] = []
    private var selectedMeshResource: RenderMeshResource? = nil
    private var lastScrollWidth: CGFloat = -1
    private var didInstallCommonUI = false
    private var didBindSharedObservers = false
    private var logText: String = ""
    private var searchQuery: String = ""
    private var matchRanges: [NSRange] = []
    private var activeMatchIndex: Int? = nil

    private enum LogScrollMode {
        case scrollToEnd
        case preservePosition
        case scrollToActiveMatch
    }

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
        let oldMatchRanges = matchRanges
        let oldActiveMatchIndex = activeMatchIndex
        logText = text
        if searchQuery.isEmpty {
            refreshLogPresentation(scrollMode: .scrollToEnd)
            return
        }

        let newMatchRanges = matchRanges(in: logText, query: searchQuery)
        activeMatchIndex = remapActiveMatchIndexAfterLogUpdate(
            oldMatchRanges: oldMatchRanges,
            oldActiveMatchIndex: oldActiveMatchIndex,
            newMatchRanges: newMatchRanges
        )
        refreshLogPresentation(
            scrollMode: .preservePosition,
            precomputedMatchRanges: newMatchRanges
        )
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
        configureSearchUI()
        configureMeshTableView()
        configureScrollViews()
        configureLogContainer()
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
        updateSearchNavigationUI()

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

        scrollView.documentView = textView
        scrollView.hasVerticalScroller = true
        scrollView.drawsBackground = false
        scrollView.translatesAutoresizingMaskIntoConstraints = false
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

    private func configureSplitView() {
        splitView.translatesAutoresizingMaskIntoConstraints = false
        splitView.minTopSizePt = 120
        splitView.minBottomSizePt = 200
        splitView.topRatio = 0.40
        splitView.setTopContentView(meshScrollView)
        splitView.setBottomContentView(logContainerView)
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

    func controlTextDidChange(_ obj: Notification) {
        guard obj.object as AnyObject? === searchField else { return }
        searchQuery = searchField.stringValue
        activeMatchIndex = searchQuery.isEmpty ? nil : 0
        let scrollMode: LogScrollMode = searchQuery.isEmpty ? .scrollToEnd : .scrollToActiveMatch
        refreshLogPresentation(scrollMode: scrollMode)
    }

    @objc private func onSearchNavigationClicked(_ sender: NSSegmentedControl) {
        defer { sender.selectedSegment = -1 }

        switch sender.selectedSegment {
        case 0:
            moveToPreviousMatch()
        case 1:
            moveToNextMatch()
        default:
            break
        }
    }

    private func refreshLogPresentation(
        scrollMode: LogScrollMode,
        precomputedMatchRanges: [NSRange]? = nil
    ) {
        let attributed = NSMutableAttributedString(
            string: logText,
            attributes: baseLogAttributes()
        )
        matchRanges = precomputedMatchRanges ?? matchRanges(in: logText, query: searchQuery)
        normalizeActiveMatchIndex()
        for range in matchRanges {
            attributed.addAttributes(searchHighlightAttributes(), range: range)
        }
        if let activeRange = currentMatchRange() {
            attributed.addAttributes(activeMatchHighlightAttributes(), range: activeRange)
        }

        if let textStorage = textView.textStorage {
            textStorage.setAttributedString(attributed)
        } else {
            textView.string = logText
        }
        updateSearchNavigationUI()

        if let container = textView.textContainer, let layoutManager = textView.layoutManager {
            layoutManager.ensureLayout(for: container)
        }

        switch scrollMode {
        case .scrollToEnd:
            textView.scrollToEndOfDocument(nil)
        case .preservePosition:
            break
        case .scrollToActiveMatch:
            scrollToActiveMatch()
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

    private func matchRanges(in text: String, query: String) -> [NSRange] {
        guard !query.isEmpty else { return [] }

        let nsText = text as NSString
        var searchRange = NSRange(location: 0, length: nsText.length)
        var ranges: [NSRange] = []

        while searchRange.length > 0 {
            let found = nsText.range(
                of: query,
                options: [.caseInsensitive, .literal],
                range: searchRange
            )
            if found.location == NSNotFound { break }
            ranges.append(found)

            let nextLocation = found.location + max(found.length, 1)
            if nextLocation >= nsText.length { break }
            searchRange = NSRange(location: nextLocation, length: nsText.length - nextLocation)
        }

        return ranges
    }

    private func updateSearchNavigationUI() {
        let count = matchRanges.count
        if count > 0, let activeMatchIndex {
            matchCountLabel.stringValue = "\(activeMatchIndex + 1) / \(count)"
        } else {
            matchCountLabel.stringValue = count == 1 ? "1 match" : "\(count) matches"
        }

        let hasMatches = count > 0
        let active = activeMatchIndex ?? 0
        searchNavigationControl.setEnabled(hasMatches && active > 0, forSegment: 0)
        searchNavigationControl.setEnabled(hasMatches && active < (count - 1), forSegment: 1)
    }

    private func normalizeActiveMatchIndex() {
        guard !matchRanges.isEmpty else {
            activeMatchIndex = nil
            return
        }

        if let activeMatchIndex {
            self.activeMatchIndex = min(max(activeMatchIndex, 0), matchRanges.count - 1)
        } else if !searchQuery.isEmpty {
            activeMatchIndex = 0
        }
    }

    private func currentMatchRange() -> NSRange? {
        guard let activeMatchIndex,
              matchRanges.indices.contains(activeMatchIndex) else {
            return nil
        }
        return matchRanges[activeMatchIndex]
    }

    private func scrollToActiveMatch() {
        if let activeRange = currentMatchRange() {
            textView.scrollRangeToVisible(activeRange)
        }
    }

    private func moveToPreviousMatch() {
        guard let activeMatchIndex, activeMatchIndex > 0 else { return }
        self.activeMatchIndex = activeMatchIndex - 1
        refreshLogPresentation(scrollMode: .scrollToActiveMatch)
    }

    private func moveToNextMatch() {
        guard let activeMatchIndex,
              activeMatchIndex < (matchRanges.count - 1) else { return }
        self.activeMatchIndex = activeMatchIndex + 1
        refreshLogPresentation(scrollMode: .scrollToActiveMatch)
    }

    // Log updates are append-only with optional head trimming, so we can
    // preserve the active match by aligning the old match suffix with the
    // new match prefix and remapping the active index through that overlap.
    private func remapActiveMatchIndexAfterLogUpdate(
        oldMatchRanges: [NSRange],
        oldActiveMatchIndex: Int?,
        newMatchRanges: [NSRange]
    ) -> Int? {
        guard !newMatchRanges.isEmpty else { return nil }
        guard let oldActiveMatchIndex,
              oldMatchRanges.indices.contains(oldActiveMatchIndex) else {
            return nil
        }
        guard let removedPrefixMatchCount = removedPrefixMatchCountAfterLogUpdate(
            oldMatchRanges: oldMatchRanges,
            newMatchRanges: newMatchRanges
        ) else {
            return min(max(oldActiveMatchIndex, 0), newMatchRanges.count - 1)
        }

        if oldActiveMatchIndex < removedPrefixMatchCount {
            return 0
        }

        let remappedIndex = oldActiveMatchIndex - removedPrefixMatchCount
        if newMatchRanges.indices.contains(remappedIndex) {
            return remappedIndex
        }
        return min(max(remappedIndex, 0), newMatchRanges.count - 1)
    }

    private func removedPrefixMatchCountAfterLogUpdate(
        oldMatchRanges: [NSRange],
        newMatchRanges: [NSRange]
    ) -> Int? {
        guard !oldMatchRanges.isEmpty else { return 0 }

        var bestRemovedCount: Int? = nil
        var bestOverlapCount: Int = -1

        for removedCount in 0...oldMatchRanges.count {
            let overlapCount = oldMatchRanges.count - removedCount
            if overlapCount == 0 {
                if bestRemovedCount == nil {
                    bestRemovedCount = removedCount
                    bestOverlapCount = 0
                }
                continue
            }
            guard overlapCount <= newMatchRanges.count else { continue }

            let delta = newMatchRanges[0].location - oldMatchRanges[removedCount].location
            var isValidOverlap = true
            for offset in 0..<overlapCount {
                let oldRange = oldMatchRanges[removedCount + offset]
                let newRange = newMatchRanges[offset]
                if oldRange.length != newRange.length ||
                    (oldRange.location + delta) != newRange.location {
                    isValidOverlap = false
                    break
                }
            }

            if isValidOverlap && overlapCount > bestOverlapCount {
                bestRemovedCount = removedCount
                bestOverlapCount = overlapCount
            }
        }

        return bestRemovedCount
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
