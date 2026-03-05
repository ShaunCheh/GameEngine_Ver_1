import Foundation

final class MotionEditorToolState {
    enum SkeletonStyleMode: String, Equatable, CaseIterable {
        case legacyGreenRods
        case whiteRodsWithSpheres
    }

    private let lock = NSLock()
    private var queue: [MotionEditorToolEvent] = []
    private var selectedJointIndex: Int? = nil
    private var bonePickingStrategy: MotionEditorBonePickingStrategy = .rayCappedCylinderA1
    private var gizmoFacingMode: RenderGizmoFacingMode = .screen
    private var gizmoFixedSizeEnabled: Bool = false
    private var gizmoFixedDiameterPx: Float = 160.0
    private var skeletonStyleMode: SkeletonStyleMode = .legacyGreenRods

    // MARK: - FBX import logs (ring buffer)

    private var fbxImportLogLines: [String] = []
    private var fbxImportLogTextCache: String = ""
    private var fbxImportLogMaxLines: Int = 2000

    // MARK: - FBX preview parameters

    private var fbxPreviewScale: Float = 1.0

    /// Optional observer hook for UI widgets.
    /// Keep this lightweight; it is invoked on the calling thread.
    var onSelectedJointChanged: ((Int?) -> Void)?
    var onBonePickingStrategyChanged: ((MotionEditorBonePickingStrategy) -> Void)?
    var onGizmoFacingModeChanged: ((RenderGizmoFacingMode) -> Void)?
    var onGizmoFixedSizeEnabledChanged: ((Bool) -> Void)?
    var onGizmoFixedDiameterPxChanged: ((Float) -> Void)?
    var onSkeletonStyleModeChanged: ((SkeletonStyleMode) -> Void)?
    var onFbxImportLogTextChanged: ((String) -> Void)?
    var onFbxPreviewScaleChanged: ((Float) -> Void)?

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

