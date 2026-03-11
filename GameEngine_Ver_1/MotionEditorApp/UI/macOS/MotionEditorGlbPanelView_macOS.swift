#if os(macOS)
import AppKit

final class MotionEditorGlbPanelView_macOS: NSView, NSTableViewDataSource, NSTableViewDelegate {
    private let tools: MotionEditorToolState

    var onRequestClose: (() -> Void)?

    private let statusLabel = NSTextField(labelWithString: "")
    private let textView = NSTextView()
    private let scrollView = NSScrollView()
    private let meshTableView = NSTableView()
    private let meshScrollView = NSScrollView()
    private var meshList: [MotionEditorToolState.PreviewMeshListItem] = []
    private var selectedMeshResource: RenderMeshResource? = nil
    private var lastScrollWidth: CGFloat = -1

    init(tools: MotionEditorToolState) {
        self.tools = tools
        super.init(frame: .zero)
        wantsLayer = true
        buildUI()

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

        setLogText(tools.getPreviewLogText(source: .glb))
        meshList = tools.getPreviewMeshList(source: .glb)
        selectedMeshResource = tools.getPreviewSelectedMeshResource(source: .glb)
        meshTableView.reloadData()
        syncMeshSelectionUI()
        statusLabel.stringValue = "GLB character overview."
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        if tools.onGlbPreviewLogTextChanged != nil {
            tools.onGlbPreviewLogTextChanged = nil
        }
        if tools.onGlbPreviewMeshListChanged != nil {
            tools.onGlbPreviewMeshListChanged = nil
        }
        if tools.onGlbPreviewSelectedMeshResourceChanged != nil {
            tools.onGlbPreviewSelectedMeshResourceChanged = nil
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

        let title = NSTextField(labelWithString: "GLB")
        title.font = NSFont.systemFont(ofSize: 12, weight: .semibold)

        statusLabel.stringValue = " "
        statusLabel.font = NSFont.systemFont(ofSize: 11, weight: .regular)
        statusLabel.textColor = .secondaryLabelColor

        let btnClear = makeButton(title: "Clear", action: #selector(onClearClicked))
        let btnCopy = makeButton(title: "Copy All", action: #selector(onCopyClicked))
        let btnClose = makeButton(title: "Close", action: #selector(onCloseClicked))

        let row = NSStackView(views: [btnClear, btnCopy, btnClose])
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

        let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("GLBMeshCol"))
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
        stack.addArrangedSubview(statusLabel)
        stack.addArrangedSubview(split)

        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: effect.leadingAnchor, constant: 12),
            stack.trailingAnchor.constraint(equalTo: effect.trailingAnchor, constant: -12),
            stack.topAnchor.constraint(equalTo: effect.topAnchor, constant: 12),
            stack.bottomAnchor.constraint(equalTo: effect.bottomAnchor, constant: -12),
        ])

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

    func numberOfRows(in tableView: NSTableView) -> Int {
        meshList.count
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let id = NSUserInterfaceItemIdentifier("GLBMeshCell")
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
            tools.setPreviewSelectedMeshResource(item.meshResource, source: .glb)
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
}

#endif
