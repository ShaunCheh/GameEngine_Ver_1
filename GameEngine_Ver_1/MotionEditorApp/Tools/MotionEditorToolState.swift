import Foundation

final class MotionEditorToolState {
    enum SkeletonStyleMode: String, Equatable, CaseIterable {
        case legacyGreenRods
        case whiteRodsWithSpheres
    }

    enum FbxPreviewShadingMode: String, Equatable, CaseIterable {
        case solidSmooth
        case solidFlat
        case unlit
        case matcap
        case normalDebug
    }

    enum FbxPreviewLightingPreset: String, Equatable, CaseIterable {
        case headlight
        case boostedHeadlight
        case threePointPreview
    }

    enum PreviewSource: String, Equatable, CaseIterable {
        case glb
        case fbx
    }

    private let lock = NSLock()
    private var queue: [MotionEditorToolEvent] = []
    private var selectedJointIndex: Int? = nil
    private var bonePickingStrategy: MotionEditorBonePickingStrategy = .rayCappedCylinderA1
    private var gizmoFacingMode: RenderGizmoFacingMode = .screen
    private var gizmoFixedSizeEnabled: Bool = false
    private var gizmoFixedDiameterPx: Float = 160.0
    private var skeletonStyleMode: SkeletonStyleMode = .legacyGreenRods

    struct PreviewMeshListItem: Equatable {
        var index: Int
        var meshResource: RenderMeshResource
        var displayName: String
        var triangleCount: Int
    }

    typealias GlbPreviewMeshListItem = PreviewMeshListItem
    typealias FbxPreviewMeshListItem = PreviewMeshListItem

    private struct PreviewPanelState {
        var logLines: [String] = []
        var logTextCache: String = ""
        var logMaxLines: Int = 2000
        var meshList: [PreviewMeshListItem] = []
        var selectedMeshResource: RenderMeshResource? = nil
    }

    private var activePreviewSource: PreviewSource = .glb
    private var glbPreviewState = PreviewPanelState()
    private var fbxPreviewState = PreviewPanelState()

    // MARK: - FBX preview parameters

    private var fbxPreviewScale: Float = 1.0
    private var fbxPreviewSkinnedEnabled: Bool = false
    private var fbxPreviewAutoTestPoseEnabled: Bool = false
    private var fbxPreviewShadingMode: FbxPreviewShadingMode = .solidSmooth
    private var fbxPreviewLightingPreset: FbxPreviewLightingPreset = .boostedHeadlight
    private var fbxPreviewBackfaceCullingEnabled: Bool = true

    /// Optional observer hook for UI widgets.
    /// Keep this lightweight; it is invoked on the calling thread.
    var onSelectedJointChanged: ((Int?) -> Void)?
    var onBonePickingStrategyChanged: ((MotionEditorBonePickingStrategy) -> Void)?
    var onGizmoFacingModeChanged: ((RenderGizmoFacingMode) -> Void)?
    var onGizmoFixedSizeEnabledChanged: ((Bool) -> Void)?
    var onGizmoFixedDiameterPxChanged: ((Float) -> Void)?
    var onSkeletonStyleModeChanged: ((SkeletonStyleMode) -> Void)?
    var onActivePreviewSourceChanged: ((PreviewSource) -> Void)?
    var onPreviewLogTextChanged: ((String) -> Void)?
    var onPreviewMeshListChanged: (([PreviewMeshListItem]) -> Void)?
    var onPreviewSelectedMeshResourceChanged: ((RenderMeshResource?) -> Void)?
    var onGlbPreviewLogTextChanged: ((String) -> Void)?
    var onGlbPreviewMeshListChanged: (([PreviewMeshListItem]) -> Void)?
    var onGlbPreviewSelectedMeshResourceChanged: ((RenderMeshResource?) -> Void)?
    var onFbxImportLogTextChanged: ((String) -> Void)?
    var onFbxPreviewScaleChanged: ((Float) -> Void)?
    var onFbxPreviewMeshListChanged: (([PreviewMeshListItem]) -> Void)?
    var onFbxPreviewSelectedMeshResourceChanged: ((RenderMeshResource?) -> Void)?
    var onFbxPreviewSkinnedEnabledChanged: ((Bool) -> Void)?
    var onFbxPreviewAutoTestPoseEnabledChanged: ((Bool) -> Void)?
    var onFbxPreviewShadingModeChanged: ((FbxPreviewShadingMode) -> Void)?
    var onFbxPreviewLightingPresetChanged: ((FbxPreviewLightingPreset) -> Void)?
    var onFbxPreviewBackfaceCullingEnabledChanged: ((Bool) -> Void)?

