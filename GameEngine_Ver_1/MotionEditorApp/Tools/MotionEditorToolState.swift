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

    private let lock = NSLock()
    private var queue: [MotionEditorToolEvent] = []
    private var selectedJointIndex: Int? = nil
    private var bonePickingStrategy: MotionEditorBonePickingStrategy = .rayCappedCylinderA1
    private var gizmoFacingMode: RenderGizmoFacingMode = .screen
    private var gizmoFixedSizeEnabled: Bool = false
    private var gizmoFixedDiameterPx: Float = 160.0
    private var skeletonStyleMode: SkeletonStyleMode = .legacyGreenRods

    // MARK: - GLB preview logs (ring buffer)

    private var glbPreviewLogLines: [String] = []
    private var glbPreviewLogTextCache: String = ""
    private var glbPreviewLogMaxLines: Int = 2000

    // MARK: - FBX import logs (ring buffer)

    private var fbxImportLogLines: [String] = []
    private var fbxImportLogTextCache: String = ""
    private var fbxImportLogMaxLines: Int = 2000

    struct GlbPreviewMeshListItem: Equatable {
        var index: Int
        /// Stable runtime mesh identity for one GLB submesh.
        var meshResource: RenderMeshResource
        /// Human-readable label shown in the panel.
        var displayName: String
        var triangleCount: Int
    }

    // MARK: - FBX preview parameters

    private var fbxPreviewScale: Float = 1.0
    private var fbxPreviewSkinnedEnabled: Bool = false
    private var fbxPreviewAutoTestPoseEnabled: Bool = false
    private var fbxPreviewShadingMode: FbxPreviewShadingMode = .solidSmooth
    private var fbxPreviewLightingPreset: FbxPreviewLightingPreset = .boostedHeadlight
    private var fbxPreviewBackfaceCullingEnabled: Bool = true

    struct FbxPreviewMeshListItem: Equatable {
        var index: Int
        /// `RenderMeshResource.fbx(name:)` name.
        var resourceName: String
        /// Human-readable label shown in the panel (e.g. includes Model name).
        var displayName: String
        var triangleCount: Int
    }

    private var fbxPreviewMeshList: [FbxPreviewMeshListItem] = []
    private var fbxPreviewSelectedMeshIndex: Int? = nil

    private var glbPreviewMeshList: [GlbPreviewMeshListItem] = []
    private var glbPreviewSelectedMeshResource: RenderMeshResource? = nil

    /// Optional observer hook for UI widgets.
    /// Keep this lightweight; it is invoked on the calling thread.
    var onSelectedJointChanged: ((Int?) -> Void)?
    var onBonePickingStrategyChanged: ((MotionEditorBonePickingStrategy) -> Void)?
    var onGizmoFacingModeChanged: ((RenderGizmoFacingMode) -> Void)?
    var onGizmoFixedSizeEnabledChanged: ((Bool) -> Void)?
    var onGizmoFixedDiameterPxChanged: ((Float) -> Void)?
    var onSkeletonStyleModeChanged: ((SkeletonStyleMode) -> Void)?
    var onGlbPreviewLogTextChanged: ((String) -> Void)?
    var onGlbPreviewMeshListChanged: (([GlbPreviewMeshListItem]) -> Void)?
    var onGlbPreviewSelectedMeshResourceChanged: ((RenderMeshResource?) -> Void)?
    var onFbxImportLogTextChanged: ((String) -> Void)?
    var onFbxPreviewScaleChanged: ((Float) -> Void)?
    var onFbxPreviewMeshListChanged: (([FbxPreviewMeshListItem]) -> Void)?
    var onFbxPreviewSelectedMeshIndexChanged: ((Int?) -> Void)?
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

    // MARK: - GLB preview logs

    func getGlbPreviewLogText() -> String {
        lock.lock(); defer { lock.unlock() }
        return glbPreviewLogTextCache
    }

    func clearGlbPreviewLog() {
        let changed: Bool = {
            lock.lock(); defer { lock.unlock() }
            if glbPreviewLogLines.isEmpty, glbPreviewLogTextCache.isEmpty { return false }
            glbPreviewLogLines.removeAll(keepingCapacity: true)
            glbPreviewLogTextCache = ""
            return true
        }()
        if changed { onGlbPreviewLogTextChanged?("") }
    }

    func appendGlbPreviewLogLine(_ line: String) {
        let newText: String? = {
            lock.lock(); defer { lock.unlock() }

            let trimmed = line.trimmingCharacters(in: .newlines)
            if trimmed.isEmpty { return nil }

            let parts = trimmed.split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
            if parts.isEmpty { return nil }

            for p in parts {
                glbPreviewLogLines.append(p)
            }

            if glbPreviewLogLines.count > glbPreviewLogMaxLines {
                let drop = glbPreviewLogLines.count - glbPreviewLogMaxLines
                if drop > 0 {
                    glbPreviewLogLines.removeFirst(drop)
                }
                glbPreviewLogTextCache = glbPreviewLogLines.joined(separator: "\n")
                return glbPreviewLogTextCache
            }

            if glbPreviewLogTextCache.isEmpty {
                glbPreviewLogTextCache = parts.joined(separator: "\n")
            } else {
                glbPreviewLogTextCache += "\n" + parts.joined(separator: "\n")
            }
            return glbPreviewLogTextCache
        }()

        if let newText { onGlbPreviewLogTextChanged?(newText) }
    }

    // MARK: - FBX import logs

    func getFbxImportLogText() -> String {
        lock.lock(); defer { lock.unlock() }
        return fbxImportLogTextCache
    }

    func clearFbxImportLog() {
        let changed: Bool = {
            lock.lock(); defer { lock.unlock() }
            if fbxImportLogLines.isEmpty, fbxImportLogTextCache.isEmpty { return false }
            fbxImportLogLines.removeAll(keepingCapacity: true)
            fbxImportLogTextCache = ""
            return true
        }()
        if changed { onFbxImportLogTextChanged?("") }
    }

    func appendFbxImportLogLine(_ line: String) {
        let newText: String? = {
            lock.lock(); defer { lock.unlock() }

            let trimmed = line.trimmingCharacters(in: .newlines)
            if trimmed.isEmpty { return nil }

            let parts = trimmed.split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
            if parts.isEmpty { return nil }

            for p in parts {
                fbxImportLogLines.append(p)
            }

            if fbxImportLogLines.count > fbxImportLogMaxLines {
                let drop = fbxImportLogLines.count - fbxImportLogMaxLines
                if drop > 0 {
                    fbxImportLogLines.removeFirst(drop)
                }
                fbxImportLogTextCache = fbxImportLogLines.joined(separator: "\n")
                return fbxImportLogTextCache
            }

            if fbxImportLogTextCache.isEmpty {
                fbxImportLogTextCache = parts.joined(separator: "\n")
            } else {
                fbxImportLogTextCache += "\n" + parts.joined(separator: "\n")
            }
            return fbxImportLogTextCache
        }()

        if let newText { onFbxImportLogTextChanged?(newText) }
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

    // MARK: - FBX preview mesh list + selection

    func getFbxPreviewMeshList() -> [FbxPreviewMeshListItem] {
        lock.lock(); defer { lock.unlock() }
        return fbxPreviewMeshList
    }

    func setFbxPreviewMeshList(_ list: [FbxPreviewMeshListItem]) {
        var selectionBecameInvalid: Bool = false
        let changed: Bool = {
            lock.lock(); defer { lock.unlock() }
            if fbxPreviewMeshList == list { return false }
            fbxPreviewMeshList = list
            // Clamp selection if the list shrank.
            if let sel = fbxPreviewSelectedMeshIndex {
                if sel < 0 || sel >= fbxPreviewMeshList.count {
                    fbxPreviewSelectedMeshIndex = nil
                    selectionBecameInvalid = true
                }
            }
            return true
        }()
        if changed { onFbxPreviewMeshListChanged?(list) }
        if selectionBecameInvalid { onFbxPreviewSelectedMeshIndexChanged?(nil) }
    }

    func getFbxPreviewSelectedMeshIndex() -> Int? {
        lock.lock(); defer { lock.unlock() }
        return fbxPreviewSelectedMeshIndex
    }

    func setFbxPreviewSelectedMeshIndex(_ idx: Int?) {
        let (changed, newValue): (Bool, Int?) = {
            lock.lock(); defer { lock.unlock() }
            if idx == fbxPreviewSelectedMeshIndex { return (false, fbxPreviewSelectedMeshIndex) }
            if let idx {
                if idx < 0 || idx >= fbxPreviewMeshList.count { return (false, fbxPreviewSelectedMeshIndex) }
                fbxPreviewSelectedMeshIndex = idx
                return (true, idx)
            } else {
                fbxPreviewSelectedMeshIndex = nil
                return (true, nil)
            }
        }()
        if changed { onFbxPreviewSelectedMeshIndexChanged?(newValue) }
    }

    // MARK: - GLB preview mesh list + selection

    func getGlbPreviewMeshList() -> [GlbPreviewMeshListItem] {
        lock.lock(); defer { lock.unlock() }
        return glbPreviewMeshList
    }

    func setGlbPreviewMeshList(_ list: [GlbPreviewMeshListItem]) {
        var selectionBecameInvalid: Bool = false
        let changed: Bool = {
            lock.lock(); defer { lock.unlock() }
            if glbPreviewMeshList == list { return false }
            glbPreviewMeshList = list
            if let selected = glbPreviewSelectedMeshResource {
                if !glbPreviewMeshList.contains(where: { $0.meshResource == selected }) {
                    glbPreviewSelectedMeshResource = nil
                    selectionBecameInvalid = true
                }
            }
            return true
        }()
        if changed { onGlbPreviewMeshListChanged?(list) }
        if selectionBecameInvalid { onGlbPreviewSelectedMeshResourceChanged?(nil) }
    }

    func getGlbPreviewSelectedMeshResource() -> RenderMeshResource? {
        lock.lock(); defer { lock.unlock() }
        return glbPreviewSelectedMeshResource
    }

    func setGlbPreviewSelectedMeshResource(_ resource: RenderMeshResource?) {
        let (changed, newValue): (Bool, RenderMeshResource?) = {
            lock.lock(); defer { lock.unlock() }
            if resource == glbPreviewSelectedMeshResource { return (false, glbPreviewSelectedMeshResource) }
            if let resource {
                if !glbPreviewMeshList.contains(where: { $0.meshResource == resource }) {
                    return (false, glbPreviewSelectedMeshResource)
                }
                glbPreviewSelectedMeshResource = resource
                return (true, resource)
            } else {
                glbPreviewSelectedMeshResource = nil
                return (true, nil)
            }
        }()
        if changed { onGlbPreviewSelectedMeshResourceChanged?(newValue) }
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

