#if os(macOS)
import AppKit

final class MotionEditorToolbarView_macOS: NSView {
    var onSelectTool: ((MotionEditorSidebarTool) -> Void)?

    private let gizmoButton = MotionEditorToolbarView_macOS.makeToolButton(
        title: "G",
        toolTip: "Gizmo"
    )

    private let glbButton: NSButton = {
        MotionEditorToolbarView_macOS.makeToolButton(title: "GLB", toolTip: "GLB")
    }()

    private let fbxButton: NSButton = {
        MotionEditorToolbarView_macOS.makeToolButton(title: "FBX", toolTip: "FBX")
    }()

    private let meshButton: NSButton = {
        MotionEditorToolbarView_macOS.makeToolButton(title: "Mesh", toolTip: "Mesh Display")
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
        gizmoButton.state = (tool == .gizmo) ? .on : .off
        glbButton.state = (tool == .glb) ? .on : .off
        fbxButton.state = (tool == .fbx) ? .on : .off
        meshButton.state = (tool == .mesh) ? .on : .off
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

        gizmoButton.target = self
        gizmoButton.action = #selector(onGizmoClicked(_:))
        stack.addArrangedSubview(gizmoButton)

        fbxButton.target = self
        fbxButton.action = #selector(onFbxClicked(_:))
        stack.addArrangedSubview(fbxButton)

        glbButton.target = self
        glbButton.action = #selector(onGlbClicked(_:))
        stack.addArrangedSubview(glbButton)

        meshButton.target = self
        meshButton.action = #selector(onMeshClicked(_:))
        stack.addArrangedSubview(meshButton)

        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: effect.leadingAnchor, constant: 8),
            stack.trailingAnchor.constraint(equalTo: effect.trailingAnchor, constant: -8),
            stack.topAnchor.constraint(equalTo: effect.topAnchor, constant: 12),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: effect.bottomAnchor, constant: -12),
        ])
    }

    private static func makeToolButton(title: String, toolTip: String) -> NSButton {
        let b = NSButton(title: title, target: nil, action: nil)
        b.setButtonType(.toggle)
        b.bezelStyle = .texturedRounded
        b.font = NSFont.systemFont(ofSize: 11, weight: .semibold)
        b.toolTip = toolTip
        b.translatesAutoresizingMaskIntoConstraints = false
        return b
    }

    @objc private func onGizmoClicked(_ sender: NSButton) {
        _ = sender
        onSelectTool?(.gizmo)
    }

    @objc private func onGlbClicked(_ sender: NSButton) {
        _ = sender
        onSelectTool?(.glb)
    }

    @objc private func onFbxClicked(_ sender: NSButton) {
        _ = sender
        onSelectTool?(.fbx)
    }

    @objc private func onMeshClicked(_ sender: NSButton) {
        _ = sender
        onSelectTool?(.mesh)
    }
}

#endif
