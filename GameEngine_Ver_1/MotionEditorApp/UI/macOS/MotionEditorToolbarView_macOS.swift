#if os(macOS)
import AppKit

final class MotionEditorToolbarView_macOS: NSView {
    var onSelectTool: ((MotionEditorSidebarTool) -> Void)?

    private let fbxButton: NSButton = {
        let b = NSButton(title: "FBX", target: nil, action: nil)
        b.setButtonType(.toggle)
        b.bezelStyle = .texturedRounded
        b.font = NSFont.systemFont(ofSize: 11, weight: .semibold)
        b.translatesAutoresizingMaskIntoConstraints = false
        return b
    }()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        buildUI()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func setActiveTool(_ tool: MotionEditorSidebarTool?) {
        fbxButton.state = (tool == .fbx) ? .on : .off
    }

    private func buildUI() {
        let effect = NSVisualEffectView()
        effect.material = .hudWindow
        effect.blendingMode = .withinWindow
        effect.state = .active
        effect.translatesAutoresizingMaskIntoConstraints = false
        addSubview(effect)

        let separator = NSView()
        separator.wantsLayer = true
        separator.layer?.backgroundColor = NSColor.separatorColor.withAlphaComponent(0.9).cgColor
        separator.translatesAutoresizingMaskIntoConstraints = false
        effect.addSubview(separator)

        NSLayoutConstraint.activate([
            effect.leadingAnchor.constraint(equalTo: leadingAnchor),
            effect.trailingAnchor.constraint(equalTo: trailingAnchor),
            effect.topAnchor.constraint(equalTo: topAnchor),
            effect.bottomAnchor.constraint(equalTo: bottomAnchor),

            separator.trailingAnchor.constraint(equalTo: effect.trailingAnchor),
            separator.topAnchor.constraint(equalTo: effect.topAnchor),
            separator.bottomAnchor.constraint(equalTo: effect.bottomAnchor),
            separator.widthAnchor.constraint(equalToConstant: 1),
        ])

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        effect.addSubview(stack)

        fbxButton.target = self
        fbxButton.action = #selector(onFbxClicked(_:))
        stack.addArrangedSubview(fbxButton)

        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: effect.leadingAnchor, constant: 8),
            stack.trailingAnchor.constraint(equalTo: effect.trailingAnchor, constant: -8),
            stack.topAnchor.constraint(equalTo: effect.topAnchor, constant: 12),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: effect.bottomAnchor, constant: -12),
        ])
    }

    @objc private func onFbxClicked(_ sender: NSButton) {
        _ = sender
        onSelectTool?(.fbx)
    }
}

#endif
