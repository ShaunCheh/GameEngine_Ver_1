#if os(macOS)
import AppKit

final class MotionEditorMeshPanelView_macOS: NSView {
    private let tools: MotionEditorToolState

    var onRequestClose: (() -> Void)?

    private let sourceLabel = NSTextField(labelWithString: "")
    private let noteLabel = NSTextField(labelWithString: "Applies to the current preview source.")
    private let statusLabel = NSTextField(labelWithString: "")
    private let shadingLabel = NSTextField(labelWithString: "Shading")
    private let shadingPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let lightingLabel = NSTextField(labelWithString: "Lighting")
    private let lightingPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let cullingCheck = NSButton(checkboxWithTitle: "Backface Culling", target: nil, action: nil)

    init(tools: MotionEditorToolState) {
        self.tools = tools
        super.init(frame: .zero)
        wantsLayer = true
        buildUI()

        tools.onActivePreviewSourceChanged = { [weak self] source in
            DispatchQueue.main.async {
                guard let self else { return }
                self.setSourceUI(source)
                self.setDisplayUI(self.tools.getPreviewDisplayState(source: source))
            }
        }
        tools.onPreviewDisplayStateChanged = { [weak self] source, state in
            DispatchQueue.main.async {
                guard let self else { return }
                if self.tools.getActivePreviewSource() == source {
                    self.setSourceUI(source)
                    self.setDisplayUI(state)
                }
            }
        }

        let source = tools.getActivePreviewSource()
        setSourceUI(source)
        setDisplayUI(tools.getPreviewDisplayState(source: source))
        statusLabel.stringValue = " "
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        if tools.onActivePreviewSourceChanged != nil {
            tools.onActivePreviewSourceChanged = nil
        }
        if tools.onPreviewDisplayStateChanged != nil {
            tools.onPreviewDisplayStateChanged = nil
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

        let title = NSTextField(labelWithString: "Mesh")
        title.font = NSFont.systemFont(ofSize: 12, weight: .semibold)

        let btnClose = makeButton(title: "Close", action: #selector(onCloseClicked))
        let headerRow = NSStackView(views: [title, btnClose])
        headerRow.orientation = .horizontal
        headerRow.alignment = .centerY
        headerRow.spacing = 8
        headerRow.distribution = .fill
        title.setContentHuggingPriority(.defaultLow, for: .horizontal)
        btnClose.setContentHuggingPriority(.required, for: .horizontal)

        sourceLabel.font = NSFont.systemFont(ofSize: 11, weight: .semibold)
        noteLabel.font = NSFont.systemFont(ofSize: 11, weight: .regular)
        noteLabel.textColor = .secondaryLabelColor
        noteLabel.lineBreakMode = .byWordWrapping
        noteLabel.maximumNumberOfLines = 2
        statusLabel.font = NSFont.systemFont(ofSize: 11, weight: .regular)
        statusLabel.textColor = .secondaryLabelColor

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

        cullingCheck.target = self
        cullingCheck.action = #selector(onBackfaceCullingToggled)

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        effect.addSubview(stack)

        stack.addArrangedSubview(headerRow)
        stack.addArrangedSubview(sourceLabel)
        stack.addArrangedSubview(noteLabel)
        stack.addArrangedSubview(shadingRow)
        stack.addArrangedSubview(lightingRow)
        stack.addArrangedSubview(cullingCheck)
        stack.addArrangedSubview(statusLabel)

        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: effect.leadingAnchor, constant: 12),
            stack.trailingAnchor.constraint(equalTo: effect.trailingAnchor, constant: -12),
            stack.topAnchor.constraint(equalTo: effect.topAnchor, constant: 12),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: effect.bottomAnchor, constant: -12),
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

    @objc private func onCloseClicked() {
        onRequestClose?()
    }

    @objc private func onShadingChanged() {
        let mode: MotionEditorToolState.PreviewShadingMode = {
            switch shadingPopup.indexOfSelectedItem {
            case 1: return .solidFlat
            case 2: return .unlit
            case 3: return .matcap
            case 4: return .normalDebug
            default: return .solidSmooth
            }
        }()
        updateDisplayState(
            status: "Shading: \(shadingPopup.titleOfSelectedItem ?? "Solid Smooth")"
        ) { state in
            state.shadingMode = mode
        }
    }

    @objc private func onLightingChanged() {
        let preset: MotionEditorToolState.PreviewLightingPreset = {
            switch lightingPopup.indexOfSelectedItem {
            case 1: return .boostedHeadlight
            case 2: return .threePointPreview
            default: return .headlight
            }
        }()
        updateDisplayState(
            status: "Lighting: \(lightingPopup.titleOfSelectedItem ?? "Headlight")"
        ) { state in
            state.lightingPreset = preset
        }
    }

    @objc private func onBackfaceCullingToggled() {
        let on = (cullingCheck.state == .on)
        updateDisplayState(
            status: on ? "Backface culling enabled." : "Backface culling disabled."
        ) { state in
            state.backfaceCullingEnabled = on
        }
    }

    private func updateDisplayState(
        status: String,
        mutate: (inout MotionEditorToolState.PreviewDisplayState) -> Void
    ) {
        let source = tools.getActivePreviewSource()
        var state = tools.getPreviewDisplayState(source: source)
        mutate(&state)
        tools.setPreviewDisplayState(state, source: source)
        tools.enqueue(.previewDisplayStateCommit(source: source))
        statusLabel.stringValue = status
    }

    private func setSourceUI(_ source: MotionEditorToolState.PreviewSource) {
        sourceLabel.stringValue = "Active Source: \(source.rawValue.uppercased())"
    }

    private func setDisplayUI(_ state: MotionEditorToolState.PreviewDisplayState?) {
        guard let state else { return }
        let shadingIndex: Int = {
            switch state.shadingMode {
            case .solidSmooth: return 0
            case .solidFlat: return 1
            case .unlit: return 2
            case .matcap: return 3
            case .normalDebug: return 4
            }
        }()
        if shadingPopup.indexOfSelectedItem != shadingIndex {
            shadingPopup.selectItem(at: shadingIndex)
        }

        let lightingIndex: Int = {
            switch state.lightingPreset {
            case .headlight: return 0
            case .boostedHeadlight: return 1
            case .threePointPreview: return 2
            }
        }()
        if lightingPopup.indexOfSelectedItem != lightingIndex {
            lightingPopup.selectItem(at: lightingIndex)
        }

        cullingCheck.state = state.backfaceCullingEnabled ? .on : .off
    }
}

#endif