    func enqueue(_ e: MotionEditorToolEvent) {
        lock.lock(); defer { lock.unlock() }
        queue.append(e)
    }

    func drainEvents() -> [MotionEditorToolEvent] {
        lock.lock(); defer { lock.unlock() }
        if queue.isEmpty { return [] }
        let out = queue
        queue.removeAll(keepingCapacity: true)
        return out
    }

    // MARK: - Shared preview state

    private func previewStateUnlocked(for source: PreviewSource) -> PreviewPanelState {
        switch source {
        case .glb:
            return glbPreviewState
        case .fbx:
            return fbxPreviewState
        }
    }

    private func setPreviewStateUnlocked(_ state: PreviewPanelState, for source: PreviewSource) {
        switch source {
        case .glb:
            glbPreviewState = state
        case .fbx:
            fbxPreviewState = state
        }
    }

    func getActivePreviewSource() -> PreviewSource {
        lock.lock(); defer { lock.unlock() }
        return activePreviewSource
    }

    func setActivePreviewSource(_ source: PreviewSource) {
        let stateToPublish: PreviewPanelState? = {
            lock.lock(); defer { lock.unlock() }
            if activePreviewSource == source { return nil }
            activePreviewSource = source
            return previewStateUnlocked(for: source)
        }()
        guard let stateToPublish else { return }
        onActivePreviewSourceChanged?(source)
        onPreviewLogTextChanged?(stateToPublish.logTextCache)
        onPreviewMeshListChanged?(stateToPublish.meshList)
        onPreviewSelectedMeshResourceChanged?(stateToPublish.selectedMeshResource)
    }

    func getPreviewLogText(source: PreviewSource? = nil) -> String {
        lock.lock(); defer { lock.unlock() }
        let resolved = source ?? activePreviewSource
        return previewStateUnlocked(for: resolved).logTextCache
    }

    func clearPreviewLog(source: PreviewSource? = nil) {
        let (resolved, changed, activeAfterClear): (PreviewSource, Bool, PreviewSource) = {
            lock.lock(); defer { lock.unlock() }
            let resolved = source ?? activePreviewSource
            var state = previewStateUnlocked(for: resolved)
            if state.logLines.isEmpty, state.logTextCache.isEmpty {
                return (resolved, false, activePreviewSource)
            }
            state.logLines.removeAll(keepingCapacity: true)
            state.logTextCache = ""
            setPreviewStateUnlocked(state, for: resolved)
            return (resolved, true, activePreviewSource)
        }()
        guard changed else { return }
        if activeAfterClear == resolved {
            onPreviewLogTextChanged?("")
        }
        switch resolved {
        case .glb:
            onGlbPreviewLogTextChanged?("")
        case .fbx:
            onFbxImportLogTextChanged?("")
        }
    }

    func appendPreviewLogLine(_ line: String, source: PreviewSource? = nil) {
        let (resolved, activeSource, newText): (PreviewSource, PreviewSource, String?) = {
            lock.lock(); defer { lock.unlock() }
            let resolved = source ?? activePreviewSource
            var state = previewStateUnlocked(for: resolved)

            let trimmed = line.trimmingCharacters(in: .newlines)
            if trimmed.isEmpty {
                return (resolved, activePreviewSource, nil)
            }

            let parts = trimmed.split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
            if parts.isEmpty {
                return (resolved, activePreviewSource, nil)
            }

            for p in parts {
                state.logLines.append(p)
            }

            if state.logLines.count > state.logMaxLines {
                let drop = state.logLines.count - state.logMaxLines
                if drop > 0 {
                    state.logLines.removeFirst(drop)
                }
                state.logTextCache = state.logLines.joined(separator: "\n")
            } else if state.logTextCache.isEmpty {
                state.logTextCache = parts.joined(separator: "\n")
            } else {
                state.logTextCache += "\n" + parts.joined(separator: "\n")
            }

            let text = state.logTextCache
            setPreviewStateUnlocked(state, for: resolved)
            return (resolved, activePreviewSource, text)
        }()

        guard let newText else { return }
        if activeSource == resolved {
            onPreviewLogTextChanged?(newText)
        }
        switch resolved {
        case .glb:
            onGlbPreviewLogTextChanged?(newText)
        case .fbx:
            onFbxImportLogTextChanged?(newText)
        }
    }

