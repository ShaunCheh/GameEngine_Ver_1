#if os(iOS) || os(visionOS)
import UIKit

final class MotionEditorFbxImportPanelView_iOS: UIView {
    private let tools: MotionEditorToolState

    var onRequestClose: (() -> Void)?

    private let textView = UITextView()
    private let statusLabel = UILabel()

    init(tools: MotionEditorToolState) {
        self.tools = tools
        super.init(frame: .zero)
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

        textView.isEditable = false
        textView.isSelectable = true
        textView.isScrollEnabled = true
        textView.alwaysBounceVertical = true
        textView.backgroundColor = .clear
        textView.textColor = .label
        textView.textContainerInset = UIEdgeInsets(top: 10, left: 10, bottom: 10, right: 10)
        textView.font = .monospacedSystemFont(ofSize: 11, weight: .regular)

        let stack = UIStackView(arrangedSubviews: [title, row, statusLabel, textView])
        stack.axis = .vertical
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        blur.contentView.addSubview(stack)

        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: blur.contentView.leadingAnchor, constant: 12),
            stack.trailingAnchor.constraint(equalTo: blur.contentView.trailingAnchor, constant: -12),
            stack.topAnchor.constraint(equalTo: blur.contentView.topAnchor, constant: 12),
            stack.bottomAnchor.constraint(equalTo: blur.contentView.bottomAnchor, constant: -12),
            textView.heightAnchor.constraint(greaterThanOrEqualToConstant: 180),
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
        tools.appendFbxImportLogLine("[UI] enqueue fbxImportClearLog")
        tools.enqueue(.fbxImportClearLog)
        statusLabel.text = "Cleared."
    }

    @objc private func onCopyTapped() {
        UIPasteboard.general.string = textView.text
        statusLabel.text = "Copied."
    }

    @objc private func onCloseTapped() {
        onRequestClose?()
    }
}

#endif

