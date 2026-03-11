import Foundation

final class MotionEditorToolState {
    enum SkeletonStyleMode: String, Equatable, CaseIterable {
        case legacyGreenRods
        case whiteRodsWithSpheres
    }

    enum PreviewSource: String, Equatable, CaseIterable {
        case glb
        case fbx
    }

    enum PreviewShadingMode: String, Equatable, CaseIterable {
        case solidSmooth
        case solidFlat
        case unlit
        case matcap
        case normalDebug
    }

    enum PreviewLightingPreset: String, Equatable, CaseIterable {
        case headlight
        case boostedHeadlight
        case threePointPreview
    }

    struct PreviewDisplayState: Equatable {
        var scale: Float
        var skinningEnabled: Bool
        var shadingMode: PreviewShadingMode
        var lightingPreset: PreviewLightingPreset
        var backfaceCullingEnabled: Bool

        static func `default`(for source: PreviewSource) -> PreviewDisplayState {
            switch source {
            case .glb:
                return PreviewDisplayState(
                    scale: 1.0,
                    skinningEnabled: true,
                    shadingMode: .solidSmooth,
                    lightingPreset: .boostedHeadlight,
                    backfaceCullingEnabled: true
                )
            case .fbx:
                return PreviewDisplayState(
                    scale: 1.0,
                    skinningEnabled: false,
                    shadingMode: .solidSmooth,
                    lightingPreset: .boostedHeadlight,
                    backfaceCullingEnabled: true
                )
            }
        }
    }

    typealias FbxPreviewShadingMode = PreviewShadingMode
    typealias FbxPreviewLightingPreset = PreviewLightingPreset

    private let lock = NSLock()
    private var queue: [MotionEditorToolEvent] = []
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

    private struct PreviewPanelState {
        var logLines: [String] = []
        var logTextCache: String = ""
        var logMaxLines: Int = 2000
        var meshList: [PreviewMeshListItem] = []
        var selectedMeshResource: RenderMeshResource? = nil
        var selectedJointIndex: Int? = nil
    }

    private var activePreviewSource: PreviewSource = .glb
    private var glbPreviewState = PreviewPanelState()
    private var fbxPreviewState = PreviewPanelState()
    private var previewDisplayStateBySource: [PreviewSource: PreviewDisplayState] = [
        .glb: PreviewDisplayState.default(for: .glb),
        .fbx: PreviewDisplayState.default(for: .fbx),
    ]

    // MARK: - FBX preview parameters

    private var fbxPreviewSkeletonEditableEnabled: Bool = true
    private var fbxPreviewAutoTestPoseEnabled: Bool = false

    /// Optional observer hook for UI widgets.
    /// Keep this lightweight; it is invoked on the calling thread.
    var onSelectedJointChanged: ((Int?) -> Void)?
    var onActivePreviewSourceChanged: ((PreviewSource) -> Void)?
    var onPreviewDisplayStateChanged: ((PreviewSource, PreviewDisplayState) -> Void)?
    var onBonePickingStrategyChanged: ((MotionEditorBonePickingStrategy) -> Void)?
    var onGizmoFacingModeChanged: ((RenderGizmoFacingMode) -> Void)?
    var onGizmoFixedSizeEnabledChanged: ((Bool) -> Void)?
    var onGizmoFixedDiameterPxChanged: ((Float) -> Void)?
    var onSkeletonStyleModeChanged: ((SkeletonStyleMode) -> Void)?
    var onGlbPreviewLogTextChanged: ((String) -> Void)?
    var onGlbPreviewMeshListChanged: (([PreviewMeshListItem]) -> Void)?
    var onGlbPreviewSelectedMeshResourceChanged: ((RenderMeshResource?) -> Void)?
    var onFbxImportLogTextChanged: ((String) -> Void)?
    var onFbxPreviewScaleChanged: ((Float) -> Void)?
    var onFbxPreviewMeshListChanged: (([PreviewMeshListItem]) -> Void)?
    var onFbxPreviewSelectedMeshResourceChanged: ((RenderMeshResource?) -> Void)?
    var onFbxPreviewSkinnedEnabledChanged: ((Bool) -> Void)?
    var onFbxPreviewSkeletonEditableEnabledChanged: ((Bool) -> Void)?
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

    private func previewDisplayStateUnlocked(for source: PreviewSource) -> PreviewDisplayState {
        previewDisplayStateBySource[source] ?? PreviewDisplayState.default(for: source)
    }