    // MARK: - GLB preview logs

    func getGlbPreviewLogText() -> String {
        getPreviewLogText(source: .glb)
    }

    func clearGlbPreviewLog() {
        clearPreviewLog(source: .glb)
    }

    func appendGlbPreviewLogLine(_ line: String) {
        appendPreviewLogLine(line, source: .glb)
    }

    // MARK: - FBX import logs

    func getFbxImportLogText() -> String {
        getPreviewLogText(source: .fbx)
    }

    func clearFbxImportLog() {
        clearPreviewLog(source: .fbx)
    }

    func appendFbxImportLogLine(_ line: String) {
        appendPreviewLogLine(line, source: .fbx)
    }

    // MARK: - FBX preview scale

    func getFbxPreviewScale() -> Float {
        lock.lock(); defer { lock.unlock() }
        return fbxPreviewScale
    }

    func setFbxPreviewScale(_ scale: Float) {
        let clamped: Float = {
            let s = scale.isFinite ? scale : fbxPreviewScale
            return min(10.0, max(0.01, s))
        }()

        let changed: Bool = {
            lock.lock(); defer { lock.unlock() }
            if abs(fbxPreviewScale - clamped) < 1e-4 { return false }
            fbxPreviewScale = clamped
            return true
        }()
        if changed { onFbxPreviewScaleChanged?(clamped) }
    }

    // MARK: - FBX preview skinned rendering toggle

    func getFbxPreviewSkinnedEnabled() -> Bool {
        lock.lock(); defer { lock.unlock() }
        return fbxPreviewSkinnedEnabled
    }

    func setFbxPreviewSkinnedEnabled(_ on: Bool) {
        let changed: Bool = {
            lock.lock(); defer { lock.unlock() }
            if fbxPreviewSkinnedEnabled == on { return false }
            fbxPreviewSkinnedEnabled = on
            return true
        }()
        if changed { onFbxPreviewSkinnedEnabledChanged?(on) }
    }

    // MARK: - FBX preview test pose toggle (validation only)

    func getFbxPreviewAutoTestPoseEnabled() -> Bool {
        lock.lock(); defer { lock.unlock() }
        return fbxPreviewAutoTestPoseEnabled
    }

    func setFbxPreviewAutoTestPoseEnabled(_ on: Bool) {
        let changed: Bool = {
            lock.lock(); defer { lock.unlock() }
            if fbxPreviewAutoTestPoseEnabled == on { return false }
            fbxPreviewAutoTestPoseEnabled = on
            return true
        }()
        if changed { onFbxPreviewAutoTestPoseEnabledChanged?(on) }
    }

    // MARK: - FBX preview shading mode

    func getFbxPreviewShadingMode() -> FbxPreviewShadingMode {
        lock.lock(); defer { lock.unlock() }
        return fbxPreviewShadingMode
    }

    func setFbxPreviewShadingMode(_ mode: FbxPreviewShadingMode) {
        let changed: Bool = {
            lock.lock(); defer { lock.unlock() }
            if fbxPreviewShadingMode == mode { return false }
            fbxPreviewShadingMode = mode
            return true
        }()
        if changed { onFbxPreviewShadingModeChanged?(mode) }
    }

    // MARK: - FBX preview lighting preset

    func getFbxPreviewLightingPreset() -> FbxPreviewLightingPreset {
        lock.lock(); defer { lock.unlock() }
        return fbxPreviewLightingPreset
    }

    func setFbxPreviewLightingPreset(_ preset: FbxPreviewLightingPreset) {
        let changed: Bool = {
            lock.lock(); defer { lock.unlock() }
            if fbxPreviewLightingPreset == preset { return false }
            fbxPreviewLightingPreset = preset
            return true
        }()
        if changed { onFbxPreviewLightingPresetChanged?(preset) }
    }

