#if os(macOS)
import AppKit

final class MotionEditorFbxImportPanelView_macOS: NSView {
    private let tools: MotionEditorToolState

    var onRequestClose: (() -> Void)?

    private let statusLabel = NSTextField(labelWithString: "")
    private let textView = NSTextView()
    private let scrollView = NSScrollView()
    private var lastScrollWidth: CGFloat = -1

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
        setLogText(tools.getFbxImportLogText())
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        if tools.onFbxImportLogTextChanged != nil {
            tools.onFbxImportLogTextChanged = nil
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

        let btnRun = makeButton(title: "Run (2A.fbx)", action: #selector(onRunClicked))
        let btnClear = makeButton(title: "Clear", action: #selector(onClearClicked))
        let btnCopy = makeButton(title: "Copy All", action: #selector(onCopyClicked))
        let btnClose = makeButton(title: "Close", action: #selector(onCloseClicked))

        let row = NSStackView(views: [btnRun, btnClear, btnCopy, btnClose])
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

        scrollView.documentView = textView
        scrollView.hasVerticalScroller = true
        scrollView.drawsBackground = false
        scrollView.translatesAutoresizingMaskIntoConstraints = false

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        effect.addSubview(stack)

        stack.addArrangedSubview(title)
        stack.addArrangedSubview(row)
        stack.addArrangedSubview(statusLabel)
        stack.addArrangedSubview(scrollView)

        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: effect.leadingAnchor, constant: 12),
            stack.trailingAnchor.constraint(equalTo: effect.trailingAnchor, constant: -12),
            stack.topAnchor.constraint(equalTo: effect.topAnchor, constant: 12),
            stack.bottomAnchor.constraint(equalTo: effect.bottomAnchor, constant: -12),
            scrollView.heightAnchor.constraint(greaterThanOrEqualToConstant: 200),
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

    @objc private func onClearClicked() {
        tools.appendFbxImportLogLine("[UI] enqueue fbxImportClearLog")
        tools.enqueue(.fbxImportClearLog)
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
}

#endif

