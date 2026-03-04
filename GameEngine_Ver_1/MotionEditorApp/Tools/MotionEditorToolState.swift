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

    // Pose UI state (Scheme D).
    struct PoseMenuItem: Equatable {
        var id: String
        var title: String
    }
    private var poseList: [PoseMenuItem] = []
    private var selectedPoseId: String? = nil
    private var poseStatusMessage: String = ""

    /// Optional observer hook for UI widgets.
    /// Keep this lightweight; it is invoked on the calling thread.
    var onSelectedJointChanged: ((Int?) -> Void)?
    var onBonePickingStrategyChanged: ((MotionEditorBonePickingStrategy) -> Void)?
    var onGizmoFacingModeChanged: ((RenderGizmoFacingMode) -> Void)?
    var onGizmoFixedSizeEnabledChanged: ((Bool) -> Void)?
    var onGizmoFixedDiameterPxChanged: ((Float) -> Void)?
    var onSkeletonStyleModeChanged: ((SkeletonStyleMode) -> Void)?
    var onPoseListChanged: (([PoseMenuItem]) -> Void)?
    var onSelectedPoseChanged: ((String?) -> Void)?
    var onPoseStatusMessageChanged: ((String) -> Void)?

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

    // MARK: - Pose UI

    func getPoseList() -> [PoseMenuItem] {
        lock.lock(); defer { lock.unlock() }
        return poseList
    }

    func setPoseList(_ items: [PoseMenuItem]) {
        let changed: Bool = {
            lock.lock(); defer { lock.unlock() }
            if poseList == items { return false }
            poseList = items
            // Auto-fix selection if needed.
            if let sel = selectedPoseId, !poseList.contains(where: { $0.id == sel }) {
                selectedPoseId = poseList.first?.id
            }
            return true
        }()
        if changed {
            onPoseListChanged?(items)
            onSelectedPoseChanged?(getSelectedPoseId())
        }
    }

    func getSelectedPoseId() -> String? {
        lock.lock(); defer { lock.unlock() }
        return selectedPoseId
    }

    func setSelectedPoseId(_ id: String?) {
        let changed: Bool = {
            lock.lock(); defer { lock.unlock() }
            if selectedPoseId == id { return false }
            selectedPoseId = id
            return true
        }()
        if changed { onSelectedPoseChanged?(id) }
    }

    func getPoseStatusMessage() -> String {
        lock.lock(); defer { lock.unlock() }
        return poseStatusMessage
    }

    func setPoseStatusMessage(_ msg: String) {
        let changed: Bool = {
            lock.lock(); defer { lock.unlock() }
            if poseStatusMessage == msg { return false }
            poseStatusMessage = msg
            return true
        }()
        if changed { onPoseStatusMessageChanged?(msg) }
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