    // MARK: - FBX preview backface culling

    func getFbxPreviewBackfaceCullingEnabled() -> Bool {
        lock.lock(); defer { lock.unlock() }
        return fbxPreviewBackfaceCullingEnabled
    }

    func setFbxPreviewBackfaceCullingEnabled(_ on: Bool) {
        let changed: Bool = {
            lock.lock(); defer { lock.unlock() }
            if fbxPreviewBackfaceCullingEnabled == on { return false }
            fbxPreviewBackfaceCullingEnabled = on
            return true
        }()
        if changed { onFbxPreviewBackfaceCullingEnabledChanged?(on) }
    }

    // MARK: - Shared preview mesh list + selection

    func getPreviewMeshList(source: PreviewSource? = nil) -> [PreviewMeshListItem] {
        lock.lock(); defer { lock.unlock() }
        let resolved = source ?? activePreviewSource
        return previewStateUnlocked(for: resolved).meshList
    }

    func setPreviewMeshList(_ list: [PreviewMeshListItem], source: PreviewSource? = nil) {
        let (resolved, activeSource, changed, selectionBecameInvalid): (PreviewSource, PreviewSource, Bool, Bool) = {
            lock.lock(); defer { lock.unlock() }
            let resolved = source ?? activePreviewSource
            var state = previewStateUnlocked(for: resolved)
            if state.meshList == list {
                return (resolved, activePreviewSource, false, false)
            }
            var selectionBecameInvalid = false
            state.meshList = list
            if let selected = state.selectedMeshResource,
               !state.meshList.contains(where: { $0.meshResource == selected }) {
                state.selectedMeshResource = nil
                selectionBecameInvalid = true
            }
            setPreviewStateUnlocked(state, for: resolved)
            return (resolved, activePreviewSource, true, selectionBecameInvalid)
        }()
        guard changed else { return }
        if activeSource == resolved {
            onPreviewMeshListChanged?(list)
        }
        switch resolved {
        case .glb:
            onGlbPreviewMeshListChanged?(list)
        case .fbx:
            onFbxPreviewMeshListChanged?(list)
        }
        if selectionBecameInvalid {
            if activeSource == resolved {
                onPreviewSelectedMeshResourceChanged?(nil)
            }
            switch resolved {
            case .glb:
                onGlbPreviewSelectedMeshResourceChanged?(nil)
            case .fbx:
                onFbxPreviewSelectedMeshResourceChanged?(nil)
            }
        }
    }

    func getPreviewSelectedMeshResource(source: PreviewSource? = nil) -> RenderMeshResource? {
        lock.lock(); defer { lock.unlock() }
        let resolved = source ?? activePreviewSource
        return previewStateUnlocked(for: resolved).selectedMeshResource
    }

    func setPreviewSelectedMeshResource(_ resource: RenderMeshResource?, source: PreviewSource? = nil) {
        let (resolved, activeSource, changed, newValue): (PreviewSource, PreviewSource, Bool, RenderMeshResource?) = {
            lock.lock(); defer { lock.unlock() }
            let resolved = source ?? activePreviewSource
            var state = previewStateUnlocked(for: resolved)
            if resource == state.selectedMeshResource {
                return (resolved, activePreviewSource, false, state.selectedMeshResource)
            }
            if let resource {
                if !state.meshList.contains(where: { $0.meshResource == resource }) {
                    return (resolved, activePreviewSource, false, state.selectedMeshResource)
                }
                state.selectedMeshResource = resource
                setPreviewStateUnlocked(state, for: resolved)
                return (resolved, activePreviewSource, true, resource)
            } else {
                state.selectedMeshResource = nil
                setPreviewStateUnlocked(state, for: resolved)
                return (resolved, activePreviewSource, true, nil)
            }
        }()
        guard changed else { return }
        if activeSource == resolved {
            onPreviewSelectedMeshResourceChanged?(newValue)
        }
        switch resolved {
        case .glb:
            onGlbPreviewSelectedMeshResourceChanged?(newValue)
        case .fbx:
            onFbxPreviewSelectedMeshResourceChanged?(newValue)
        }
    }

    // MARK: - FBX preview mesh list + selection

    func getFbxPreviewMeshList() -> [FbxPreviewMeshListItem] {
        getPreviewMeshList(source: .fbx)
    }