    private func setPreviewDisplayStateUnlocked(_ state: PreviewDisplayState, for source: PreviewSource) {
        previewDisplayStateBySource[source] = state
    }

    private func clampedPreviewScale(_ scale: Float, fallback: Float) -> Float {
        let s = scale.isFinite ? scale : fallback
        return min(10.0, max(0.01, s))
    }

    private func sanitizedPreviewDisplayState(
        _ state: PreviewDisplayState,
        fallback: PreviewDisplayState
    ) -> PreviewDisplayState {
        PreviewDisplayState(
            scale: clampedPreviewScale(state.scale, fallback: fallback.scale),
            skinningEnabled: state.skinningEnabled,
            shadingMode: state.shadingMode,
            lightingPreset: state.lightingPreset,
            backfaceCullingEnabled: state.backfaceCullingEnabled
        )
    }

    private func notifyPreviewDisplayStateChanged(
        source: PreviewSource,
        oldState: PreviewDisplayState,
        newState: PreviewDisplayState
    ) {
        guard oldState != newState else { return }
        onPreviewDisplayStateChanged?(source, newState)
        guard source == .fbx else { return }
        if abs(oldState.scale - newState.scale) >= 1e-4 {
            onFbxPreviewScaleChanged?(newState.scale)
        }
        if oldState.skinningEnabled != newState.skinningEnabled {
            onFbxPreviewSkinnedEnabledChanged?(newState.skinningEnabled)
        }
        if oldState.shadingMode != newState.shadingMode {
            onFbxPreviewShadingModeChanged?(newState.shadingMode)
        }
        if oldState.lightingPreset != newState.lightingPreset {
            onFbxPreviewLightingPresetChanged?(newState.lightingPreset)
        }
        if oldState.backfaceCullingEnabled != newState.backfaceCullingEnabled {
            onFbxPreviewBackfaceCullingEnabledChanged?(newState.backfaceCullingEnabled)
        }
    }

    func getActivePreviewSource() -> PreviewSource {
        lock.lock(); defer { lock.unlock() }
        return activePreviewSource
    }

    func setActivePreviewSource(_ source: PreviewSource) {
        let (changed, activeSelectedJoint): (Bool, Int?) = {
            lock.lock(); defer { lock.unlock() }
            if activePreviewSource == source { return (false, previewStateUnlocked(for: source).selectedJointIndex) }
            activePreviewSource = source
            return (true, previewStateUnlocked(for: source).selectedJointIndex)
        }()
        guard changed else { return }
        onSelectedJointChanged?(activeSelectedJoint)
        onActivePreviewSourceChanged?(source)
    }

    func getPreviewLogText(source: PreviewSource? = nil) -> String {
        lock.lock(); defer { lock.unlock() }
        let resolved = source ?? activePreviewSource
        return previewStateUnlocked(for: resolved).logTextCache
    }

    func clearPreviewLog(source: PreviewSource? = nil) {
        let (resolved, changed): (PreviewSource, Bool) = {
            lock.lock(); defer { lock.unlock() }
            let resolved = source ?? activePreviewSource
            var state = previewStateUnlocked(for: resolved)
            if state.logLines.isEmpty, state.logTextCache.isEmpty {
                return (resolved, false)
            }
            state.logLines.removeAll(keepingCapacity: true)
            state.logTextCache = ""
            setPreviewStateUnlocked(state, for: resolved)
            return (resolved, true)
        }()
        guard changed else { return }
        switch resolved {
        case .glb:
            onGlbPreviewLogTextChanged?("")
        case .fbx:
            onFbxImportLogTextChanged?("")
        }
    }

    func appendPreviewLogLine(_ line: String, source: PreviewSource? = nil) {
        let (resolved, newText): (PreviewSource, String?) = {
            lock.lock(); defer { lock.unlock() }
            let resolved = source ?? activePreviewSource
            var state = previewStateUnlocked(for: resolved)

            let trimmed = line.trimmingCharacters(in: .newlines)
            if trimmed.isEmpty {
                return (resolved, nil)
            }

            let parts = trimmed.split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
            if parts.isEmpty {
                return (resolved, nil)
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
            return (resolved, text)
        }()

        guard let newText else { return }
        switch resolved {
        case .glb:
            onGlbPreviewLogTextChanged?(newText)
        case .fbx:
            onFbxImportLogTextChanged?(newText)
        }
    }

    func appendGlbPreviewLogLine(_ line: String) {
        appendPreviewLogLine(line, source: .glb)
    }

    func appendFbxImportLogLine(_ line: String) {
        appendPreviewLogLine(line, source: .fbx)
    }

    // MARK: - FBX preview scale

    func getFbxPreviewScale() -> Float {
        getPreviewScale(source: .fbx)
    }

    func setFbxPreviewScale(_ scale: Float) {
        setPreviewScale(scale, source: .fbx)
    }

    // MARK: - FBX preview skinned rendering toggle

    func getFbxPreviewSkinnedEnabled() -> Bool {
        getPreviewSkinningEnabled(source: .fbx)
    }

    func setFbxPreviewSkinnedEnabled(_ on: Bool) {
        setPreviewSkinningEnabled(on, source: .fbx)
    }

    // MARK: - FBX preview skeleton edit toggle

    func getFbxPreviewSkeletonEditableEnabled() -> Bool {
        lock.lock(); defer { lock.unlock() }
        return fbxPreviewSkeletonEditableEnabled
    }

    func setFbxPreviewSkeletonEditableEnabled(_ on: Bool) {
        let changed: Bool = {
            lock.lock(); defer { lock.unlock() }
            if fbxPreviewSkeletonEditableEnabled == on { return false }
            fbxPreviewSkeletonEditableEnabled = on
            return true
        }()
        if changed { onFbxPreviewSkeletonEditableEnabledChanged?(on) }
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
        getPreviewShadingMode(source: .fbx)
    }

    func setFbxPreviewShadingMode(_ mode: FbxPreviewShadingMode) {
        setPreviewShadingMode(mode, source: .fbx)
    }

    // MARK: - FBX preview lighting preset

    func getFbxPreviewLightingPreset() -> FbxPreviewLightingPreset {
        getPreviewLightingPreset(source: .fbx)
    }

    func setFbxPreviewLightingPreset(_ preset: FbxPreviewLightingPreset) {
        setPreviewLightingPreset(preset, source: .fbx)
    }

    // MARK: - FBX preview backface culling

    func getFbxPreviewBackfaceCullingEnabled() -> Bool {
        getPreviewBackfaceCullingEnabled(source: .fbx)
    }

    func setFbxPreviewBackfaceCullingEnabled(_ on: Bool) {
        setPreviewBackfaceCullingEnabled(on, source: .fbx)
    }

    // MARK: - Shared preview display state

    func getPreviewDisplayState(source: PreviewSource? = nil) -> PreviewDisplayState {
        lock.lock(); defer { lock.unlock() }
        let resolved = source ?? activePreviewSource
        return previewDisplayStateUnlocked(for: resolved)
    }

    func setPreviewDisplayState(_ state: PreviewDisplayState, source: PreviewSource? = nil) {
        let (resolved, oldState, newState, changed): (PreviewSource, PreviewDisplayState, PreviewDisplayState, Bool) = {
            lock.lock(); defer { lock.unlock() }
            let resolved = source ?? activePreviewSource
            let oldState = previewDisplayStateUnlocked(for: resolved)
            let newState = sanitizedPreviewDisplayState(state, fallback: oldState)
            if oldState == newState {
                return (resolved, oldState, oldState, false)
            }
            setPreviewDisplayStateUnlocked(newState, for: resolved)
            return (resolved, oldState, newState, true)
        }()
        guard changed else { return }
        notifyPreviewDisplayStateChanged(source: resolved, oldState: oldState, newState: newState)
    }

    func getPreviewScale(source: PreviewSource? = nil) -> Float {
        getPreviewDisplayState(source: source).scale
    }

    func setPreviewScale(_ scale: Float, source: PreviewSource? = nil) {
        let resolved = source ?? getActivePreviewSource()
        var state = getPreviewDisplayState(source: resolved)
        state.scale = scale
        setPreviewDisplayState(state, source: resolved)
    }

    func getPreviewSkinningEnabled(source: PreviewSource? = nil) -> Bool {
        getPreviewDisplayState(source: source).skinningEnabled
    }

    func setPreviewSkinningEnabled(_ on: Bool, source: PreviewSource? = nil) {
        let resolved = source ?? getActivePreviewSource()
        var state = getPreviewDisplayState(source: resolved)
        state.skinningEnabled = on
        setPreviewDisplayState(state, source: resolved)
    }

    func getPreviewShadingMode(source: PreviewSource? = nil) -> PreviewShadingMode {
        getPreviewDisplayState(source: source).shadingMode
    }

    func setPreviewShadingMode(_ mode: PreviewShadingMode, source: PreviewSource? = nil) {
        let resolved = source ?? getActivePreviewSource()
        var state = getPreviewDisplayState(source: resolved)
        state.shadingMode = mode
        setPreviewDisplayState(state, source: resolved)
    }

    func getPreviewLightingPreset(source: PreviewSource? = nil) -> PreviewLightingPreset {
        getPreviewDisplayState(source: source).lightingPreset
    }

    func setPreviewLightingPreset(_ preset: PreviewLightingPreset, source: PreviewSource? = nil) {
        let resolved = source ?? getActivePreviewSource()
        var state = getPreviewDisplayState(source: resolved)
        state.lightingPreset = preset
        setPreviewDisplayState(state, source: resolved)
    }

    func getPreviewBackfaceCullingEnabled(source: PreviewSource? = nil) -> Bool {
        getPreviewDisplayState(source: source).backfaceCullingEnabled
    }

    func setPreviewBackfaceCullingEnabled(_ on: Bool, source: PreviewSource? = nil) {
        let resolved = source ?? getActivePreviewSource()
        var state = getPreviewDisplayState(source: resolved)
        state.backfaceCullingEnabled = on
        setPreviewDisplayState(state, source: resolved)
    }

    // MARK: - Shared preview mesh list + selection

    func getPreviewMeshList(source: PreviewSource? = nil) -> [PreviewMeshListItem] {
        lock.lock(); defer { lock.unlock() }
        let resolved = source ?? activePreviewSource
        return previewStateUnlocked(for: resolved).meshList
    }

    func setPreviewMeshList(_ list: [PreviewMeshListItem], source: PreviewSource? = nil) {
        let (resolved, changed, selectionBecameInvalid): (PreviewSource, Bool, Bool) = {
            lock.lock(); defer { lock.unlock() }
            let resolved = source ?? activePreviewSource
            var state = previewStateUnlocked(for: resolved)
            if state.meshList == list {
                return (resolved, false, false)
            }
            var selectionBecameInvalid = false
            state.meshList = list
            if let selected = state.selectedMeshResource,
               !state.meshList.contains(where: { $0.meshResource == selected }) {
                state.selectedMeshResource = nil
                selectionBecameInvalid = true
            }
            setPreviewStateUnlocked(state, for: resolved)
            return (resolved, true, selectionBecameInvalid)
        }()
        guard changed else { return }
        switch resolved {
        case .glb:
            onGlbPreviewMeshListChanged?(list)
        case .fbx:
            onFbxPreviewMeshListChanged?(list)
        }
        if selectionBecameInvalid {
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
        let (resolved, changed, newValue): (PreviewSource, Bool, RenderMeshResource?) = {
            lock.lock(); defer { lock.unlock() }
            let resolved = source ?? activePreviewSource
            var state = previewStateUnlocked(for: resolved)
            if resource == state.selectedMeshResource {
                return (resolved, false, state.selectedMeshResource)
            }
            if let resource {
                if !state.meshList.contains(where: { $0.meshResource == resource }) {
                    return (resolved, false, state.selectedMeshResource)
                }
                state.selectedMeshResource = resource
                setPreviewStateUnlocked(state, for: resolved)
                return (resolved, true, resource)
            } else {
                state.selectedMeshResource = nil
                setPreviewStateUnlocked(state, for: resolved)
                return (resolved, true, nil)
            }
        }()
        guard changed else { return }
        switch resolved {
        case .glb:
            onGlbPreviewSelectedMeshResourceChanged?(newValue)
        case .fbx:
            onFbxPreviewSelectedMeshResourceChanged?(newValue)
        }
    }

    func getSelectedJointIndex(source: PreviewSource? = nil) -> Int? {
        lock.lock(); defer { lock.unlock() }
        let resolved = source ?? activePreviewSource
        return previewStateUnlocked(for: resolved).selectedJointIndex
    }

    func setSelectedJointIndex(_ idx: Int?, source: PreviewSource? = nil) {
        let (changed, shouldNotify): (Bool, Bool) = {
            lock.lock(); defer { lock.unlock() }
            let resolved = source ?? activePreviewSource
            var state = previewStateUnlocked(for: resolved)
            if state.selectedJointIndex == idx { return (false, false) }
            state.selectedJointIndex = idx
            setPreviewStateUnlocked(state, for: resolved)
            return (true, resolved == activePreviewSource)
        }()
        guard changed else { return }
        if shouldNotify {
            onSelectedJointChanged?(idx)
        }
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