    func setFbxPreviewMeshList(_ list: [FbxPreviewMeshListItem]) {
        setPreviewMeshList(list, source: .fbx)
    }

    func getFbxPreviewSelectedMeshResource() -> RenderMeshResource? {
        getPreviewSelectedMeshResource(source: .fbx)
    }

    func setFbxPreviewSelectedMeshResource(_ resource: RenderMeshResource?) {
        setPreviewSelectedMeshResource(resource, source: .fbx)
    }

    // MARK: - GLB preview mesh list + selection

    func getGlbPreviewMeshList() -> [GlbPreviewMeshListItem] {
        getPreviewMeshList(source: .glb)
    }

    func setGlbPreviewMeshList(_ list: [GlbPreviewMeshListItem]) {
        setPreviewMeshList(list, source: .glb)
    }

    func getGlbPreviewSelectedMeshResource() -> RenderMeshResource? {
        getPreviewSelectedMeshResource(source: .glb)
    }

    func setGlbPreviewSelectedMeshResource(_ resource: RenderMeshResource?) {
        setPreviewSelectedMeshResource(resource, source: .glb)
    }

    func getSelectedJointIndex() -> Int? {
        lock.lock(); defer { lock.unlock() }
        return selectedJointIndex
    }

    func setSelectedJointIndex(_ idx: Int?) {
        let changed: Bool = {
            lock.lock(); defer { lock.unlock() }
            if selectedJointIndex == idx { return false }
            selectedJointIndex = idx
            return true
        }()
        if changed { onSelectedJointChanged?(idx) }
    }

    func getBonePickingStrategy() -> MotionEditorBonePickingStrategy {
        lock.lock(); defer { lock.unlock() }
        return bonePickingStrategy
    }

    func setBonePickingStrategy(_ s: MotionEditorBonePickingStrategy) {
        let changed: Bool = {
            lock.lock(); defer { lock.unlock() }
            if bonePickingStrategy == s { return false }
            bonePickingStrategy = s
            return true
        }()
        if changed { onBonePickingStrategyChanged?(s) }
    }

    func getGizmoFacingMode() -> RenderGizmoFacingMode {
        lock.lock(); defer { lock.unlock() }
        return gizmoFacingMode
    }

    func setGizmoFacingMode(_ m: RenderGizmoFacingMode) {
        let changed: Bool = {
            lock.lock(); defer { lock.unlock() }
            if gizmoFacingMode == m { return false }
            gizmoFacingMode = m
            return true
        }()
        if changed { onGizmoFacingModeChanged?(m) }
    }

    func getGizmoFixedSizeEnabled() -> Bool {
        lock.lock(); defer { lock.unlock() }
        return gizmoFixedSizeEnabled
    }

    func setGizmoFixedSizeEnabled(_ on: Bool) {
        let changed: Bool = {
            lock.lock(); defer { lock.unlock() }
            if gizmoFixedSizeEnabled == on { return false }
            gizmoFixedSizeEnabled = on
            return true
        }()
        if changed { onGizmoFixedSizeEnabledChanged?(on) }
    }

    func getGizmoFixedDiameterPx() -> Float {
        lock.lock(); defer { lock.unlock() }
        return gizmoFixedDiameterPx
    }

    func setGizmoFixedDiameterPx(_ px: Float) {
        let newPx = max(1.0, px.isFinite ? px : gizmoFixedDiameterPx)
        let changed: Bool = {
            lock.lock(); defer { lock.unlock() }
            if abs(gizmoFixedDiameterPx - newPx) < 1e-4 { return false }
            gizmoFixedDiameterPx = newPx
            return true
        }()
        if changed { onGizmoFixedDiameterPxChanged?(newPx) }
    }

    func getSkeletonStyleMode() -> SkeletonStyleMode {
        lock.lock(); defer { lock.unlock() }
        return skeletonStyleMode
    }

    func setSkeletonStyleMode(_ m: SkeletonStyleMode) {
        let changed: Bool = {
            lock.lock(); defer { lock.unlock() }
            if skeletonStyleMode == m { return false }
            skeletonStyleMode = m
            return true
        }()
        if changed { onSkeletonStyleModeChanged?(m) }
    }
}

