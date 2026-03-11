import Foundation
import CoreGraphics
import simd

/// MotionEditor Phase 1 runtime:
/// - Load and display `fbx-nier.glb` (mesh) with skeleton debug overlay
/// - Provide orbit camera interaction matching `Nier2BSkeletonViewerScene`
final class MotionEditorPhase1Runtime: MotionEditorRuntime {
    private var lastConsumedInputSerial: UInt64 = 0

    private let defaultPreviewGlbAssetName = "fbx-nier"

    private var orbitRig: OrbitCameraRig
    private var orbitInputState: OrbitCameraInputState = .init()
    private var lens: PerspectiveLens = .init(nearZ: 0.001, farZ: 2000.0)
    private let orbitConfig: OrbitCameraControllerConfig = .init(minDistance: 0.001, maxDistance: 200.0)

    private let gizmoController = MotionEditorSkeletonGizmoController()
    private let fbxGizmoController = MotionEditorSkeletonGizmoController()
    // Scheme A: a single asset-level skeleton controller for Test Pose.
    // For current imported FBX assets, this asset bind/model space matches the extracted global rest skeleton.
    private let fbxGlobalPoseController = MotionEditorSkeletonGizmoController()
    private var selectedChildJointIndex: Int? = nil
    private var hoveredChildJointIndex: Int? = nil

    // Phase 1: FBX static mesh preview (rigid).
    // Debug switch for FBX import investigations (default OFF).
    // Set to true temporarily to emit verbose FBX import diagnostics.
    private var fbxImportDiagEnabled: Bool = false
    private var fbxPosePersistenceDiagEnabled: Bool = true
    private var fbxPosePersistenceDiagLastSummary: String? = nil
    private var previewOwnerDiagEnabled: Bool = true
    private var previewOwnerDiagLastSummary: String? = nil
    private var crossSourceJointDiagEnabled: Bool = true
    private var crossSourceJointDiagLastSummary: String? = nil
    private var fbxPoseControllerHydratedMeshResource: RenderMeshResource? = nil
    private var previewDisplayStateBySource: [MotionEditorToolState.PreviewSource: MotionEditorToolState.PreviewDisplayState] = [
        .glb: MotionEditorToolState.PreviewDisplayState.default(for: .glb),
        .fbx: MotionEditorToolState.PreviewDisplayState.default(for: .fbx),
    ]
    private var fbxPreviewSkeletonEditableEnabled: Bool = true
    private var fbxPreviewAutoTestPoseEnabled: Bool = false
    private var fbxPreviewSelectedMeshResource: RenderMeshResource? = nil
    private var fbxPreviewMeshScale: Float {
        get { previewDisplayState(for: .fbx).scale }
        set {
            var state = previewDisplayState(for: .fbx)
            state.scale = newValue
            setPreviewDisplayState(state, for: .fbx)
        }
    }
    private var fbxPreviewSkinnedEnabled: Bool {
        get { previewDisplayState(for: .fbx).skinningEnabled }
        set {
            var state = previewDisplayState(for: .fbx)
            state.skinningEnabled = newValue
            setPreviewDisplayState(state, for: .fbx)
        }
    }
    private var fbxPreviewShadingMode: MotionEditorToolState.PreviewShadingMode {
        get { previewDisplayState(for: .fbx).shadingMode }
        set {
            var state = previewDisplayState(for: .fbx)
            state.shadingMode = newValue
            setPreviewDisplayState(state, for: .fbx)
        }
    }
    private var fbxPreviewLightingPreset: MotionEditorToolState.PreviewLightingPreset {
        get { previewDisplayState(for: .fbx).lightingPreset }
        set {
            var state = previewDisplayState(for: .fbx)
            state.lightingPreset = newValue
            setPreviewDisplayState(state, for: .fbx)
        }
    }
    private var fbxPreviewBackfaceCullingEnabled: Bool {
        get { previewDisplayState(for: .fbx).backfaceCullingEnabled }
        set {
            var state = previewDisplayState(for: .fbx)
            state.backfaceCullingEnabled = newValue
            setPreviewDisplayState(state, for: .fbx)
        }
    }
    private struct PreviewJointDiagSnapshot {
        var selectedChild: Int?
        var gizmoJoint: Int?
        var activeMeshLabel: String
        var handleLabel: String
        var toolSelectedJoint: Int?
    }
    private var glbJointDiagSnapshot: PreviewJointDiagSnapshot? = nil
    private var fbxJointDiagSnapshot: PreviewJointDiagSnapshot? = nil
    private struct FbxPreviewMeshEntry {
        var name: String
        var boundsMin: SIMD3<Float>
        var boundsMax: SIMD3<Float>
        var triangleCount: Int
        var geometryId: Int64
        var modelId: Int64?
        var modelName: String?
        var modelGlobal: simd_float4x4
    }
    private var fbxPreviewMeshes: [FbxPreviewMeshEntry] = []
    // Phase 2 skeleton globals (MODEL space): retained only for diagnostics while Phase 3 is being closed out.
    private var fbxGlobalSkeletonRestGlobalsModel: [simd_float4x4] = []
    // Asset-level animated globals shared by all imported preview meshes.
    // Per-mesh palettes must be derived from this using the active mesh resource.
    private var fbxGlobalTestPoseGlobals: [simd_float4x4]? = nil
    // Phase 4:
    // - asset truth stays in AssetManager and is addressed by RenderMeshResource
    // - editor runtime only keeps UI state + asset-level pose state here
    // - per-mesh diagnostic caches are keyed by mesh resource, not temp-name strings
    private var fbxPreviewSkinSourceDiagByMeshResource: [RenderMeshResource: [String]] = [:]
    // Phase 3 debug: dynamic rotation-arm endpoint sampling (per preview mesh resource).
    // We sample a small set of vertices and skin them on CPU using the same palette used by GPU,
    // to produce a stable "animated center" for the rotation arm.
    private struct FbxArmSample {
        var p: SIMD3<Float>          // vertex position in mesh MODEL space
        var j: SIMD4<UInt8>          // joints0 (U8 indices)
        var w: SIMD4<Float>          // weights0
    }
    private var fbxRotationArmSamplesByMeshResource: [RenderMeshResource: [FbxArmSample]] = [:]
    private var fbxJoint1DiagLastLogTime: Double = 0
    // FBX placement investigation: cache Model Properties70 extras per preview mesh resource.
    private var fbxPreviewModelXformExtrasByMeshResource: [RenderMeshResource: String] = [:]

    private struct GlbPreviewMeshEntry {
        var index: Int
        var meshResource: RenderMeshResource
        var displayName: String
        var triangleCount: Int
        var nodeName: String
        var meshName: String
        var meshIndex: Int
        var primitiveIndex: Int
        var vertexCount: Int
        var indexCount: Int
    }
    private var glbPreviewMeshes: [GlbPreviewMeshEntry] = []
    private var glbPreviewSelectedMeshResource: RenderMeshResource? = nil
    private var glbPreviewSnapshotLoadedForAssetName: String? = nil
    private var activePreviewSource: MotionEditorToolState.PreviewSource = .glb
    private var activePreviewMeshResource: RenderMeshResource? = nil
    private var activeCharacterAnchorMeshResource: RenderMeshResource? = nil
    private var activeCharacterAnimatedGlobals: [simd_float4x4]? = nil
    private var characterAnimatedGlobalsByHandle: [RuntimeSkeletalAssetHandle: [simd_float4x4]] = [:]

    private func isFinite3(_ v: SIMD3<Float>) -> Bool {
        v.x.isFinite && v.y.isFinite && v.z.isFinite
    }

    private func ensureGlbPreviewSnapshotLoaded(
        tools: MotionEditorToolState,
        assets: AssetManager
    ) {
        let assetName = defaultPreviewGlbAssetName
        if glbPreviewSnapshotLoadedForAssetName == assetName {
            return
        }

        glbPreviewSnapshotLoadedForAssetName = assetName
        glbPreviewMeshes.removeAll(keepingCapacity: true)
        glbPreviewSelectedMeshResource = nil
        tools.setPreviewMeshList([], source: .glb)
        tools.setPreviewSelectedMeshResource(nil, source: .glb)
        tools.clearPreviewLog(source: .glb)

        guard let snapshot = loadGlbPreviewSnapshot(assetName: assetName, assets: assets) else {
            tools.appendGlbPreviewLogLine("[GLBPanel] failed to inspect \(assetName).glb")
            return
        }

        glbPreviewMeshes = snapshot.entries
        tools.setPreviewMeshList(snapshot.meshList, source: .glb)

        let selected: RenderMeshResource? = {
            if let preferred = tools.getPreviewSelectedMeshResource(source: .glb),
               snapshot.entries.contains(where: { $0.meshResource == preferred }) {
                return preferred
            }
            return snapshot.entries.first?.meshResource
        }()
        glbPreviewSelectedMeshResource = selected
        tools.setPreviewSelectedMeshResource(selected, source: .glb)

        for line in snapshot.logLines {
            tools.appendGlbPreviewLogLine(line)
        }
        if let selected,
           let entry = glbPreviewEntry(for: selected) {
            appendGlbPreviewSelectionLog(entry: entry, tools: tools, prefix: "[GLBPanel] initial")
        }
    }

    private func loadGlbPreviewSnapshot(
        assetName: String,
        assets: AssetManager
    ) -> (
        entries: [GlbPreviewMeshEntry],
        meshList: [MotionEditorToolState.PreviewMeshListItem],
        logLines: [String]
    )? {
        guard let glb = assets.getOrLoadGlbChunks(resourceName: assetName) else {
            return nil
        }
        guard let catalog = GltfSubmeshCatalog.load(
            glb: glb,
            assetName: assetName,
            debugName: "\(assetName).glb"
        ) else {
            return nil
        }

        let entries = catalog.entries.enumerated().map { (idx, entry) in
            GlbPreviewMeshEntry(
                index: idx,
                meshResource: entry.meshResource,
                displayName: entry.displayName,
                triangleCount: entry.triangleCount,
                nodeName: entry.nodeName,
                meshName: entry.meshName,
                meshIndex: entry.meshIndex,
                primitiveIndex: entry.primitiveIndex,
                vertexCount: entry.vertexCount,
                indexCount: entry.indexCount
            )
        }

        let meshList = entries.map { entry in
            MotionEditorToolState.PreviewMeshListItem(
                index: entry.index,
                meshResource: entry.meshResource,
                displayName: entry.displayName,
                triangleCount: entry.triangleCount
            )
        }

        var logLines: [String] = [
            "[GLBPanel] source=\(assetName).glb",
            "[GLBPanel] roots=\(catalog.rootCount) visitedNodes=\(catalog.visitedNodeCount) trianglePrimitives=\(catalog.entries.count)",
        ]
        if entries.isEmpty {
            logLines.append("[GLBPanel] no triangle mesh entries were found")
        } else {
            for entry in entries {
                logLines.append(
                    "[GLBMesh] index=\(entry.index) res=\(entry.meshResource.debugIdentityLabel) node=\(entry.nodeName) mesh=\(entry.meshName) prim=\(entry.primitiveIndex) verts=\(entry.vertexCount) indices=\(entry.indexCount) tris=\(entry.triangleCount)"
                )
            }
        }

        return (entries: entries, meshList: meshList, logLines: logLines)
    }

    private func glbPreviewEntry(for resource: RenderMeshResource) -> GlbPreviewMeshEntry? {
        glbPreviewMeshes.first { $0.meshResource == resource }
    }

    private func importedPreviewEntry(
        for resource: RenderMeshResource
    ) -> (index: Int, entry: FbxPreviewMeshEntry)? {
        for (index, entry) in fbxPreviewMeshes.enumerated() {
            if fbxPreviewResource(for: entry) == resource {
                return (index, entry)
            }
        }
        return nil
    }

    private func syncActiveSelectedJointState(
        tools: MotionEditorToolState,
        clearInteractionOnSourceSwitch: Bool
    ) {
        let selected = tools.getSelectedJointIndex(source: activePreviewSource)
        selectedChildJointIndex = selected
        if clearInteractionOnSourceSwitch {
            hoveredChildJointIndex = nil
            panelDragState = nil
            ringDragState = nil
            ringHotAxis = nil
            suppressPickOneFrame = false
        }
    }

    private func syncActivePreviewState(tools: MotionEditorToolState) {
        let source = tools.getActivePreviewSource()
        let previousSource = activePreviewSource
        activePreviewSource = source

        switch source {
        case .glb:
            let preferred = tools.getPreviewSelectedMeshResource(source: .glb)
            let resolved =
                preferred.flatMap { glbPreviewEntry(for: $0)?.meshResource } ??
                glbPreviewSelectedMeshResource.flatMap { glbPreviewEntry(for: $0)?.meshResource } ??
                glbPreviewMeshes.first?.meshResource
            glbPreviewSelectedMeshResource = resolved
            activePreviewMeshResource = resolved
            activeCharacterAnchorMeshResource = resolved
            if tools.getPreviewSelectedMeshResource(source: .glb) != resolved {
                tools.setPreviewSelectedMeshResource(resolved, source: .glb)
            }

        case .fbx:
            let preferred = tools.getPreviewSelectedMeshResource(source: .fbx)
            let resolved =
                preferred.flatMap { importedPreviewEntry(for: $0) != nil ? $0 : nil } ??
                fbxPreviewSelectedMeshResource.flatMap { importedPreviewEntry(for: $0) != nil ? $0 : nil } ??
                fbxPreviewMeshes.first.map(fbxPreviewResource(for:))
            fbxPreviewSelectedMeshResource = resolved
            activePreviewMeshResource = resolved
            activeCharacterAnchorMeshResource = resolved
            if tools.getPreviewSelectedMeshResource(source: .fbx) != resolved {
                tools.setPreviewSelectedMeshResource(resolved, source: .fbx)
            }
        }

        syncActiveSelectedJointState(
            tools: tools,
            clearInteractionOnSourceSwitch: previousSource != source
        )
    }

    private func appendGlbPreviewSelectionLog(
        entry: GlbPreviewMeshEntry,
        tools: MotionEditorToolState,
        prefix: String = "[GLBPanel] select"
    ) {
        tools.appendGlbPreviewLogLine(
            "\(prefix) index=\(entry.index) res=\(entry.meshResource.debugIdentityLabel) node=\(entry.nodeName) mesh=\(entry.meshName) prim=\(entry.primitiveIndex) verts=\(entry.vertexCount) indices=\(entry.indexCount) tris=\(entry.triangleCount)"
        )
    }

    // MARK: - FBX placement diagnostics (Pre/Post/Geometric* 확인용)

    private func fbxFmtVec3(_ v: SIMD3<Float>) -> String {
        String(format: "(%.3f,%.3f,%.3f)", Double(v.x), Double(v.y), Double(v.z))
    }

    private func fbxFmtMatBasisAndT(_ m: simd_float4x4) -> String {
        // Columns 0/1/2 are basis in our simd convention.
        let x = SIMD3<Float>(m.columns.0.x, m.columns.0.y, m.columns.0.z)
        let y = SIMD3<Float>(m.columns.1.x, m.columns.1.y, m.columns.1.z)
        let z = SIMD3<Float>(m.columns.2.x, m.columns.2.y, m.columns.2.z)
        let t = SIMD3<Float>(m.columns.3.x, m.columns.3.y, m.columns.3.z)
        return "t=\(fbxFmtVec3(t)) x=\(fbxFmtVec3(x)) y=\(fbxFmtVec3(y)) z=\(fbxFmtVec3(z))"
    }

    private func importedPreviewSkeletonStyle() -> RenderDebugSkeletonStyle {
        .rods3DJointSpheresFixedWorld(
            rodRadiusWorld: 0.012,
            rodSides: 10,
            sphereRadiusScale: 1.2,
            sphereSlices: 10,
            sphereStacks: 8
        )
    }

    private func skeletonPickStyle(
        skeletonStyleMode: MotionEditorToolState.SkeletonStyleMode,
        importedPreviewActive: Bool
    ) -> RenderDebugSkeletonStyle {
        if importedPreviewActive {
            return importedPreviewSkeletonStyle()
        }
        switch skeletonStyleMode {
        case .legacyGreenRods:
            return .rods3D(radiusModel: 0.03, sides: 10, capped: true)
        case .whiteRodsWithSpheres:
            return .rods3DJointSpheres(
                rodRadiusModel: 0.012,
                rodSides: 10,
                sphereRadiusScale: 1.2,
                sphereSlices: 10,
                sphereStacks: 8
            )
        }
    }

    private func fbxMulPoint(_ m: simd_float4x4, _ p: SIMD3<Float>) -> SIMD3<Float> {
        let hp = simd_mul(m, SIMD4<Float>(p.x, p.y, p.z, 1))
        return SIMD3<Float>(hp.x, hp.y, hp.z)
    }

    private func fbxInverseBindForGlobals(_ globals: [simd_float4x4]) -> [simd_float4x4] {
        globals.map { simd_inverse($0) }
    }

    private func fbxBoundsCorners(min mn: SIMD3<Float>, max mx: SIMD3<Float>) -> [SIMD3<Float>] {
        [
            SIMD3<Float>(mn.x, mn.y, mn.z),
            SIMD3<Float>(mx.x, mn.y, mn.z),
            SIMD3<Float>(mn.x, mx.y, mn.z),
            SIMD3<Float>(mx.x, mx.y, mn.z),
            SIMD3<Float>(mn.x, mn.y, mx.z),
            SIMD3<Float>(mx.x, mn.y, mx.z),
            SIMD3<Float>(mn.x, mx.y, mx.z),
            SIMD3<Float>(mx.x, mx.y, mx.z),
        ]
    }

    private func fbxAabbOfPoints(_ pts: [SIMD3<Float>]) -> (mn: SIMD3<Float>, mx: SIMD3<Float>)? {
        guard var mn = pts.first else { return nil }
        var mx = mn
        for p in pts.dropFirst() {
            mn = simd_min(mn, p)
            mx = simd_max(mx, p)
        }
        return (mn, mx)
    }

    private func fbxAabbCenter(min mn: SIMD3<Float>, max mx: SIMD3<Float>) -> SIMD3<Float> {
        (mn + mx) * 0.5
    }

    private func fbxFmtAabb(min mn: SIMD3<Float>, max mx: SIMD3<Float>) -> String {
        "min=\(fbxFmtVec3(mn)) max=\(fbxFmtVec3(mx)) center=\(fbxFmtVec3(fbxAabbCenter(min: mn, max: mx)))"
    }

    private func fbxLogMeshSpaceDiag(
        tools: MotionEditorToolState,
        entry: FbxPreviewMeshEntry,
        skin: FBXSkinningExtractor.SkinningData,
        tag: String
    ) {
        let meshLocalCorners = fbxBoundsCorners(min: entry.boundsMin, max: entry.boundsMax)
        let meshLocalCenter = fbxAabbCenter(min: entry.boundsMin, max: entry.boundsMax)
        let meshBindGlobal = simd_inverse(skin.meshInvBindGlobal)
        let modelMatrix = entry.modelGlobal * simd_float4x4.scaleUniform(fbxPreviewMeshScale)
        let modelWithMeshBind = modelMatrix * meshBindGlobal

        let bindLocalPos: [SIMD3<Float>] = skin.jointBindGlobalsModel.map { m in
            SIMD3<Float>(m.columns.3.x, m.columns.3.y, m.columns.3.z)
        }
        let bindLocalAabb = fbxAabbOfPoints(bindLocalPos)

        let meshBindGlobalPts = meshLocalCorners.map { fbxMulPoint(meshBindGlobal, $0) }
        let meshBindGlobalAabb = fbxAabbOfPoints(meshBindGlobalPts)

        let meshWorldRawPts = meshLocalCorners.map { fbxMulPoint(modelMatrix, $0) }
        let meshWorldRawAabb = fbxAabbOfPoints(meshWorldRawPts)

        let meshWorldWithBindPts = meshLocalCorners.map { fbxMulPoint(modelWithMeshBind, $0) }
        let meshWorldWithBindAabb = fbxAabbOfPoints(meshWorldWithBindPts)

        let bindWorldPos = bindLocalPos.map { fbxMulPoint(modelMatrix, $0) }
        let bindWorldAabb = fbxAabbOfPoints(bindWorldPos)

        let phase2GlobalPos: [SIMD3<Float>] = fbxGlobalSkeletonRestGlobalsModel.map { m in
            SIMD3<Float>(m.columns.3.x, m.columns.3.y, m.columns.3.z)
        }
        let phase2GlobalAabb = fbxAabbOfPoints(phase2GlobalPos)

        tools.appendFbxImportLogLine(
            "[FBXMeshSpaceDiag] tag=\(tag) res=\(entry.name) geoId=\(entry.geometryId) modelGlobal{\(fbxFmtMatBasisAndT(entry.modelGlobal))} meshBindGlobal{\(fbxFmtMatBasisAndT(meshBindGlobal))} scale=\(String(format: "%.3f", Double(fbxPreviewMeshScale)))"
        )
        tools.appendFbxImportLogLine(
            "[FBXMeshSpaceDiag] rawMeshLocalAabb \(fbxFmtAabb(min: entry.boundsMin, max: entry.boundsMax))"
        )
        if let bindLocalAabb {
            let delta = fbxAabbCenter(min: bindLocalAabb.mn, max: bindLocalAabb.mx) - meshLocalCenter
            tools.appendFbxImportLogLine(
                "[FBXMeshSpaceDiag] bindLocalAabb \(fbxFmtAabb(min: bindLocalAabb.mn, max: bindLocalAabb.mx)) centerDeltaVsRawMeshLocal=\(fbxFmtVec3(delta))"
            )
        }
        if let meshBindGlobalAabb {
            tools.appendFbxImportLogLine(
                "[FBXMeshSpaceDiag] rawMeshViaMeshBindGlobalAabb \(fbxFmtAabb(min: meshBindGlobalAabb.mn, max: meshBindGlobalAabb.mx))"
            )
        }
        if let phase2GlobalAabb {
            tools.appendFbxImportLogLine(
                "[FBXMeshSpaceDiag] phase2SkeletonGlobalAabb \(fbxFmtAabb(min: phase2GlobalAabb.mn, max: phase2GlobalAabb.mx))"
            )
        }
        if let meshWorldRawAabb {
            tools.appendFbxImportLogLine(
                "[FBXMeshSpaceDiag] rawMeshWorldAabb \(fbxFmtAabb(min: meshWorldRawAabb.mn, max: meshWorldRawAabb.mx))"
            )
        }
        if let meshWorldWithBindAabb {
            tools.appendFbxImportLogLine(
                "[FBXMeshSpaceDiag] rawMeshWorldViaMeshBindAabb \(fbxFmtAabb(min: meshWorldWithBindAabb.mn, max: meshWorldWithBindAabb.mx))"
            )
        }
        if let bindWorldAabb {
            tools.appendFbxImportLogLine(
                "[FBXMeshSpaceDiag] bindWorldAabb \(fbxFmtAabb(min: bindWorldAabb.mn, max: bindWorldAabb.mx))"
            )
        }
    }

    private func fbxLogImportedPreviewAlignmentDiag(
        tools: MotionEditorToolState,
        entry: FbxPreviewMeshEntry,
        skin: FBXSkinningExtractor.SkinningData,
        palette: [simd_float4x4]?,
        tag: String
    ) {
        let modelMatrix = entry.modelGlobal * simd_float4x4.scaleUniform(fbxPreviewMeshScale)
        let meshCornersLocal = fbxBoundsCorners(min: entry.boundsMin, max: entry.boundsMax)
        let meshCornersWorld = meshCornersLocal.map { fbxMulPoint(modelMatrix, $0) }
        let meshAabbWorld = fbxAabbOfPoints(meshCornersWorld)

        let bindPosLocal: [SIMD3<Float>] = skin.jointBindGlobalsModel.map { m in
            SIMD3<Float>(m.columns.3.x, m.columns.3.y, m.columns.3.z)
        }
        let bindPosWorld = bindPosLocal.map { fbxMulPoint(modelMatrix, $0) }
        let bindAabbWorld = fbxAabbOfPoints(bindPosWorld)

        let effectivePalette: [simd_float4x4] = {
            guard let palette,
                  palette.count == skin.inverseBindMatrices.count,
                  palette.count == skin.jointBindGlobalsModel.count else {
                return skin.jointMatricesRestPose
            }
            return palette
        }()
        let animPosLocal: [SIMD3<Float>] = {
            guard effectivePalette.count == skin.inverseBindMatrices.count else { return bindPosLocal }
            var out: [SIMD3<Float>] = []
            out.reserveCapacity(effectivePalette.count)
            for j in 0..<effectivePalette.count {
                let g = effectivePalette[j] * simd_inverse(skin.inverseBindMatrices[j])
                out.append(SIMD3<Float>(g.columns.3.x, g.columns.3.y, g.columns.3.z))
            }
            return out
        }()
        let animPosWorld = animPosLocal.map { fbxMulPoint(modelMatrix, $0) }
        let animAabbWorld = fbxAabbOfPoints(animPosWorld)

        func minMaxIndex(_ pts: [SIMD3<Float>], axis: KeyPath<SIMD3<Float>, Float>) -> (minIdx: Int, maxIdx: Int)? {
            guard !pts.isEmpty else { return nil }
            var minIdx = 0
            var maxIdx = 0
            for i in 1..<pts.count {
                if pts[i][keyPath: axis] < pts[minIdx][keyPath: axis] { minIdx = i }
                if pts[i][keyPath: axis] > pts[maxIdx][keyPath: axis] { maxIdx = i }
            }
            return (minIdx, maxIdx)
        }

        let zExt = minMaxIndex(animPosWorld, axis: \.z)
        let yExt = minMaxIndex(animPosWorld, axis: \.y)
        let paletteSource = (palette != nil) ? "explicit" : "restPose"

        tools.appendFbxImportLogLine(
            "[FBXImportSkelDiag] tag=\(tag) res=\(entry.name) geoId=\(entry.geometryId) modelGlobal{\(fbxFmtMatBasisAndT(entry.modelGlobal))} scale=\(String(format: "%.3f", Double(fbxPreviewMeshScale))) palette=\(paletteSource)"
        )

        if let meshAabbWorld {
            tools.appendFbxImportLogLine(
                "[FBXImportSkelDiag] meshWorldAabb min=\(fbxFmtVec3(meshAabbWorld.mn)) max=\(fbxFmtVec3(meshAabbWorld.mx))"
            )
        }
        if let bindAabbWorld {
            tools.appendFbxImportLogLine(
                "[FBXImportSkelDiag] bindWorldAabb min=\(fbxFmtVec3(bindAabbWorld.mn)) max=\(fbxFmtVec3(bindAabbWorld.mx)) joints=\(bindPosWorld.count)"
            )
        }
        if let animAabbWorld {
            tools.appendFbxImportLogLine(
                "[FBXImportSkelDiag] animWorldAabb min=\(fbxFmtVec3(animAabbWorld.mn)) max=\(fbxFmtVec3(animAabbWorld.mx)) joints=\(animPosWorld.count)"
            )
        }
        if let zExt {
            tools.appendFbxImportLogLine(
                "[FBXImportSkelDiag] worldZ minJoint=\(zExt.minIdx) pos=\(fbxFmtVec3(animPosWorld[zExt.minIdx])) maxJoint=\(zExt.maxIdx) pos=\(fbxFmtVec3(animPosWorld[zExt.maxIdx]))"
            )
        }
        if let yExt {
            tools.appendFbxImportLogLine(
                "[FBXImportSkelDiag] worldY minJoint=\(yExt.minIdx) pos=\(fbxFmtVec3(animPosWorld[yExt.minIdx])) maxJoint=\(yExt.maxIdx) pos=\(fbxFmtVec3(animPosWorld[yExt.maxIdx]))"
            )
        }
        if bindPosLocal.indices.contains(0) {
            tools.appendFbxImportLogLine(
                "[FBXImportSkelDiag] joint0 bindLocal=\(fbxFmtVec3(bindPosLocal[0])) bindWorld=\(fbxFmtVec3(bindPosWorld[0])) animLocal=\(fbxFmtVec3(animPosLocal[0])) animWorld=\(fbxFmtVec3(animPosWorld[0]))"
            )
        }
    }

    private func fbxLogPhase2VsPhase3BindDiag(
        tools: MotionEditorToolState,
        entry: FbxPreviewMeshEntry,
        skin: FBXSkinningExtractor.SkinningData,
        tag: String
    ) {
        guard !fbxGlobalSkeletonRestGlobalsModel.isEmpty,
              fbxGlobalSkeletonRestGlobalsModel.count == skin.jointParents.count,
              skin.jointBindGlobalsModel.count == skin.jointParents.count
        else {
            tools.appendFbxImportLogLine("[FBXBindCompare] tag=\(tag) res=\(entry.name) skipped reason=missingGlobalRestOrCountMismatch")
            return
        }

        let projectedPhase2Local: [SIMD3<Float>] = fbxGlobalSkeletonRestGlobalsModel.map { g in
            let m = skin.meshInvBindGlobal * g
            return SIMD3<Float>(m.columns.3.x, m.columns.3.y, m.columns.3.z)
        }
        let phase3BindLocal: [SIMD3<Float>] = skin.jointBindGlobalsModel.map { m in
            SIMD3<Float>(m.columns.3.x, m.columns.3.y, m.columns.3.z)
        }

        let deltaLocal: [SIMD3<Float>] = zip(projectedPhase2Local, phase3BindLocal).map { a, b in
            b - a
        }
        let deltaAabb = fbxAabbOfPoints(deltaLocal)

        var maxDeltaIdx = 0
        var maxDeltaLen2: Float = -1
        for i in 0..<deltaLocal.count {
            let d2 = simd_length_squared(deltaLocal[i])
            if d2 > maxDeltaLen2 {
                maxDeltaLen2 = d2
                maxDeltaIdx = i
            }
        }
        let rootIdx = skin.jointParents.firstIndex(where: { $0 < 0 }) ?? 0
        let j1 = min(1, max(0, skin.jointParents.count - 1))

        let avgDelta: SIMD3<Float> = {
            guard !deltaLocal.isEmpty else { return .zero }
            let sum = deltaLocal.reduce(SIMD3<Float>(repeating: 0), +)
            return sum / Float(deltaLocal.count)
        }()

        tools.appendFbxImportLogLine(
            "[FBXBindCompare] tag=\(tag) res=\(entry.name) meshInvBindGlobal{\(fbxFmtMatBasisAndT(skin.meshInvBindGlobal))}"
        )
        if let deltaAabb {
            tools.appendFbxImportLogLine(
                "[FBXBindCompare] deltaLocalAabb min=\(fbxFmtVec3(deltaAabb.mn)) max=\(fbxFmtVec3(deltaAabb.mx)) avg=\(fbxFmtVec3(avgDelta))"
            )
        }
        if projectedPhase2Local.indices.contains(rootIdx), phase3BindLocal.indices.contains(rootIdx) {
            tools.appendFbxImportLogLine(
                "[FBXBindCompare] root j=\(rootIdx) phase2ProjectedLocal=\(fbxFmtVec3(projectedPhase2Local[rootIdx])) phase3BindLocal=\(fbxFmtVec3(phase3BindLocal[rootIdx])) delta=\(fbxFmtVec3(deltaLocal[rootIdx]))"
            )
        }
        if projectedPhase2Local.indices.contains(j1), phase3BindLocal.indices.contains(j1) {
            tools.appendFbxImportLogLine(
                "[FBXBindCompare] j1 phase2ProjectedLocal=\(fbxFmtVec3(projectedPhase2Local[j1])) phase3BindLocal=\(fbxFmtVec3(phase3BindLocal[j1])) delta=\(fbxFmtVec3(deltaLocal[j1]))"
            )
        }
        if projectedPhase2Local.indices.contains(maxDeltaIdx), phase3BindLocal.indices.contains(maxDeltaIdx) {
            tools.appendFbxImportLogLine(
                "[FBXBindCompare] maxDeltaJoint=\(maxDeltaIdx) phase2ProjectedLocal=\(fbxFmtVec3(projectedPhase2Local[maxDeltaIdx])) phase3BindLocal=\(fbxFmtVec3(phase3BindLocal[maxDeltaIdx])) delta=\(fbxFmtVec3(deltaLocal[maxDeltaIdx])) len=\(String(format: "%.3f", Double(sqrt(max(0, maxDeltaLen2)))))"
            )
        }
    }

    private func fbxLogCachedSkinSourceDiag(
        tools: MotionEditorToolState,
        entry: FbxPreviewMeshEntry,
        tag: String
    ) {
        let resource = fbxPreviewResource(for: entry)
        guard let lines = fbxPreviewSkinSourceDiagByMeshResource[resource], !lines.isEmpty else {
            tools.appendFbxImportLogLine("[FBXSkinSource] tag=\(tag) res=\(entry.name) geoId=\(entry.geometryId) diag=none")
            return
        }
        tools.appendFbxImportLogLine("[FBXSkinSource] tag=\(tag) res=\(entry.name) geoId=\(entry.geometryId) lines=\(lines.count)")
        for line in lines {
            tools.appendFbxImportLogLine("[FBXSkinSource] tag=\(tag) res=\(entry.name) \(line)")
        }
    }

    private func fbxGeometryBindSource(for entry: FbxPreviewMeshEntry) -> String? {
        let resource = fbxPreviewResource(for: entry)
        guard let lines = fbxPreviewSkinSourceDiagByMeshResource[resource] else { return nil }
        for line in lines {
            guard let range = line.range(of: "geometryBindSource=") else { continue }
            let suffix = line[range.upperBound...]
            if let token = suffix.split(separator: " ").first, !token.isEmpty {
                return String(token)
            }
        }
        return nil
    }

    private func fbxMeshSpaceBindCenterDelta(
        entry: FbxPreviewMeshEntry,
        skin: FBXSkinningExtractor.SkinningData
    ) -> SIMD3<Float>? {
        let meshLocalCenter = fbxAabbCenter(min: entry.boundsMin, max: entry.boundsMax)
        let bindLocalPos: [SIMD3<Float>] = skin.jointBindGlobalsModel.map { m in
            SIMD3<Float>(m.columns.3.x, m.columns.3.y, m.columns.3.z)
        }
        guard let bindLocalAabb = fbxAabbOfPoints(bindLocalPos) else { return nil }
        return fbxAabbCenter(min: bindLocalAabb.mn, max: bindLocalAabb.mx) - meshLocalCenter
    }

    private func fbxBindCompareMaxDelta(
        skin: FBXSkinningExtractor.SkinningData
    ) -> Float? {
        guard !fbxGlobalSkeletonRestGlobalsModel.isEmpty,
              fbxGlobalSkeletonRestGlobalsModel.count == skin.jointParents.count,
              skin.jointBindGlobalsModel.count == skin.jointParents.count else { return nil }
        var maxLen2: Float = 0
        for j in 0..<skin.jointParents.count {
            let projected = skin.meshInvBindGlobal * fbxGlobalSkeletonRestGlobalsModel[j]
            let projectedLocal = SIMD3<Float>(projected.columns.3.x, projected.columns.3.y, projected.columns.3.z)
            let bindLocal = SIMD3<Float>(
                skin.jointBindGlobalsModel[j].columns.3.x,
                skin.jointBindGlobalsModel[j].columns.3.y,
                skin.jointBindGlobalsModel[j].columns.3.z
            )
            maxLen2 = max(maxLen2, simd_length_squared(bindLocal - projectedLocal))
        }
        return sqrt(maxLen2)
    }

    private func fbxLogPhase3AcceptanceSummary(
        tools: MotionEditorToolState,
        entry: FbxPreviewMeshEntry,
        skin: FBXSkinningExtractor.SkinningData,
        tag: String
    ) {
        let bindSource = fbxGeometryBindSource(for: entry) ?? "unknown"
        let centerDelta = fbxMeshSpaceBindCenterDelta(entry: entry, skin: skin) ?? .zero
        let centerDeltaLen = simd_length(centerDelta)
        let maxBindDelta = fbxBindCompareMaxDelta(skin: skin)
        let maxBindDeltaText = maxBindDelta.map { String(format: "%.3f", Double($0)) } ?? "unavailable"
        let bindCompareState = (maxBindDelta != nil) ? "ok" : "unavailable"
        tools.appendFbxImportLogLine(
            "[FBXPhase3Diag] tag=\(tag) res=\(entry.name) geoId=\(entry.geometryId) bindSource=\(bindSource) bindCenterDelta=\(fbxFmtVec3(centerDelta)) bindCenterDeltaLen=\(String(format: "%.3f", Double(centerDeltaLen))) bindCompareMaxDelta=\(maxBindDeltaText) bindCompare=\(bindCompareState) zeroW=\(skin.verticesZeroWeight) missingBind=\(skin.jointsMissingClusterBind)"
        )
    }

    private func fbxLogImportedSkinDiagnostics(
        tools: MotionEditorToolState,
        entry: FbxPreviewMeshEntry,
        skin: FBXSkinningExtractor.SkinningData,
        palette: [simd_float4x4]?,
        tag: String
    ) {
        fbxLogImportedPreviewAlignmentDiag(
            tools: tools,
            entry: entry,
            skin: skin,
            palette: palette,
            tag: tag
        )
        fbxLogCachedSkinSourceDiag(
            tools: tools,
            entry: entry,
            tag: tag
        )
        fbxLogMeshSpaceDiag(
            tools: tools,
            entry: entry,
            skin: skin,
            tag: tag
        )
        fbxLogPhase2VsPhase3BindDiag(
            tools: tools,
            entry: entry,
            skin: skin,
            tag: tag
        )
        fbxLogPhase3AcceptanceSummary(
            tools: tools,
            entry: entry,
            skin: skin,
            tag: tag
        )
    }

    private func currentSelectedImportedPreviewContext() -> (index: Int, entry: FbxPreviewMeshEntry, resource: RenderMeshResource, modelMatrix: simd_float4x4)? {
        guard let resource = fbxPreviewSelectedMeshResource,
              let match = importedPreviewEntry(for: resource) else { return nil }
        let idx = match.index
        let entry = match.entry
        let modelMatrix = entry.modelGlobal * simd_float4x4.scaleUniform(fbxPreviewMeshScale)
        return (idx, entry, resource, modelMatrix)
    }

    private func fbxPreviewResource(named name: String) -> RenderMeshResource {
        .fbx(name: name)
    }

    private func fbxPreviewResource(for entry: FbxPreviewMeshEntry) -> RenderMeshResource {
        fbxPreviewResource(named: entry.name)
    }

    private func currentActiveCharacterAnchorResource() -> RenderMeshResource? {
        activeCharacterAnchorMeshResource ?? activePreviewMeshResource
    }

    private func currentFbxPreviewImportedAssetHandles(assets: AssetManager) -> [ImportedSkeletonAssetHandle] {
        var ordered: [ImportedSkeletonAssetHandle] = []
        var seen: Set<ImportedSkeletonAssetHandle> = []
        for entry in fbxPreviewMeshes {
            let resource = fbxPreviewResource(for: entry)
            guard let handle = assets.getImportedSkeletonAssetHandle(for: resource),
                  seen.insert(handle).inserted else { continue }
            ordered.append(handle)
        }
        return ordered
    }

    private func currentRuntimeSkeletalAsset(assets: AssetManager) -> RuntimeSkeletalAssetFacts? {
        guard let resource = currentActiveCharacterAnchorResource() else { return nil }
        return assets.getOrLoadRuntimeSkeletalAsset(for: resource)
    }

    private func currentActiveCharacterMeshEntries(assets: AssetManager) -> [RuntimeSkeletalAssetMeshEntry] {
        currentRuntimeSkeletalAsset(assets: assets)?.meshEntries ?? []
    }

    private func currentActiveMeshEntry(assets: AssetManager) -> RuntimeSkeletalAssetMeshEntry? {
        guard let resource = activePreviewMeshResource else { return nil }
        return currentRuntimeSkeletalAsset(assets: assets)?.meshEntry(for: resource)
    }

    private func previewDisplayState(
        for source: MotionEditorToolState.PreviewSource
    ) -> MotionEditorToolState.PreviewDisplayState {
        previewDisplayStateBySource[source] ?? MotionEditorToolState.PreviewDisplayState.default(for: source)
    }

    private func setPreviewDisplayState(
        _ state: MotionEditorToolState.PreviewDisplayState,
        for source: MotionEditorToolState.PreviewSource
    ) {
        previewDisplayStateBySource[source] = state
    }

    @discardableResult
    private func refreshPreviewDisplayStateCache(
        tools: MotionEditorToolState,
        source: MotionEditorToolState.PreviewSource
    ) -> (old: MotionEditorToolState.PreviewDisplayState, new: MotionEditorToolState.PreviewDisplayState, changed: Bool) {
        let oldState = previewDisplayState(for: source)
        let newState = tools.getPreviewDisplayState(source: source)
        if oldState == newState {
            return (oldState, oldState, false)
        }
        setPreviewDisplayState(newState, for: source)
        if source == .fbx, oldState.skinningEnabled != newState.skinningEnabled {
            fbxPosePersistenceDiagLastSummary = nil
        }
        return (oldState, newState, true)
    }

    private func activePreviewDisplayState() -> MotionEditorToolState.PreviewDisplayState {
        previewDisplayState(for: activePreviewSource)
    }

    private func activePreviewUniformScale() -> Float {
        activePreviewDisplayState().scale
    }

    private func activePreviewShadingMode() -> MeshShadingMode {
        switch activePreviewDisplayState().shadingMode {
        case .solidSmooth:
            return .litLambert
        case .solidFlat:
            return .flatLambert
        case .unlit:
            return .unlitVertexColor
        case .matcap:
            return .matcap
        case .normalDebug:
            return .normalDebug
        }
    }

    private func activePreviewLightingRig() -> RenderLightingRig {
        switch activePreviewDisplayState().lightingPreset {
        case .headlight:
            return RenderLightingRig.headlightPoint()
        case .boostedHeadlight:
            return RenderLightingRig.boostedPreviewHeadlight()
        case .threePointPreview:
            return RenderLightingRig.threePointPreview()
        }
    }

    private func activePreviewBackfaceCullingEnabled() -> Bool {
        activePreviewDisplayState().backfaceCullingEnabled
    }

    private func activePreviewMeshSkinningEnabled() -> Bool {
        activePreviewDisplayState().skinningEnabled
    }

    private func activePreviewSkeletonEditingEnabled() -> Bool {
        switch activePreviewSource {
        case .glb:
            return true
        case .fbx:
            return fbxPreviewSkeletonEditableEnabled
        }
    }

    private func activeMeshPoseController() -> MotionEditorSkeletonGizmoController {
        switch activePreviewSource {
        case .glb:
            return gizmoController
        case .fbx:
            return fbxGizmoController
        }
    }

    private func currentActiveMeshModelMatrix(assets: AssetManager) -> simd_float4x4 {
        let modelGlobal = currentActiveMeshEntry(assets: assets)?.modelGlobal ?? matrix_identity_float4x4
        return modelGlobal * simd_float4x4.scaleUniform(activePreviewUniformScale())
    }

    private func runtimeMeshSkinning(
        for resource: RenderMeshResource,
        assets: AssetManager
    ) -> RuntimeMeshSkinningFacts? {
        assets.getOrLoadRuntimeMeshSkinningFacts(for: resource)
    }

    private func importedDiagnosticSkinning(
        for resource: RenderMeshResource,
        assets: AssetManager
    ) -> FBXSkinningExtractor.SkinningData? {
        assets.getImportedMeshSkinningFacts(for: resource)?.skinning
    }

    private func runtimeSkeletonFacts(assets: AssetManager) -> RuntimeSkeletonFacts? {
        currentRuntimeSkeletalAsset(assets: assets)?.skeleton
    }

    private func runtimeSkeletonDebugFacts(assets: AssetManager) -> ImportedSkeletonDebugFacts? {
        guard let skeleton = runtimeSkeletonFacts(assets: assets) else { return nil }
        return ImportedSkeletonDebugFacts(runtimeSkeleton: skeleton)
    }

    private func runtimeSkeletonLines(assets: AssetManager) -> GltfSkeletonLoader.SkeletonLines? {
        guard let skel = runtimeSkeletonFacts(assets: assets),
              !skel.jointParents.isEmpty,
              skel.jointParents.count == skel.jointBindPositionsModel.count else { return nil }
        return GltfSkeletonLoader.SkeletonLines(
            jointParents: skel.jointParents,
            jointPositionsModel: skel.jointBindPositionsModel
        )
    }

    private func runtimeSkeletonRestGlobals(assets: AssetManager) -> [simd_float4x4] {
        runtimeSkeletonFacts(assets: assets)?.jointBindGlobalsModel ?? []
    }

    private func currentSelectedImportedPreviewPaletteModel(assets: AssetManager) -> [simd_float4x4]? {
        guard let selected = currentSelectedImportedPreviewContext(),
              let globalsAnimated = fbxGlobalTestPoseGlobals else { return nil }
        return runtimePaletteForMesh(
            resource: selected.resource,
            assets: assets,
            globalsAnimated: globalsAnimated
        )
    }

    private func runtimeAnimatedGlobalsFromMeshPalette(
        paletteMesh: [simd_float4x4],
        sourceSkin: RuntimeMeshSkinningFacts
    ) -> [simd_float4x4]? {
        guard paletteMesh.count == sourceSkin.inverseBindMatrices.count,
              paletteMesh.count == sourceSkin.jointParents.count,
              !paletteMesh.isEmpty else { return nil }
        let meshBindGlobal = simd_inverse(sourceSkin.assetToMeshBindTransform)
        var globalsAnimated: [simd_float4x4] = []
        globalsAnimated.reserveCapacity(paletteMesh.count)
        for j in 0..<paletteMesh.count {
            let jointGlobalMesh = paletteMesh[j] * simd_inverse(sourceSkin.inverseBindMatrices[j])
            globalsAnimated.append(meshBindGlobal * jointGlobalMesh)
        }
        return globalsAnimated
    }

    private func runtimePaletteForMesh(
        resource: RenderMeshResource,
        assets: AssetManager,
        globalsAnimated: [simd_float4x4]?
    ) -> [simd_float4x4]? {
        guard let skin = runtimeMeshSkinning(for: resource, assets: assets) else { return nil }
        guard let globalsAnimated,
              globalsAnimated.count == skin.inverseBindMatrices.count,
              globalsAnimated.count == skin.jointParents.count,
              !globalsAnimated.isEmpty else {
            return skin.jointMatricesRestPose
        }
        var paletteMesh: [simd_float4x4] = []
        paletteMesh.reserveCapacity(globalsAnimated.count)
        for j in 0..<globalsAnimated.count {
            let jointGlobalMesh = skin.assetToMeshBindTransform * globalsAnimated[j]
            paletteMesh.append(jointGlobalMesh * skin.inverseBindMatrices[j])
        }
        return paletteMesh
    }

    private func appendPreviewDiagLine(
        _ line: String,
        source: MotionEditorToolState.PreviewSource,
        tools: MotionEditorToolState
    ) {
        switch source {
        case .glb:
            tools.appendGlbPreviewLogLine(line)
        case .fbx:
            tools.appendFbxImportLogLine(line)
        }
    }

    private func previewDiagHandleLabel(
        for resource: RenderMeshResource?,
        assets: AssetManager
    ) -> String {
        guard let resource else { return "nil" }
        return assets.getOrLoadRuntimeSkeletalAsset(for: resource)?.handle.rawValue ?? "nil"
    }

    private func previewSelectedMeshResource(
        for source: MotionEditorToolState.PreviewSource
    ) -> RenderMeshResource? {
        switch source {
        case .glb:
            return glbPreviewSelectedMeshResource
        case .fbx:
            return fbxPreviewSelectedMeshResource
        }
    }

    private func previewJointDiagSnapshot(
        for source: MotionEditorToolState.PreviewSource
    ) -> PreviewJointDiagSnapshot? {
        switch source {
        case .glb:
            return glbJointDiagSnapshot
        case .fbx:
            return fbxJointDiagSnapshot
        }
    }

    private func setPreviewJointDiagSnapshot(
        _ snapshot: PreviewJointDiagSnapshot?,
        for source: MotionEditorToolState.PreviewSource
    ) {
        switch source {
        case .glb:
            glbJointDiagSnapshot = snapshot
        case .fbx:
            fbxJointDiagSnapshot = snapshot
        }
    }

    private func previewJointDiagSnapshotSummary(
        _ snapshot: PreviewJointDiagSnapshot?
    ) -> String {
        guard let snapshot else { return "nil" }
        return
            "mesh=\(snapshot.activeMeshLabel) handle=\(snapshot.handleLabel) " +
            "toolSelected=\(snapshot.toolSelectedJoint.map(String.init) ?? "nil") " +
            "selectedChild=\(snapshot.selectedChild.map(String.init) ?? "nil") " +
            "gizmoJoint=\(snapshot.gizmoJoint.map(String.init) ?? "nil")"
    }

    private func rememberCurrentJointSelectionDiagForActiveSource(
        tools: MotionEditorToolState,
        assets: AssetManager,
        reason: String
    ) {
        guard crossSourceJointDiagEnabled else { return }
        let source = activePreviewSource
        let controller = activeMeshPoseController()
        let selectedChild = selectedChildJointIndex
        let gizmoJoint = selectedChild.map { controller.resolveGizmoJointIndex(selectedChild: $0) }
        let resource = previewSelectedMeshResource(for: source) ?? activePreviewMeshResource
        let snapshot = PreviewJointDiagSnapshot(
            selectedChild: selectedChild,
            gizmoJoint: gizmoJoint,
            activeMeshLabel: resource?.debugIdentityLabel ?? "nil",
            handleLabel: previewDiagHandleLabel(for: resource, assets: assets),
            toolSelectedJoint: tools.getSelectedJointIndex()
        )
        setPreviewJointDiagSnapshot(snapshot, for: source)
        appendPreviewDiagLine(
            "[CrossSourceJointDiag][remember \(reason)] source=\(source.rawValue) \(previewJointDiagSnapshotSummary(snapshot)) controller{\(controller.debugCacheStateSummary())}",
            source: source,
            tools: tools
        )
        crossSourceJointDiagLastSummary = nil
    }

    private func logCrossSourceJointDiagIfNeeded(
        tools: MotionEditorToolState,
        assets: AssetManager,
        reason: String? = nil,
        force: Bool = false
    ) {
        guard crossSourceJointDiagEnabled else { return }
        let source = activePreviewSource
        let controller = activeMeshPoseController()
        let selectedChild = selectedChildJointIndex
        let gizmoJoint = selectedChild.map { controller.resolveGizmoJointIndex(selectedChild: $0) }
        let toolSelected = tools.getSelectedJointIndex()
        let summary =
            "activeSource=\(source.rawValue) activeMesh=\(activePreviewMeshResource?.debugIdentityLabel ?? "nil") " +
            "handle=\(previewDiagHandleLabel(for: activePreviewMeshResource, assets: assets)) " +
            "toolSelected=\(toolSelected.map(String.init) ?? "nil") " +
            "selectedChild=\(selectedChild.map(String.init) ?? "nil") " +
            "gizmoJoint=\(gizmoJoint.map(String.init) ?? "nil") " +
            "glbSaved{\(previewJointDiagSnapshotSummary(previewJointDiagSnapshot(for: .glb)))} " +
            "fbxSaved{\(previewJointDiagSnapshotSummary(previewJointDiagSnapshot(for: .fbx)))} " +
            "controller{\(controller.debugCacheStateSummary())}"
        guard force || summary != crossSourceJointDiagLastSummary else { return }
        let prefix = reason.map { "[CrossSourceJointDiag][\($0)] " } ?? "[CrossSourceJointDiag] "
        appendPreviewDiagLine(prefix + summary, source: source, tools: tools)
        crossSourceJointDiagLastSummary = summary
    }

    private func logPreviewOwnerDiagIfNeeded(
        tools: MotionEditorToolState,
        assets: AssetManager,
        reason: String? = nil,
        force: Bool = false
    ) {
        guard previewOwnerDiagEnabled else { return }
        let source = activePreviewSource
        let controller = activeMeshPoseController()
        let selectedChild = selectedChildJointIndex
        let gizmoJoint = selectedChild.map { controller.resolveGizmoJointIndex(selectedChild: $0) }
        let globalsSummary: String = {
            guard let globals = activeCharacterAnimatedGlobals else { return "nil" }
            return "count=\(globals.count)"
        }()
        let summary =
            "source=\(source.rawValue) activeMesh=\(activePreviewMeshResource?.debugIdentityLabel ?? "nil") " +
            "anchor=\(activeCharacterAnchorMeshResource?.debugIdentityLabel ?? "nil") " +
            "handle=\(currentRuntimeSkeletalAsset(assets: assets)?.handle.rawValue ?? "nil") " +
            "selectedChild=\(selectedChild.map(String.init) ?? "nil") " +
            "gizmoJoint=\(gizmoJoint.map(String.init) ?? "nil") target=\(controller.targetJoint.rawValue) " +
            "meshSkinned=\(activePreviewMeshSkinningEnabled()) skeletonEditable=\(activePreviewSkeletonEditingEnabled()) " +
            "testPose=\(source == .fbx ? fbxPreviewAutoTestPoseEnabled : false) " +
            "panelDrag=\(panelDragState.map { $0.axis.rawValue } ?? "nil") ringDrag=\(ringDragState != nil) " +
            "globals=\(globalsSummary) controller{\(controller.debugCacheStateSummary())}"
        guard force || summary != previewOwnerDiagLastSummary else { return }
        let prefix = reason.map { "[PreviewOwnerDiag][\($0)] " } ?? "[PreviewOwnerDiag] "
        appendPreviewDiagLine(prefix + summary, source: source, tools: tools)
        previewOwnerDiagLastSummary = summary
    }

    private func clearActiveSkeletonInteractionState(
        tools: MotionEditorToolState,
        reason: String
    ) {
        let source = activePreviewSource
        let oldSelectedChild = selectedChildJointIndex.map(String.init) ?? "nil"
        let oldHoveredChild = hoveredChildJointIndex.map(String.init) ?? "nil"
        let hadPanelDrag = (panelDragState != nil)
        let hadRingDrag = (ringDragState != nil)

        selectedChildJointIndex = nil
        hoveredChildJointIndex = nil
        panelDragState = nil
        ringDragState = nil
        ringHotAxis = nil
        suppressPickOneFrame = false
        tools.setSelectedJointIndex(nil, source: source)

#if DEBUG
        gizmoController.debugRingDragActive = false
        fbxGizmoController.debugRingDragActive = false
#endif

        if previewOwnerDiagEnabled {
            tools.appendFbxImportLogLine(
                "[FBXPanelSwitchDiag][clearInteraction] source=\(source.rawValue) reason=\(reason) oldSelectedChild=\(oldSelectedChild) oldHoveredChild=\(oldHoveredChild) " +
                "hadPanelDrag=\(hadPanelDrag) hadRingDrag=\(hadRingDrag)"
            )
        }
    }

    private func fbxPoseDiagHandleLabel(
        for resource: RenderMeshResource?,
        assets: AssetManager
    ) -> String {
        previewDiagHandleLabel(for: resource, assets: assets)
    }

    private func cachedCharacterAnimatedGlobals(
        handle: RuntimeSkeletalAssetHandle?
    ) -> [simd_float4x4]? {
        guard let handle else { return nil }
        return characterAnimatedGlobalsByHandle[handle]
    }

    private func cacheCharacterAnimatedGlobals(
        _ globals: [simd_float4x4]?,
        handle: RuntimeSkeletalAssetHandle?
    ) {
        guard let handle else { return }
        if let globals {
            characterAnimatedGlobalsByHandle[handle] = globals
        } else {
            characterAnimatedGlobalsByHandle.removeValue(forKey: handle)
        }
    }

    private func syncFbxPoseControllerFromCharacterGlobalsIfNeeded(
        tools: MotionEditorToolState,
        assets: AssetManager,
        controller: MotionEditorSkeletonGizmoController,
        activeSelectedSkin: RuntimeMeshSkinningFacts?,
        activeRuntimeAssetHandle: RuntimeSkeletalAssetHandle?,
        previousCharacterAnimatedGlobals: [simd_float4x4]?
    ) {
        guard activePreviewSource == .fbx,
              fbxPreviewSkeletonEditableEnabled,
              !fbxPreviewAutoTestPoseEnabled,
              let resource = activePreviewMeshResource,
              activeSelectedSkin != nil else {
            return
        }
        guard fbxPoseControllerHydratedMeshResource != resource else { return }
        guard let palette = runtimePaletteForMesh(
            resource: resource,
            assets: assets,
            globalsAnimated: previousCharacterAnimatedGlobals
        ) else {
            return
        }

        let restored = controller.restorePoseFromPaletteModel(palette)
        if fbxPosePersistenceDiagEnabled {
            tools.appendFbxImportLogLine(
                "[FBXPoseSwitchDiag][hydrate] mesh=\(resource.debugIdentityLabel) handle=\(activeRuntimeAssetHandle?.rawValue ?? "nil") restored=\(restored) " +
                "globalsCount=\(previousCharacterAnimatedGlobals?.count ?? 0) paletteCount=\(palette.count) controllerAfter{\(controller.debugCacheStateSummary())}"
            )
        }
        if restored {
            fbxPoseControllerHydratedMeshResource = resource
        }
    }

    private func logFbxPosePersistenceDiagIfNeeded(
        tools: MotionEditorToolState,
        assets: AssetManager,
        activePreviewEditActive: Bool,
        activeSelectedSkin: RuntimeMeshSkinningFacts?
    ) {
        guard fbxPosePersistenceDiagEnabled else { return }
        guard activePreviewSource == .fbx, fbxPreviewSkeletonEditableEnabled else {
            fbxPosePersistenceDiagLastSummary = nil
            return
        }

        let selectedLabel = fbxPreviewSelectedMeshResource?.debugIdentityLabel ?? "nil"
        let activeLabel = activePreviewMeshResource?.debugIdentityLabel ?? "nil"
        let selectedHandle = fbxPoseDiagHandleLabel(for: fbxPreviewSelectedMeshResource, assets: assets)
        let activeHandle = fbxPoseDiagHandleLabel(for: activePreviewMeshResource, assets: assets)
        let globalsSummary: String = {
            guard let globals = activeCharacterAnimatedGlobals else { return "nil" }
            return "count=\(globals.count)"
        }()
        let skinJointCount = activeSelectedSkin?.jointParents.count ?? -1
        let summary =
            "selected=\(selectedLabel) active=\(activeLabel) selectedHandle=\(selectedHandle) activeHandle=\(activeHandle) " +
            "editActive=\(activePreviewEditActive) meshSkinned=\(fbxPreviewSkinnedEnabled) " +
            "skeletonEditable=\(fbxPreviewSkeletonEditableEnabled) testPose=\(fbxPreviewAutoTestPoseEnabled) ringDrag=\(ringDragState != nil) " +
            "skinJoints=\(skinJointCount) globals=\(globalsSummary) controller{\(fbxGizmoController.debugCacheStateSummary())}"

        if summary != fbxPosePersistenceDiagLastSummary {
            tools.appendFbxImportLogLine("[FBXPoseSwitchDiag] \(summary)")
            fbxPosePersistenceDiagLastSummary = summary
        }
    }

    private func fbxModelXformExtrasSummary(doc: FBXDocument, modelId: Int64) -> String? {
        guard let objects = doc.findFirst(path: ["Objects"]) else { return nil }
        let models = objects.children(named: "Model")
        guard let modelNode = models.first(where: { firstInt64($0.properties) == modelId }) else { return nil }
        guard let props70 = modelNode.firstChild(named: "Properties70") else { return nil }

        // FBX exporters may use either with/without spaces. We check both spellings.
        let interest: Set<String> = [
            "PreRotation", "PostRotation", "RotationOrder",
            "GeometricTranslation", "GeometricRotation", "GeometricScaling",
            "Geometric Translation", "Geometric Rotation", "Geometric Scaling",
            "RotationOffset", "RotationPivot", "ScalingOffset", "ScalingPivot"
        ]

        @inline(__always)
        func nonZero(_ v: [Double], eps: Double = 1e-9) -> Bool {
            for x in v where abs(x) > eps { return true }
            return false
        }

        func fmtVec(_ v: [Double]) -> String {
            if v.isEmpty { return "[]" }
            // Most of these are vec3; keep it compact even if extra numbers exist.
            let k = min(3, v.count)
            let s = (0..<k).map { String(format: "%.3f", v[$0]) }.joined(separator: ",")
            if v.count > k { return "[\(s),...]" }
            return "[\(s)]"
        }

        var parts: [String] = []
        parts.reserveCapacity(8)

        for p in props70.children where p.name == "P" {
            guard let propName = firstString(p.properties) else { continue }
            guard interest.contains(propName) else { continue }
            let values = numericTail(p.properties)
            // RotationOrder is often an integer; keep it if present even if 0.
            if propName == "RotationOrder" {
                if !values.isEmpty { parts.append("\(propName)=\(values.map { String(format: "%.0f", $0) }.joined(separator: ","))") }
                continue
            }
            if values.count >= 3, nonZero(values) {
                parts.append("\(propName)=\(fmtVec(values))")
            }
        }

        guard !parts.isEmpty else { return nil }
        return parts.joined(separator: " ")
    }

    private func numericTail(_ props: [FBXProperty]) -> [Double] {
        var out: [Double] = []
        out.reserveCapacity(6)
        for p in props {
            switch p {
            case .double(let v): out.append(v)
            case .float(let v): out.append(Double(v))
            case .int64(let v): out.append(Double(v))
            case .int32(let v): out.append(Double(v))
            case .int16(let v): out.append(Double(v))
            default: break
            }
        }
        return out
    }

    private func firstInt64(_ props: [FBXProperty]) -> Int64? {
        for p in props {
            if case .int64(let v) = p { return v }
        }
        return nil
    }

    private func firstString(_ props: [FBXProperty]) -> String? {
        for p in props {
            if case .string(let s) = p { return s }
        }
        return nil
    }

    private struct PanelDragState {
        var jointIndex: Int
        var axis: MotionEditorGizmoAxis
        var axisLocal: SIMD3<Float>
        var appliedAngleRad: Float
    }
    private var panelDragState: PanelDragState? = nil
    private var suppressPickOneFrame: Bool = false

    private var prevPressedMouseButtons: Set<InputSystem.MouseButton> = []

    private struct RingDragState {
        var jointIndex: Int
        var axis: MotionEditorSkeletonGizmoController.GizmoAxis
        var frame: MotionEditorSkeletonGizmoController.GizmoFrame
        var axisLocal: SIMD3<Float>
        var startAngleRad: Float
        var prevAngleRad: Float
        var accumAngleRad: Float
        var appliedSnapAngleRad: Float
        var startExtraRot: simd_quatf

        // Latched config snapshot at drag start.
        var latchedFacingMode: RenderGizmoFacingMode
        var latchedTargetJoint: MotionEditorSkeletonGizmoController.GizmoTargetJoint
        var latchedDragMode: MotionEditorSkeletonGizmoController.GizmoDragMode
        var latchedSnapStepDeg: Float
        var latchedFixedSizeEnabled: Bool
        var latchedFixedDiameterPx: Float
    }
    private var ringDragState: RingDragState? = nil
    private var ringHotAxis: MotionEditorSkeletonGizmoController.GizmoAxis? = nil

#if DEBUG
    private var gizmoDbgLastPointerPx: CGPoint? = nil
    private var gizmoDbgLastHotAxis: MotionEditorSkeletonGizmoController.GizmoAxis? = nil
    private var gizmoDbgRemaining: Int = 600
#endif

    init() {
        var rig = OrbitCameraRig(target: SIMD3<Float>(0, 0, 1.0), distance: 3.2)
        // Match `Nier2BSkeletonViewerScene` initial camera tilt.
        rig.rotate(yawRadians: 0, pitchRadians: -0.45)
        self.orbitRig = rig
        fbxGizmoController.fixedWorldRadiusEnabled = true
        fbxGizmoController.fixedWorldRadius = 0.12
        fbxGlobalPoseController.fixedWorldRadiusEnabled = true
        fbxGlobalPoseController.fixedWorldRadius = 0.12
    }

    func tick(ctx: MotionEditorHostFrameContext) -> RenderFrame {
        // Important:
        // - InputSnapshot contains per-drain deltas; ensure we don't consume them twice.
        // - Tool events (UIKit/AppKit controls) are NOT tied to InputSnapshot serial, so we must
        //   drain and handle them even if raw input serial is unchanged.
        let toolEvents = ctx.tools.drainEvents()
        ensureGlbPreviewSnapshotLoaded(tools: ctx.tools, assets: ctx.assets)
        syncActivePreviewState(tools: ctx.tools)
        let hasToolEvents = !toolEvents.isEmpty
        if ctx.rawInput.serial == lastConsumedInputSerial, !hasToolEvents {
            logCrossSourceJointDiagIfNeeded(
                tools: ctx.tools,
                assets: ctx.assets,
                reason: "earlyReturn"
            )
            return makeFrame(viewportLayout: ctx.viewportLayout, skeletonStyleMode: ctx.tools.getSkeletonStyleMode(), assets: ctx.assets)
        }
        if ctx.rawInput.serial != lastConsumedInputSerial {
            lastConsumedInputSerial = ctx.rawInput.serial
        }

        let vpRect: CGRect = {
            if let first = ctx.viewportLayout.viewports.first {
                return first.rectPxTopLeft
            }
            let sz = ctx.display.windowPixelSize
            return CGRect(x: 0, y: 0, width: sz.width, height: sz.height)
        }()
        let activeRuntimeAsset = currentRuntimeSkeletalAsset(assets: ctx.assets)
        let activeRuntimeAssetHandle = activeRuntimeAsset?.handle
        let previousCharacterAnimatedGlobals = cachedCharacterAnimatedGlobals(handle: activeRuntimeAssetHandle)
        activeCharacterAnimatedGlobals = previousCharacterAnimatedGlobals

        // Scheme A:
        // - Test Pose is defined in a single asset-level skeleton space (shared across all meshes).
        // - For the selected mesh, we convert that asset pose into a per-mesh palette for GPU skinning.
        let selectedImportedPreviewContext = currentSelectedImportedPreviewContext()
        let selectedImportedSkin: RuntimeMeshSkinningFacts? = {
            guard let selected = selectedImportedPreviewContext else { return nil }
            return runtimeMeshSkinning(for: selected.resource, assets: ctx.assets)
        }()
        let activeSelectedSkin: RuntimeMeshSkinningFacts? = {
            guard let resource = activePreviewMeshResource else { return nil }
            return runtimeMeshSkinning(for: resource, assets: ctx.assets)
        }()
        let activeGizmoController = activeMeshPoseController()
        let activePreviewEditActive: Bool = {
            guard activePreviewSkeletonEditingEnabled(),
                  let resource = activePreviewMeshResource,
                  activeSelectedSkin != nil,
                  activeGizmoController.ensureSkeletonLoadedIfNeeded(
                    assets: ctx.assets,
                    resource: resource
                  ) != nil
            else {
                activeGizmoController.clearLoadedSkeletonCache()
                return false
            }
            _ = activeGizmoController.ensureSkeletonLinesLoadedIfNeeded(
                assets: ctx.assets,
                resource: resource
            )
            activeGizmoController.ensureEditPoseCaches()
            if activeGizmoController.paletteJointMatricesModel == nil {
                _ = activeGizmoController.rebuildPalette()
            }
            return true
        }()
        let importedPreviewEditActive = (activePreviewSource == .fbx && activePreviewEditActive)
        let activeGizmoModelMatrix = currentActiveMeshModelMatrix(assets: ctx.assets)
        if !activePreviewEditActive {
            hoveredChildJointIndex = nil
            panelDragState = nil
            ringDragState = nil
            ringHotAxis = nil
#if DEBUG
            activeGizmoController.debugRingDragActive = false
#endif
        }
        fbxGlobalTestPoseGlobals = nil
        syncFbxPoseControllerFromCharacterGlobalsIfNeeded(
            tools: ctx.tools,
            assets: ctx.assets,
            controller: activeGizmoController,
            activeSelectedSkin: activeSelectedSkin,
            activeRuntimeAssetHandle: activeRuntimeAssetHandle,
            previousCharacterAnimatedGlobals: previousCharacterAnimatedGlobals
        )

        if activePreviewSource == .fbx,
           fbxPreviewSkeletonEditableEnabled,
           fbxPreviewAutoTestPoseEnabled,
           let selectedImportedContext = selectedImportedPreviewContext,
           let skin = selectedImportedSkin,
           let runtimeAsset = activeRuntimeAsset,
           let globalDbg = runtimeSkeletonDebugFacts(assets: ctx.assets),
           let _ = fbxGlobalPoseController.ensureSkeletonLoadedIfNeeded(
                assetHandle: runtimeAsset.handle,
                skeleton: globalDbg
           ) {
            _ = fbxGlobalPoseController.ensureSkeletonLinesLoadedIfNeeded(
                assetHandle: runtimeAsset.handle,
                skeleton: globalDbg
            )
            fbxGlobalPoseController.ensureEditPoseCaches()
            if fbxGlobalPoseController.paletteJointMatricesModel == nil {
                _ = fbxGlobalPoseController.rebuildPalette()
            }

            // Apply deterministic rotation on the GLOBAL skeleton (joint #1 local Y).
            if globalDbg.jointParents.count > 1 {
                let j = 1
                let t = Float(CFAbsoluteTimeGetCurrent())
                let angle = sin(t * 0.7) * (25.0 * (Float.pi / 180.0))
                let start = simd_quatf(angle: 0, axis: SIMD3<Float>(0, 0, 1))
                fbxGlobalPoseController.applyRotationAbsolute(
                    jointIndex: j,
                    axisLocal: SIMD3<Float>(0, 1, 0),
                    angleRad: angle,
                    startExtraRot: start
                )
            }

            // Reconstruct GLOBAL animated joint globals from palette:
            // paletteGlobal = globalAnimated * invBindGlobal
            // => globalAnimated = paletteGlobal * inverse(invBindGlobal)
            if let paletteGlobal = fbxGlobalPoseController.paletteJointMatricesModel,
               paletteGlobal.count == globalDbg.inverseBindMatrices.count,
               !paletteGlobal.isEmpty {
                activeCharacterAnimatedGlobals = zip(paletteGlobal, globalDbg.inverseBindMatrices).map { palette, invBind in
                    palette * simd_inverse(invBind)
                }
                cacheCharacterAnimatedGlobals(activeCharacterAnimatedGlobals, handle: runtimeAsset.handle)
                fbxGlobalTestPoseGlobals = activeCharacterAnimatedGlobals
            }
            let selectedTestPosePaletteModel = currentSelectedImportedPreviewPaletteModel(assets: ctx.assets)

            // Diagnostic: locate joint #1 position across reference spaces (Phase2 global rest vs Phase3 mesh-local bind/anim).
            // Throttle to avoid log spam.
            do {
                let now = CFAbsoluteTimeGetCurrent()
                if now - fbxJoint1DiagLastLogTime > 1.0,
                   fbxPreviewAutoTestPoseEnabled,
                   let palette = selectedTestPosePaletteModel,
                   palette.count == skin.inverseBindMatrices.count,
                   palette.count == skin.jointParents.count,
                   palette.indices.contains(1),
                   skin.jointBindGlobalsModel.indices.contains(1),
                   skin.inverseBindMatrices.indices.contains(1) {
                    fbxJoint1DiagLastLogTime = now

                    let e = selectedImportedContext.entry
                    let selectedIdx = selectedImportedContext.index
                    let s = fbxPreviewMeshScale
                    let modelMatrix = e.modelGlobal * simd_float4x4.scaleUniform(s)

                    // Phase2: global rest joint position (FBX global rest space). In debug rendering, we apply scale only.
                    let j2Global: SIMD3<Float> = {
                        guard let skel2 = runtimeSkeletonLines(assets: ctx.assets),
                              skel2.jointPositionsModel.indices.contains(1) else { return SIMD3<Float>(0, 0, 0) }
                        return skel2.jointPositionsModel[1]
                    }()
                    let j2World = j2Global * s

                    // Phase3: bind global for joint #1 in mesh MODEL (local) space.
                    let jb = skin.jointBindGlobalsModel[1]
                    let jBindLocal = SIMD3<Float>(jb.columns.3.x, jb.columns.3.y, jb.columns.3.z)
                    let jBindWorld = fbxMulPoint(modelMatrix, jBindLocal)

                    // Phase3: animated joint global for joint #1 in mesh MODEL (local) space (derived from palette).
                    // palette = globalAnimated * invBind  => globalAnimated = palette * inverse(invBind)
                    let jAnim = palette[1] * simd_inverse(skin.inverseBindMatrices[1])
                    let jAnimLocal = SIMD3<Float>(jAnim.columns.3.x, jAnim.columns.3.y, jAnim.columns.3.z)
                    let jAnimWorld = fbxMulPoint(modelMatrix, jAnimLocal)

                    let dAnimVsBindW = jAnimWorld - jBindWorld
                    let dAnimVsPhase2W = jAnimWorld - j2World

                    ctx.tools.appendFbxImportLogLine(
                        "[FBXJ1Diag] res=\(e.name) sel=\(selectedIdx) modelGlobal{\(fbxFmtMatBasisAndT(e.modelGlobal))} scale=\(String(format: "%.3f", Double(s))) " +
                        "j1_phase2Global=\(fbxFmtVec3(j2Global)) j1_phase2World=\(fbxFmtVec3(j2World)) " +
                        "j1_bindLocal=\(fbxFmtVec3(jBindLocal)) j1_bindWorld=\(fbxFmtVec3(jBindWorld)) " +
                        "j1_animLocal=\(fbxFmtVec3(jAnimLocal)) j1_animWorld=\(fbxFmtVec3(jAnimWorld)) " +
                        "dAnimVsBindW=\(fbxFmtVec3(dAnimVsBindW)) dAnimVsPhase2W=\(fbxFmtVec3(dAnimVsPhase2W))"
                    )
                }
            }

            // Update animated skeleton debug lines from the current palette so the user can SEE bones moving.
            if let palette = selectedTestPosePaletteModel,
               palette.count == skin.inverseBindMatrices.count,
               palette.count == skin.jointParents.count,
               !palette.isEmpty {
                // Align debug skeleton lines with the preview mesh placement.
                // - `pos` below is in mesh MODEL space (same as skinning palette space).
                // - `debugLineBatches` are rendered in WORLD space (proj * view), so we must apply the mesh modelMatrix.
                let e = selectedImportedContext.entry
                let modelMatrix = e.modelGlobal * simd_float4x4.scaleUniform(fbxPreviewMeshScale)

                // palette[j] = jointGlobal[j] * inverseBind[j]  =>  jointGlobal = palette * inverse(inverseBind)
                var globals: [simd_float4x4] = []
                globals.reserveCapacity(palette.count)
                for j in 0..<palette.count {
                    globals.append(palette[j] * simd_inverse(skin.inverseBindMatrices[j]))
                }
                let pos: [SIMD3<Float>] = globals.map { m in
                    SIMD3<Float>(m.columns.3.x, m.columns.3.y, m.columns.3.z)
                }
                var vtx: [RenderLineVertex] = []
                vtx.reserveCapacity(palette.count * 2)
                let col = SIMD3<Float>(0.15, 0.95, 0.35)
                for j in 0..<skin.jointParents.count {
                    let p = skin.jointParents[j]
                    if p < 0 || p >= pos.count { continue }
                    let wp = fbxMulPoint(modelMatrix, pos[p])
                    let wj = fbxMulPoint(modelMatrix, pos[j])
                    vtx.append(RenderLineVertex(positionWorld: wp, color: col))
                    vtx.append(RenderLineVertex(positionWorld: wj, color: col))
                }
            }
        } else if activePreviewEditActive,
                  let selectedSkin = activeSelectedSkin,
                  let selectedPalette = activeGizmoController.paletteJointMatricesModel {
            activeCharacterAnimatedGlobals = runtimeAnimatedGlobalsFromMeshPalette(
                paletteMesh: selectedPalette,
                sourceSkin: selectedSkin
            )
            cacheCharacterAnimatedGlobals(activeCharacterAnimatedGlobals, handle: activeRuntimeAssetHandle)
            if activePreviewSource == .fbx, let resource = activePreviewMeshResource {
                fbxPoseControllerHydratedMeshResource = resource
            }
            if activePreviewSource == .fbx {
                fbxGlobalTestPoseGlobals = activeCharacterAnimatedGlobals
            }
        }
        logFbxPosePersistenceDiagIfNeeded(
            tools: ctx.tools,
            assets: ctx.assets,
            activePreviewEditActive: activePreviewEditActive,
            activeSelectedSkin: activeSelectedSkin
        )

        // Defaults (align with Nier2B viewer), but freeze the interaction config while dragging.
        if let st = ringDragState {
            activeGizmoController.dragMode = st.latchedDragMode
            activeGizmoController.targetJoint = st.latchedTargetJoint
            activeGizmoController.facingMode = st.latchedFacingMode
            activeGizmoController.snapStepDeg = st.latchedSnapStepDeg
            activeGizmoController.fixedSizeEnabled = st.latchedFixedSizeEnabled
            activeGizmoController.fixedDiameterPx = st.latchedFixedDiameterPx
        } else {
            activeGizmoController.dragMode = .delta
            activeGizmoController.targetJoint = .parent
            activeGizmoController.facingMode = ctx.tools.getGizmoFacingMode()
            activeGizmoController.snapStepDeg = 15.0
            activeGizmoController.fixedSizeEnabled = ctx.tools.getGizmoFixedSizeEnabled()
            activeGizmoController.fixedDiameterPx = ctx.tools.getGizmoFixedDiameterPx()
        }

        // Consume native panel events (slider-driven rotation edits).
        // Always handle FBX import events, regardless of current gizmo drag state.
        for e in toolEvents {
            switch e {
            case .fbxImportRunA2_2A:
                runFbxImportA2_2A(tools: ctx.tools, assets: ctx.assets)

            case .previewDisplayStateCommit(let source):
                let result = refreshPreviewDisplayStateCache(tools: ctx.tools, source: source)
                guard result.changed else { break }
                if result.old.shadingMode != result.new.shadingMode {
                    appendPreviewDiagLine(
                        "[PreviewDisplay] shading=\(result.new.shadingMode.rawValue)",
                        source: source,
                        tools: ctx.tools
                    )
                }
                if result.old.lightingPreset != result.new.lightingPreset {
                    appendPreviewDiagLine(
                        "[PreviewDisplay] lighting=\(result.new.lightingPreset.rawValue)",
                        source: source,
                        tools: ctx.tools
                    )
                }
                if result.old.backfaceCullingEnabled != result.new.backfaceCullingEnabled {
                    appendPreviewDiagLine(
                        "[PreviewDisplay] backfaceCulling=\(result.new.backfaceCullingEnabled)",
                        source: source,
                        tools: ctx.tools
                    )
                }

            case .fbxPreviewScaleCommit:
                _ = refreshPreviewDisplayStateCache(tools: ctx.tools, source: .fbx)

            case .fbxPreviewSkinnedEnabledCommit:
                _ = refreshPreviewDisplayStateCache(tools: ctx.tools, source: .fbx)

            case .fbxPreviewSkeletonEditableEnabledCommit:
                fbxPreviewSkeletonEditableEnabled = ctx.tools.getFbxPreviewSkeletonEditableEnabled()
                fbxPosePersistenceDiagLastSummary = nil
                previewOwnerDiagLastSummary = nil
                crossSourceJointDiagLastSummary = nil

            case .fbxPreviewAutoTestPoseEnabledCommit:
                fbxPreviewAutoTestPoseEnabled = ctx.tools.getFbxPreviewAutoTestPoseEnabled()
                fbxPosePersistenceDiagLastSummary = nil

            case .fbxPreviewShadingModeCommit:
                let result = refreshPreviewDisplayStateCache(tools: ctx.tools, source: .fbx)
                if result.old.shadingMode != result.new.shadingMode {
                    ctx.tools.appendFbxImportLogLine("[FBXPreview] shading=\(result.new.shadingMode.rawValue)")
                }

            case .fbxPreviewLightingPresetCommit:
                let result = refreshPreviewDisplayStateCache(tools: ctx.tools, source: .fbx)
                if result.old.lightingPreset != result.new.lightingPreset {
                    ctx.tools.appendFbxImportLogLine("[FBXPreview] lighting=\(result.new.lightingPreset.rawValue)")
                }

            case .fbxPreviewBackfaceCullingCommit:
                let result = refreshPreviewDisplayStateCache(tools: ctx.tools, source: .fbx)
                if result.old.backfaceCullingEnabled != result.new.backfaceCullingEnabled {
                    ctx.tools.appendFbxImportLogLine("[FBXPreview] backfaceCulling=\(result.new.backfaceCullingEnabled)")
                }

            case .previewClearLog:
                ctx.tools.clearPreviewLog()

            case .previewSelectMesh(let resource):
                let source: MotionEditorToolState.PreviewSource = {
                    if case .fbx = resource {
                        return .fbx
                    }
                    return .glb
                }()
                ctx.tools.setActivePreviewSource(source)
                activePreviewSource = source

                switch source {
                case .fbx:
                    let previousSelected = fbxPreviewSelectedMeshResource
                    let selected = importedPreviewEntry(for: resource).map { _ in resource }
                    fbxPreviewSelectedMeshResource = selected
                    ctx.tools.setPreviewSelectedMeshResource(selected, source: .fbx)
                    if fbxPosePersistenceDiagEnabled {
                        ctx.tools.appendFbxImportLogLine(
                            "[FBXPoseSwitchDiag][select] oldSelected=\(previousSelected?.debugIdentityLabel ?? "nil") oldHandle=\(fbxPoseDiagHandleLabel(for: previousSelected, assets: ctx.assets)) " +
                            "newSelected=\(selected?.debugIdentityLabel ?? "nil") newHandle=\(fbxPoseDiagHandleLabel(for: selected, assets: ctx.assets)) " +
                            "meshSkinned=\(fbxPreviewSkinnedEnabled) skeletonEditable=\(fbxPreviewSkeletonEditableEnabled) " +
                            "testPose=\(fbxPreviewAutoTestPoseEnabled) controllerBefore{\(fbxGizmoController.debugCacheStateSummary())}"
                        )
                        fbxPosePersistenceDiagLastSummary = nil
                    }
                    if let selected,
                       let match = importedPreviewEntry(for: selected) {
                        let e = match.entry
                        let resource = selected
                        if let mid = e.modelId {
                            if let extra = fbxPreviewModelXformExtrasByMeshResource[resource] {
                                ctx.tools.appendFbxImportLogLine("[FBXModelXform] select res=\(e.name) geoId=\(e.geometryId) modelId=\(mid) \(extra)")
                            } else {
                                ctx.tools.appendFbxImportLogLine("[FBXModelXform] select res=\(e.name) geoId=\(e.geometryId) modelId=\(mid) (no Pre/Post/Geometric* props detected)")
                            }
                        } else {
                            ctx.tools.appendFbxImportLogLine("[FBXModelXform] select res=\(e.name) geoId=\(e.geometryId) modelId=nil (geometry not bound to a Model?)")
                        }

                        // Extra diagnostics for investigating "FBX skeleton leaning back" + "selected skinned mesh shifts".
                        // Print placement matrix summary and a couple of bind/global points with/without placement applied.
                        let centerModel = (e.boundsMin + e.boundsMax) * 0.5
                        let centerWorld = fbxMulPoint(e.modelGlobal, centerModel)
                        ctx.tools.appendFbxImportLogLine("[FBXModelXformDbg] res=\(e.name) geoId=\(e.geometryId) modelGlobal {\(fbxFmtMatBasisAndT(e.modelGlobal))} centerModel=\(fbxFmtVec3(centerModel)) centerWorld=\(fbxFmtVec3(centerWorld))")

                        if let skin = importedDiagnosticSkinning(for: resource, assets: ctx.assets),
                           !skin.jointBindGlobalsModel.isEmpty {
                            let j0 = 0
                            let j1 = min(1, skin.jointBindGlobalsModel.count - 1)
                            let p0 = SIMD3<Float>(skin.jointBindGlobalsModel[j0].columns.3.x,
                                                  skin.jointBindGlobalsModel[j0].columns.3.y,
                                                  skin.jointBindGlobalsModel[j0].columns.3.z)
                            let p1 = SIMD3<Float>(skin.jointBindGlobalsModel[j1].columns.3.x,
                                                  skin.jointBindGlobalsModel[j1].columns.3.y,
                                                  skin.jointBindGlobalsModel[j1].columns.3.z)
                            let p0W = fbxMulPoint(e.modelGlobal, p0)
                            let p1W = fbxMulPoint(e.modelGlobal, p1)
                            ctx.tools.appendFbxImportLogLine("[FBXSkinDbg] res=\(e.name) geoId=\(e.geometryId) bindPosModel[j0]=\(fbxFmtVec3(p0)) bindPosWorld(j0)=\(fbxFmtVec3(p0W)) bindPosModel[j1]=\(fbxFmtVec3(p1)) bindPosWorld(j1)=\(fbxFmtVec3(p1W))")
                            ctx.tools.appendFbxImportLogLine("[FBXSkinDbg] res=\(e.name) geoId=\(e.geometryId) zeroW=\(skin.verticesZeroWeight) maxInf=\(skin.maxInfluencesBeforeClamp) dropW=\(String(format: "%.3f", Double(skin.droppedWeightSum))) missingBind=\(skin.jointsMissingClusterBind)")
                            fbxLogImportedSkinDiagnostics(
                                tools: ctx.tools,
                                entry: e,
                                skin: skin,
                                palette: nil,
                                tag: "selectMesh"
                            )
                        } else {
                            ctx.tools.appendFbxImportLogLine("[FBXSkinDbg] res=\(e.name) geoId=\(e.geometryId) skin=none")
                        }
                    }

                case .glb:
                    let selected = glbPreviewEntry(for: resource)?.meshResource
                    glbPreviewSelectedMeshResource = selected
                    ctx.tools.setPreviewSelectedMeshResource(selected, source: .glb)
                    if let selected,
                       let entry = glbPreviewEntry(for: selected) {
                        appendGlbPreviewSelectionLog(entry: entry, tools: ctx.tools)
                    }
                }

            case .gizmoSliderBegan, .gizmoSliderChanged, .gizmoSliderEnded:
                break
            }
        }
        syncActivePreviewState(tools: ctx.tools)

        if ringDragState == nil {
            for e in toolEvents {
                switch e {
                case .gizmoSliderBegan(let axis):
                    guard activePreviewEditActive else { break }
                    guard let selectedChildJointIndex else { break }
                    let gizmoJoint = activeGizmoController.resolveGizmoJointIndex(selectedChild: selectedChildJointIndex)
                    let axisLocal = activeGizmoController.axisLocalForStart(
                        axis: axis,
                        jointIndex: gizmoJoint,
                        viewMatrix: orbitRig.viewMatrix,
                        modelMatrix: activeGizmoModelMatrix
                    )
                    panelDragState = PanelDragState(
                        jointIndex: gizmoJoint,
                        axis: axis,
                        axisLocal: axisLocal,
                        appliedAngleRad: 0
                    )
                    logPreviewOwnerDiagIfNeeded(
                        tools: ctx.tools,
                        assets: ctx.assets,
                        reason: "gizmoPanelBegin axis=\(axis.rawValue)",
                        force: true
                    )
                    logCrossSourceJointDiagIfNeeded(
                        tools: ctx.tools,
                        assets: ctx.assets,
                        reason: "gizmoPanelBegin axis=\(axis.rawValue)",
                        force: true
                    )

                case .gizmoSliderChanged(let axis, let valueDeg):
                    guard activePreviewEditActive else {
                        panelDragState = nil
                        break
                    }
                    guard var st = panelDragState, st.axis == axis else { break }
                    let targetRad = valueDeg * (Float.pi / 180)
                    let deltaApply = targetRad - st.appliedAngleRad
                    if abs(deltaApply) > 1e-7 {
                        activeGizmoController.applyRotationDelta(
                            jointIndex: st.jointIndex,
                            axisLocal: st.axisLocal,
                            deltaAngleRad: deltaApply
                        )
                        st.appliedAngleRad = targetRad
                        panelDragState = st
                    }

                case .gizmoSliderEnded(let axis):
                    guard activePreviewEditActive else {
                        panelDragState = nil
                        break
                    }
                    if let st = panelDragState, st.axis == axis {
                        panelDragState = nil
                        suppressPickOneFrame = true
                        logPreviewOwnerDiagIfNeeded(
                            tools: ctx.tools,
                            assets: ctx.assets,
                            reason: "gizmoPanelEnd axis=\(axis.rawValue)",
                            force: true
                        )
                        logCrossSourceJointDiagIfNeeded(
                            tools: ctx.tools,
                            assets: ctx.assets,
                            reason: "gizmoPanelEnd axis=\(axis.rawValue)",
                            force: true
                        )
                    }

                case .fbxImportRunA2_2A,
                     .previewDisplayStateCommit,
                     .fbxPreviewScaleCommit,
                     .fbxPreviewSkinnedEnabledCommit,
                     .fbxPreviewSkeletonEditableEnabledCommit,
                     .fbxPreviewAutoTestPoseEnabledCommit,
                     .fbxPreviewShadingModeCommit,
                     .fbxPreviewLightingPresetCommit,
                     .fbxPreviewBackfaceCullingCommit,
                     .previewClearLog:
                    break

                case .previewSelectMesh:
                    break
                }
            }
        } else {
            // Drop slider events during ring drag to avoid concurrent pose writes.
            panelDragState = nil
        }

        let input = ctx.rawInput
        let leftWasDown = prevPressedMouseButtons.contains(.left)
        let leftIsDown = input.pressedMouseButtons.contains(.left)
        let leftPressedEdge = (!leftWasDown && leftIsDown)
        let leftReleasedEdge = (leftWasDown && !leftIsDown)
        prevPressedMouseButtons = input.pressedMouseButtons

        let shiftDown = input.pressedKeys.contains(56) || input.pressedKeys.contains(60) // L/R Shift (macOS)
        let hasPointer = input.hasPointerPositionPx
        let pointerPx = input.pointerPositionPx

#if DEBUG
        let pointerDeltaPx: (dx: Float, dy: Float, dist: Float)? = {
            guard hasPointer else { return nil }
            guard let last = gizmoDbgLastPointerPx else { return (0, 0, 0) }
            let dx = Float(pointerPx.x - last.x)
            let dy = Float(pointerPx.y - last.y)
            let dist = sqrt(dx * dx + dy * dy)
            return (dx, dy, dist)
        }()
        if hasPointer { gizmoDbgLastPointerPx = pointerPx }
#endif

        // Ring drag state machine (CPU): hover + drag to rotate.
        if var st = ringDragState {
            hoveredChildJointIndex = nil
            if leftReleasedEdge {
                ringDragState = nil
#if DEBUG
                activeGizmoController.debugRingDragActive = false
#endif
#if DEBUG
                if gizmoDbgRemaining > 0 {
                    gizmoDbgRemaining -= 1
                    print("[GizmoDbg][dragEnd] axis=\(st.axis) accumDeg=\(st.accumAngleRad * (180.0 / Float.pi))")
                }
#endif
            } else if leftIsDown, hasPointer {
                if let angle = activeGizmoController.gizmoAngleAtPointerPxUsingLatchedFrame(
                    positionPxTopLeft: pointerPx,
                    viewportRectPxTopLeft: vpRect,
                    lens: lens,
                    viewMatrix: orbitRig.viewMatrix,
                    modelMatrix: activeGizmoModelMatrix,
                    frame: st.frame,
                    axis: st.axis
                ) {
                    let twoPi = Float.pi * 2
                    @inline(__always) func wrapDelta(_ d: Float) -> Float {
                        var x = d
                        while x > Float.pi { x -= twoPi }
                        while x < -Float.pi { x += twoPi }
                        return x
                    }

                    let delta = wrapDelta(angle - st.prevAngleRad)
                    st.prevAngleRad = angle
                    st.accumAngleRad += delta

#if DEBUG
                    if gizmoDbgRemaining > 0 {
                        let moved = (pointerDeltaPx?.dist ?? 0) > 0.25
                        let deltaAbs = abs(delta)
                        if moved || deltaAbs > 1e-5 {
                            gizmoDbgRemaining -= 1
                            let angleDeg = angle * (180.0 / Float.pi)
                            let deltaDeg = delta * (180.0 / Float.pi)
                            let accumDeg = st.accumAngleRad * (180.0 / Float.pi)
                            let pxDist = pointerDeltaPx?.dist ?? 0
                            let degPerPxStr: String = {
                                if pxDist < 0.25 { return "NA" }
                                let v = deltaDeg / max(1e-4, pxDist)
                                return String(format: "%.4f", v)
                            }()
                            let dx = pointerDeltaPx?.dx ?? 0
                            let dy = pointerDeltaPx?.dy ?? 0
                            let r = st.frame.radius
                            print(
                                String(format: "[GizmoDbg][drag] axis=%@ ptr=(%.1f,%.1f) dPx=(%.2f,%.2f) |d|=%.2f angleDeg=%.3f dDeg=%.3f accumDeg=%.3f radius=%.4f",
                                       "\(st.axis)",
                                       Float(pointerPx.x), Float(pointerPx.y),
                                       dx, dy, pxDist,
                                       angleDeg, deltaDeg, accumDeg, r
                                )
                                + " degPerPx=\(degPerPxStr)"
                            )
                        }
                    }
#endif

                    let snapStep = max(1e-6, activeGizmoController.snapStepDeg * (Float.pi / 180))
                    let targetAngle: Float = {
                        if shiftDown {
                            return round(st.accumAngleRad / snapStep) * snapStep
                        }
                        return st.accumAngleRad
                    }()

                    let deltaApply = targetAngle - st.appliedSnapAngleRad
                    if abs(deltaApply) > 1e-7 {
                        switch activeGizmoController.dragMode {
                        case .delta:
                            activeGizmoController.applyRotationDelta(
                                jointIndex: st.jointIndex,
                                axisLocal: st.axisLocal,
                                deltaAngleRad: deltaApply
                            )
                        case .absolute:
                            activeGizmoController.applyRotationAbsolute(
                                jointIndex: st.jointIndex,
                                axisLocal: st.axisLocal,
                                angleRad: targetAngle,
                                startExtraRot: st.startExtraRot
                            )
                        }
                        st.appliedSnapAngleRad = targetAngle
                    }
                    ringDragState = st
                }
            }
        } else {
            // Hover axis (only when a joint is selected and not editing via panel).
            ringHotAxis = nil
            if activePreviewEditActive, panelDragState == nil, let selectedChildJointIndex, hasPointer {
                let gizmoJoint = activeGizmoController.resolveGizmoJointIndex(selectedChild: selectedChildJointIndex)
                ringHotAxis = activeGizmoController.gizmoHitTestAxis(
                    positionPxTopLeft: pointerPx,
                    viewportRectPxTopLeft: vpRect,
                    lens: lens,
                    viewMatrix: orbitRig.viewMatrix,
                    modelMatrix: activeGizmoModelMatrix,
                    jointIndex: gizmoJoint
                )
            }

            // Hover bone (only when not interacting with panel/rings).
            if activePreviewEditActive, panelDragState == nil, !suppressPickOneFrame, hasPointer, ringHotAxis == nil {
                let pickStyle = skeletonPickStyle(
                    skeletonStyleMode: ctx.tools.getSkeletonStyleMode(),
                    importedPreviewActive: importedPreviewEditActive
                )
                let pickStrategy = ctx.tools.getBonePickingStrategy()
                let pick = activeGizmoController.cpuPickJointIndexDetailed(
                    positionPxTopLeft: pointerPx,
                    viewportRectPxTopLeft: vpRect,
                    lens: lens,
                    viewMatrix: orbitRig.viewMatrix,
                    modelMatrix: activeGizmoModelMatrix,
                    skeletonStyle: pickStyle,
                    pickingStrategy: pickStrategy
                )
                hoveredChildJointIndex = pick.hit
            } else {
                hoveredChildJointIndex = nil
            }

#if DEBUG
            if gizmoDbgRemaining > 0, ringHotAxis != gizmoDbgLastHotAxis {
                gizmoDbgRemaining -= 1
                let ptrStr: String = {
                    guard hasPointer else { return "-" }
                    return String(format: "(%.1f,%.1f)", Float(pointerPx.x), Float(pointerPx.y))
                }()
                print("[GizmoDbg][hoverAxis] prev=\(String(describing: gizmoDbgLastHotAxis)) now=\(String(describing: ringHotAxis)) ptr=\(ptrStr)")
                gizmoDbgLastHotAxis = ringHotAxis
            }
#endif

            // Press edge: try to start ring drag first.
            if activePreviewEditActive, leftPressedEdge, panelDragState == nil, let selectedChildJointIndex, let axis = ringHotAxis, hasPointer {
                let gizmoJoint = activeGizmoController.resolveGizmoJointIndex(selectedChild: selectedChildJointIndex)
                if let frame = activeGizmoController.gizmoFrameForJoint(
                    gizmoJoint,
                    viewMatrix: orbitRig.viewMatrix,
                    modelMatrix: activeGizmoModelMatrix
                ) {
                    let axisLocal = activeGizmoController.axisLocalForStart(
                        axis: {
                            switch axis {
                            case .x: return .x
                            case .y: return .y
                            case .z: return .z
                            }
                        }(),
                        jointIndex: gizmoJoint,
                        viewMatrix: orbitRig.viewMatrix,
                        modelMatrix: activeGizmoModelMatrix
                    )
                    if let startAngle = activeGizmoController.gizmoAngleAtPointerPxUsingLatchedFrame(
                        positionPxTopLeft: pointerPx,
                        viewportRectPxTopLeft: vpRect,
                        lens: lens,
                        viewMatrix: orbitRig.viewMatrix,
                        modelMatrix: activeGizmoModelMatrix,
                        frame: frame,
                        axis: axis
                    ) {
                        ringDragState = RingDragState(
                            jointIndex: gizmoJoint,
                            axis: axis,
                            frame: frame,
                            axisLocal: axisLocal,
                            startAngleRad: startAngle,
                            prevAngleRad: startAngle,
                            accumAngleRad: 0,
                            appliedSnapAngleRad: 0,
                            startExtraRot: activeGizmoController.getExtraLocalRotation(jointIndex: gizmoJoint),
                            latchedFacingMode: activeGizmoController.facingMode,
                            latchedTargetJoint: activeGizmoController.targetJoint,
                            latchedDragMode: activeGizmoController.dragMode,
                            latchedSnapStepDeg: activeGizmoController.snapStepDeg,
                            latchedFixedSizeEnabled: activeGizmoController.fixedSizeEnabled,
                            latchedFixedDiameterPx: activeGizmoController.fixedDiameterPx
                        )
                        ringHotAxis = nil
#if DEBUG
                        activeGizmoController.debugRingDragActive = true
#endif
#if DEBUG
                        if gizmoDbgRemaining > 0 {
                            gizmoDbgRemaining -= 1
                            print(String(
                                format: "[GizmoDbg][dragStart] axis=%@ ptr=(%.1f,%.1f) startAngleDeg=%.3f radius=%.4f",
                                "\(axis)",
                                Float(pointerPx.x), Float(pointerPx.y),
                                startAngle * (180.0 / Float.pi),
                                frame.radius
                            ))
                        }
#endif
                    }
                }
            } else if activePreviewEditActive, leftPressedEdge, panelDragState == nil, !suppressPickOneFrame, hasPointer {
                // Bone pick on press edge when not starting a gizmo drag.
                let pickStyle = skeletonPickStyle(
                    skeletonStyleMode: ctx.tools.getSkeletonStyleMode(),
                    importedPreviewActive: importedPreviewEditActive
                )
                let pickStrategy = ctx.tools.getBonePickingStrategy()
                let pick = activeGizmoController.cpuPickJointIndexDetailed(
                    positionPxTopLeft: pointerPx,
                    viewportRectPxTopLeft: vpRect,
                    lens: lens,
                    viewMatrix: orbitRig.viewMatrix,
                    modelMatrix: activeGizmoModelMatrix,
                    skeletonStyle: pickStyle,
                    pickingStrategy: pickStrategy
                )
                if let j = pick.hit {
                    selectedChildJointIndex = j
                    ctx.tools.setSelectedJointIndex(j, source: activePreviewSource)
                    rememberCurrentJointSelectionDiagForActiveSource(
                        tools: ctx.tools,
                        assets: ctx.assets,
                        reason: "pick hit=\(j)"
                    )
                    logCrossSourceJointDiagIfNeeded(
                        tools: ctx.tools,
                        assets: ctx.assets,
                        reason: "pick hit=\(j)",
                        force: true
                    )
                } else {
#if DEBUG
                    if let cj = pick.diag.closestJointIndex,
                       pick.diag.closestDistModel.isFinite,
                       pick.diag.closestRadiusModel.isFinite {
                        let dist = sqrt(max(0, pick.diag.closestDistModel))
                        let camDist = orbitRig.distance
                        let camEye = orbitRig.eye
                        let camFwd = orbitRig.forward
                        print(
                            "[PickDbg][cpuBonePick miss]"
                            + " usedLines=\(pick.diag.usedSkeletonLines)"
                            + " jointCount=\(pick.diag.jointCount)"
                            + " strategy=\(pickStrategy.rawValue)"
                            + " pointerPx=(\(pointerPx.x.rounded()), \(pointerPx.y.rounded()))"
                            + " vpPx=(\(Int(vpRect.width))x\(Int(vpRect.height)))"
                            + " closestJoint=\(cj)"
                            + " dist=\(String(format: "%.5f", dist))"
                            + " radius=\(String(format: "%.5f", pick.diag.closestRadiusModel))"
                            + " camDist=\(String(format: "%.3f", camDist))"
                            + " camEye=(\(String(format: "%.3f", camEye.x)),\(String(format: "%.3f", camEye.y)),\(String(format: "%.3f", camEye.z)))"
                            + " camFwd=(\(String(format: "%.3f", camFwd.x)),\(String(format: "%.3f", camFwd.y)),\(String(format: "%.3f", camFwd.z)))"
                        )
                    } else {
                        print(
                            "[PickDbg][cpuBonePick miss]"
                            + " usedLines=\(pick.diag.usedSkeletonLines)"
                            + " jointCount=\(pick.diag.jointCount)"
                            + " strategy=\(pickStrategy.rawValue)"
                            + " pointerPx=(\(pointerPx.x.rounded()), \(pointerPx.y.rounded()))"
                            + " vpPx=(\(Int(vpRect.width))x\(Int(vpRect.height)))"
                            + " camDist=\(String(format: "%.3f", orbitRig.distance))"
                        )
                    }
#endif
                }
            }
        }

        if suppressPickOneFrame {
            suppressPickOneFrame = false
        }

        logPreviewOwnerDiagIfNeeded(
            tools: ctx.tools,
            assets: ctx.assets
        )
        logCrossSourceJointDiagIfNeeded(
            tools: ctx.tools,
            assets: ctx.assets
        )

        // When editing via panel sliders, suppress orbit camera input to avoid interaction conflicts.
        if panelDragState == nil, ringDragState == nil {
            OrbitCameraControllerSystem.step(
                rig: &orbitRig,
                lens: lens,
                inputState: &orbitInputState,
                input: ctx.rawInput,
                viewportRectPxTopLeft: vpRect,
                config: orbitConfig
            )
        } else {
            orbitInputState = .init()
        }

        return makeFrame(viewportLayout: ctx.viewportLayout, skeletonStyleMode: ctx.tools.getSkeletonStyleMode(), assets: ctx.assets)
    }

    func onFocusLost() {
        // Reset orbit touch tracking to avoid stuck deltas across focus transitions.
        orbitInputState = .init()
        panelDragState = nil
        ringDragState = nil
        ringHotAxis = nil
        hoveredChildJointIndex = nil
        suppressPickOneFrame = false
#if DEBUG
        gizmoController.debugRingDragActive = false
        fbxGizmoController.debugRingDragActive = false
#endif
    }

    private func makeFrame(
        viewportLayout: ViewportSystem.ViewportLayout,
        skeletonStyleMode: MotionEditorToolState.SkeletonStyleMode,
        assets: AssetManager
    ) -> RenderFrame {
        _ = viewportLayout

        let cam = RenderCamera(viewMatrix: orbitRig.viewMatrix, lens: lens)
        let lighting = activePreviewLightingRig()

        let activeCharacterMeshEntries = currentActiveCharacterMeshEntries(assets: assets)
        let activePreviewSkeletonRenderActive: Bool = {
            guard activePreviewSkeletonEditingEnabled(),
                  let selected = activePreviewMeshResource,
                  runtimeMeshSkinning(for: selected, assets: assets) != nil else { return false }
            return true
        }()
        let activeCharacterRenderActive = !activeCharacterMeshEntries.isEmpty
        let selectedChild = selectedChildJointIndex
        let hoveredChild = hoveredChildJointIndex
        let activeGizmoController = activeMeshPoseController()
        let gizmoJoint = selectedChild.map { activeGizmoController.resolveGizmoJointIndex(selectedChild: $0) }

        let activeAxis: RenderGizmoAxis? = {
            if let st = panelDragState {
                switch st.axis { case .x: return .x; case .y: return .y; case .z: return .z }
            }
            if let st = ringDragState {
                switch st.axis { case .x: return .x; case .y: return .y; case .z: return .z }
            }
            return nil
        }()

        let hotAxis: RenderGizmoAxis? = {
            guard panelDragState == nil, ringDragState == nil else { return nil }
            guard let h = ringHotAxis else { return nil }
            switch h { case .x: return .x; case .y: return .y; case .z: return .z }
        }()

        let (skelStyle, baseColor, hoverColor, selectedColor): (RenderDebugSkeletonStyle, SIMD3<Float>, SIMD3<Float>, SIMD3<Float>) = {
            switch skeletonStyleMode {
            case .legacyGreenRods:
                return (
                    .rods3D(radiusModel: 0.03, sides: 10, capped: true),
                    SIMD3<Float>(0, 1, 0),
                    SIMD3<Float>(0.10, 0.80, 1.0),
                    SIMD3<Float>(1.0, 0.92, 0.10)
                )
            case .whiteRodsWithSpheres:
                return (
                    .rods3DJointSpheres(
                        rodRadiusModel: 0.012,
                        rodSides: 10,
                        sphereRadiusScale: 1.2,
                        sphereSlices: 10,
                        sphereStacks: 8
                    ),
                    SIMD3<Float>(0.95, 0.95, 0.95),
                    SIMD3<Float>(0.10, 0.80, 1.0),
                    SIMD3<Float>(1.0, 0.92, 0.10)
                )
            }
        }()
        let importedPreviewBaseColor = SIMD3<Float>(0.95, 0.95, 0.95)
        let importedPreviewHoverColor = SIMD3<Float>(0.10, 0.80, 1.0)
        let importedPreviewSelectedColor = SIMD3<Float>(1.0, 0.92, 0.10)
        let (activeItemSkeletonStyle, activeItemBaseColor, activeItemHoverColor, activeItemSelectedColor): (RenderDebugSkeletonStyle, SIMD3<Float>, SIMD3<Float>, SIMD3<Float>) = {
            if activePreviewSource == .fbx {
                return (
                    importedPreviewSkeletonStyle(),
                    importedPreviewBaseColor,
                    importedPreviewHoverColor,
                    importedPreviewSelectedColor
                )
            }
            return (skelStyle, baseColor, hoverColor, selectedColor)
        }()

        var outline: RenderOutlineRequest? = nil
        let activeCharacterItems: [RenderItem] = {
            guard activeCharacterRenderActive else { return [] }

            var items: [RenderItem] = []
            items.reserveCapacity(activeCharacterMeshEntries.count)

            let scale = simd_float4x4.scaleUniform(activePreviewUniformScale())
            let shading = activePreviewShadingMode()
            let backfaceCullingEnabled = activePreviewBackfaceCullingEnabled()
            let skinningEnabled = activePreviewMeshSkinningEnabled()

            for (i, entry) in activeCharacterMeshEntries.enumerated() {
                let resource = entry.meshResource
                let modelMatrix = entry.modelGlobal * scale
                let isSelected = (activePreviewMeshResource == resource)
                if isSelected {
                    outline = RenderOutlineRequest(
                        mesh: resource,
                        modelMatrix: modelMatrix,
                        color: SIMD3<Float>(1, 0, 0),
                        thicknessPx: 2
                    )
                }

                let palette: [simd_float4x4]? = {
                    guard skinningEnabled else { return nil }
                    return runtimePaletteForMesh(
                        resource: resource,
                        assets: assets,
                        globalsAnimated: activeCharacterAnimatedGlobals
                    )
                }()
                let hasSkinning = runtimeMeshSkinning(for: resource, assets: assets) != nil
                let skeletonOnItem = activePreviewSkeletonRenderActive && isSelected

                items.append(
                    RenderItem(
                        mesh: resource,
                        shading: shading,
                        modelMatrix: modelMatrix,
                        backfaceCullingEnabled: backfaceCullingEnabled,
                        skinningMode: (skinningEnabled && hasSkinning) ? .restPose : .none,
                        jointMatricesModel: palette,
                        debugDrawAxes: (activePreviewSource == .fbx && i == 0),
                        debugDrawSkeleton: skeletonOnItem,
                        debugSkeletonStyle: activeItemSkeletonStyle,
                        debugSkeletonDepthMode: .overlay,
                        debugSkeletonPickable: false,
                        debugSelectedSkeletonBone: skeletonOnItem ? selectedChild : nil,
                        debugSkeletonGizmoJointIndex: skeletonOnItem ? gizmoJoint : nil,
                        debugSkeletonGizmoFacingMode: skeletonOnItem ? activeGizmoController.facingMode : .screen,
                        debugSkeletonGizmoFixedSizeEnabled: skeletonOnItem ? activeGizmoController.fixedSizeEnabled : false,
                        debugSkeletonGizmoFixedDiameterPx: skeletonOnItem ? activeGizmoController.fixedDiameterPx : 160,
                        debugSkeletonGizmoFixedWorldRadiusEnabled: skeletonOnItem ? activeGizmoController.fixedWorldRadiusEnabled : false,
                        debugSkeletonGizmoFixedWorldRadius: skeletonOnItem ? activeGizmoController.fixedWorldRadius : 0.12,
                        debugHoveredSkeletonBone: skeletonOnItem ? hoveredChild : nil,
                        debugSkeletonBaseColor: activeItemBaseColor,
                        debugSkeletonHoverColor: activeItemHoverColor,
                        debugSkeletonSelectedColor: activeItemSelectedColor,
                        debugShowSkeletonRotationGizmo: skeletonOnItem && (selectedChild != nil),
                        debugGizmoHotAxis: skeletonOnItem ? hotAxis : nil,
                        debugGizmoActiveAxis: skeletonOnItem ? activeAxis : nil
                    )
                )
            }

            return items
        }()

        let activeSkeletonLinesModel = activeCharacterRenderActive ? runtimeSkeletonLines(assets: assets) : nil
        let activeSkeletonRestGlobalsModel = activeCharacterRenderActive ? runtimeSkeletonRestGlobals(assets: assets) : []

        let activeCharacterSkeletonLinesWorld: [RenderLineVertex] = {
            guard activeCharacterRenderActive else { return [] }
            guard let skel = activeSkeletonLinesModel else { return [] }
            guard !skel.jointParents.isEmpty, skel.jointParents.count == skel.jointPositionsModel.count else { return [] }
            let col = SIMD3<Float>(0.15, 0.95, 0.35)

            let s = activePreviewUniformScale()
            let posW: [SIMD3<Float>] = skel.jointPositionsModel.map { $0 * s }

            var vtx: [RenderLineVertex] = []
            vtx.reserveCapacity(posW.count * 2)
            for j in 0..<skel.jointParents.count {
                let p = skel.jointParents[j]
                if p < 0 || p >= posW.count { continue }
                vtx.append(RenderLineVertex(positionWorld: posW[p], color: col))
                vtx.append(RenderLineVertex(positionWorld: posW[j], color: col))
            }
            return vtx
        }()

        let fbxTestPoseAxisHighlightWorld: [RenderLineVertex] = {
            // Highlight the axis used by Test Pose rotation: local Y axis at joint #1.
            guard activePreviewSource == .fbx,
                  activeCharacterRenderActive,
                  fbxPreviewSkeletonEditableEnabled,
                  fbxPreviewAutoTestPoseEnabled else { return [] }
            guard let skel = activeSkeletonLinesModel else { return [] }
            let j = 1
            guard j >= 0,
                  j < skel.jointParents.count,
                  j < skel.jointPositionsModel.count,
                  j < activeSkeletonRestGlobalsModel.count else { return [] }

            let s = fbxPreviewMeshScale
            let origin: SIMD3<Float> = {
                if let g = fbxGlobalTestPoseGlobals, g.indices.contains(j) {
                    let p = SIMD3<Float>(g[j].columns.3.x, g[j].columns.3.y, g[j].columns.3.z)
                    return p * s
                }
                return skel.jointPositionsModel[j] * s
            }()

            let gm: simd_float4x4 = {
                if let g = fbxGlobalTestPoseGlobals, g.indices.contains(j) { return g[j] }
                return activeSkeletonRestGlobalsModel[j]
            }()
            var axis = SIMD3<Float>(gm.columns.1.x, gm.columns.1.y, gm.columns.1.z)
            let len2 = simd_length_squared(axis)
            if len2 > 1e-12 { axis /= sqrt(len2) } else { axis = SIMD3<Float>(0, 1, 0) }

            let parent = skel.jointParents[j]
            let baseLen: Float = {
                if parent >= 0, parent < skel.jointPositionsModel.count {
                    let a = skel.jointPositionsModel[parent]
                    let b = skel.jointPositionsModel[j]
                    let boneLen = simd_length(b - a)
                    let r = boneLen * 1.10
                    if r.isFinite { return min(3.00, max(0.80, r)) }
                }
                return 1.20
            }()
            let end = origin + axis * (baseLen * s)
            let baseLenWorld = baseLen * s

            // Thicker blue axis marker + a small label next to it.
            //
            // Notes:
            // - Debug line batches are drawn as 1px lines. To simulate "bold", draw several parallel lines with tiny offsets.
            // - Label is drawn as simple line-strokes (billboarded in camera right/up plane) to avoid needing a UI font atlas.
            let c = SIMD3<Float>(0.20, 0.45, 1.00) // bold blue

            // Camera right/up in WORLD space (billboard plane for thickness + label).
            let invView = simd_inverse(cam.viewMatrix)
            var camR = SIMD3<Float>(invView.columns.0.x, invView.columns.0.y, invView.columns.0.z)
            var camU = SIMD3<Float>(invView.columns.1.x, invView.columns.1.y, invView.columns.1.z)
            let r2 = simd_length_squared(camR)
            let u2 = simd_length_squared(camU)
            if r2 > 1e-12 { camR /= sqrt(r2) } else { camR = SIMD3<Float>(1, 0, 0) }
            if u2 > 1e-12 { camU /= sqrt(u2) } else { camU = SIMD3<Float>(0, 1, 0) }

            // Simulate bold lines by drawing multiple parallels.
            let eps = baseLenWorld * 0.06
            let offsets: [SIMD3<Float>] = [
                .zero,
                camR * eps, camR * -eps,
                camU * eps, camU * -eps,
                (camR + camU) * (eps * 0.70),
                (camR + camU) * (-eps * 0.70),
                (camR - camU) * (eps * 0.70),
                (camR - camU) * (-eps * 0.70),
            ]

            var out: [RenderLineVertex] = []
            out.reserveCapacity(offsets.count * 2 + 80)
            for o in offsets {
                out.append(RenderLineVertex(positionWorld: origin + o, color: c))
                out.append(RenderLineVertex(positionWorld: end + o, color: c))
            }

            // Add a conspicuous marker at the axis origin (cross in camera plane).
            let crossR = camR * (eps * 2.2)
            let crossU = camU * (eps * 2.2)
            out.append(RenderLineVertex(positionWorld: origin - crossR, color: c))
            out.append(RenderLineVertex(positionWorld: origin + crossR, color: c))
            out.append(RenderLineVertex(positionWorld: origin - crossU, color: c))
            out.append(RenderLineVertex(positionWorld: origin + crossU, color: c))

            // Optional: small circle-ish marker (octagon) in camera plane.
            let ringR = eps * 2.0
            let segs = 8
            var prev: SIMD3<Float>? = nil
            for i in 0...segs {
                let t = Float(i) / Float(segs) * (Float.pi * 2.0)
                let p = origin + camR * (cos(t) * ringR) + camU * (sin(t) * ringR)
                if let q = prev {
                    out.append(RenderLineVertex(positionWorld: q, color: c))
                    out.append(RenderLineVertex(positionWorld: p, color: c))
                }
                prev = p
            }

            // Label: "J1 Y" (meaning: joint #1 local Y axis)
            // Draw as line strokes in camera plane near the axis origin.
            let labelAnchor = origin + camR * (eps * 8.0) + camU * (eps * 6.0)
            let size = baseLenWorld * 0.42
            @inline(__always)
            func p(_ ux: Float, _ uy: Float) -> SIMD3<Float> {
                labelAnchor + camR * (ux * size) + camU * (uy * size)
            }
            @inline(__always)
            func seg(_ a: SIMD3<Float>, _ b: SIMD3<Float>) {
                out.append(RenderLineVertex(positionWorld: a, color: c))
                out.append(RenderLineVertex(positionWorld: b, color: c))
            }

            // "J"
            seg(p(0.00, 1.00), p(0.55, 1.00))
            seg(p(0.55, 1.00), p(0.55, 0.25))
            seg(p(0.55, 0.25), p(0.30, 0.00))
            seg(p(0.30, 0.00), p(0.00, 0.25))
            // "1"
            seg(p(0.95, 1.00), p(0.95, 0.00))
            seg(p(0.78, 0.00), p(1.12, 0.00))
            // "Y"
            seg(p(1.45, 1.00), p(1.65, 0.60))
            seg(p(1.85, 1.00), p(1.65, 0.60))
            seg(p(1.65, 0.60), p(1.65, 0.00))

            return out
        }()

        let fbxTestPoseRotationArmWorld: [RenderLineVertex] = {
            // Draw a "rotation arm" from joint #1 to the selected mesh center (WORLD space).
            guard activePreviewSource == .fbx,
                  activeCharacterRenderActive,
                  fbxPreviewSkeletonEditableEnabled,
                  fbxPreviewSkinnedEnabled,
                  fbxPreviewAutoTestPoseEnabled else { return [] }
            guard let selected = currentSelectedImportedPreviewContext() else { return [] }
            let j = 1
            let s = fbxPreviewMeshScale
            let e = selected.entry
            let modelMatrix = e.modelGlobal * simd_float4x4.scaleUniform(s)

            let jointWorld: SIMD3<Float> = {
                if let g = fbxGlobalTestPoseGlobals, g.indices.contains(j) {
                    let p = SIMD3<Float>(g[j].columns.3.x, g[j].columns.3.y, g[j].columns.3.z)
                    return p * s
                }
                guard let skel = activeSkeletonLinesModel, j >= 0, j < skel.jointPositionsModel.count else { return .zero }
                return skel.jointPositionsModel[j] * s
            }()

            // Dynamic arm endpoint:
            // - Skin a small vertex sample set on CPU using the SAME palette used by GPU.
            // - Average the skinned positions (MODEL space), then transform to WORLD using the mesh modelMatrix.
            let centerWorld: SIMD3<Float> = {
                let resource = fbxPreviewResource(for: e)
                guard let skin = runtimeMeshSkinning(for: resource, assets: assets) else {
                    let centerModel = (e.boundsMin + e.boundsMax) * 0.5
                    return fbxMulPoint(modelMatrix, centerModel)
                }
                let palette = runtimePaletteForMesh(
                    resource: resource,
                    assets: assets,
                    globalsAnimated: fbxGlobalTestPoseGlobals
                ) ?? skin.jointMatricesRestPose
                guard let samples = fbxRotationArmSamplesByMeshResource[resource], !samples.isEmpty else {
                    let centerModel = (e.boundsMin + e.boundsMax) * 0.5
                    return fbxMulPoint(modelMatrix, centerModel)
                }

                var acc = SIMD3<Float>(0, 0, 0)
                var n: Float = 0
                for s0 in samples {
                    let p4 = SIMD4<Float>(s0.p.x, s0.p.y, s0.p.z, 1)
                    let js = s0.j
                    let ws = s0.w

                    @inline(__always)
                    func add(_ ji: Int, _ w: Float, _ out: inout SIMD4<Float>) {
                        guard w > 0, w.isFinite, palette.indices.contains(ji) else { return }
                        out += simd_mul(palette[ji], p4) * w
                    }

                    var hp = SIMD4<Float>(0, 0, 0, 0)
                    add(Int(js.x), ws.x, &hp)
                    add(Int(js.y), ws.y, &hp)
                    add(Int(js.z), ws.z, &hp)
                    add(Int(js.w), ws.w, &hp)
                    if hp.x.isFinite, hp.y.isFinite, hp.z.isFinite {
                        acc += SIMD3<Float>(hp.x, hp.y, hp.z)
                        n += 1
                    }
                }

                if n > 0 {
                    let centerModelAnimated = acc / n
                    return fbxMulPoint(modelMatrix, centerModelAnimated)
                }
                let centerModel = (e.boundsMin + e.boundsMax) * 0.5
                return fbxMulPoint(modelMatrix, centerModel)
            }()

            // Bold arm line using camera-plane offsets (same trick as axis bolding).
            let invView = simd_inverse(cam.viewMatrix)
            var camR = SIMD3<Float>(invView.columns.0.x, invView.columns.0.y, invView.columns.0.z)
            var camU = SIMD3<Float>(invView.columns.1.x, invView.columns.1.y, invView.columns.1.z)
            let r2 = simd_length_squared(camR)
            let u2 = simd_length_squared(camU)
            if r2 > 1e-12 { camR /= sqrt(r2) } else { camR = SIMD3<Float>(1, 0, 0) }
            if u2 > 1e-12 { camU /= sqrt(u2) } else { camU = SIMD3<Float>(0, 1, 0) }

            let armLen = simd_length(centerWorld - jointWorld)
            let eps = max(0.02, min(0.20, armLen * 0.02))
            let offsets: [SIMD3<Float>] = [
                .zero,
                camR * eps, camR * -eps,
                camU * eps, camU * -eps,
            ]

            let c = SIMD3<Float>(0.20, 0.45, 1.00) // match axis blue
            var out: [RenderLineVertex] = []
            out.reserveCapacity(offsets.count * 2 + 8)
            for o in offsets {
                out.append(RenderLineVertex(positionWorld: jointWorld + o, color: c))
                out.append(RenderLineVertex(positionWorld: centerWorld + o, color: c))
            }

            // Mark the mesh center with a small cross.
            let crossR = camR * (eps * 2.0)
            let crossU = camU * (eps * 2.0)
            out.append(RenderLineVertex(positionWorld: centerWorld - crossR, color: c))
            out.append(RenderLineVertex(positionWorld: centerWorld + crossR, color: c))
            out.append(RenderLineVertex(positionWorld: centerWorld - crossU, color: c))
            out.append(RenderLineVertex(positionWorld: centerWorld + crossU, color: c))

            return out
        }()

        let skeletonPrimaryWorld =
            (activePreviewSkeletonEditingEnabled() && !activePreviewSkeletonRenderActive)
            ? activeCharacterSkeletonLinesWorld
            : []
        return RenderFrame(
            camera: cam,
            lighting: lighting,
            items: activeCharacterItems,
            outline: outline,
            debugLineBatches: (skeletonPrimaryWorld.isEmpty && fbxTestPoseAxisHighlightWorld.isEmpty && fbxTestPoseRotationArmWorld.isEmpty)
                ? []
                : [RenderLineBatch(vertices: skeletonPrimaryWorld + fbxTestPoseAxisHighlightWorld + fbxTestPoseRotationArmWorld, depthMode: .overlay)],
            extraPasses: [],
            ui: nil
        )
    }

    private func runFbxImportA2_2A(tools: MotionEditorToolState, assets: AssetManager) {
        let debugName = "A2/2A.fbx"
        let t0 = CFAbsoluteTimeGetCurrent()
        let runId = Int((t0 * 1000.0).rounded())
        let watchGeoId: Int64 = 3092681403568 // 0-Body-0
        let previousImportedAssetHandles = currentFbxPreviewImportedAssetHandles(assets: assets)

        if previewOwnerDiagEnabled {
            let cachedHandles = characterAnimatedGlobalsByHandle.keys.map(\.rawValue).sorted().joined(separator: ",")
            let selectedChild = selectedChildJointIndex.map(String.init) ?? "nil"
            let gizmoJoint = selectedChildJointIndex.map { String(fbxGizmoController.resolveGizmoJointIndex(selectedChild: $0)) } ?? "nil"
            tools.appendFbxImportLogLine(
                "[FBXPanelSwitchDiag][beforeImportReset] source=\(activePreviewSource.rawValue) activeMesh=\(activePreviewMeshResource?.debugIdentityLabel ?? "nil") " +
                "anchor=\(activeCharacterAnchorMeshResource?.debugIdentityLabel ?? "nil") selectedChild=\(selectedChild) " +
                "gizmoJoint=\(gizmoJoint) target=\(fbxGizmoController.targetJoint.rawValue) " +
                "cachedHandleCount=\(characterAnimatedGlobalsByHandle.count) cachedHandles=[\(cachedHandles)] " +
                "fbxController{\(fbxGizmoController.debugCacheStateSummary())}"
            )
        }

        // Reset selection/UI list immediately so the panel reflects the new run.
        tools.setActivePreviewSource(.fbx)
        tools.setPreviewMeshList([], source: .fbx)
        tools.setPreviewSelectedMeshResource(nil, source: .fbx)
        fbxPreviewSelectedMeshResource = nil
        activePreviewSource = .fbx
        activePreviewMeshResource = nil
        activeCharacterAnchorMeshResource = nil
        for handle in previousImportedAssetHandles {
            characterAnimatedGlobalsByHandle.removeValue(forKey: handle)
            assets.removeImportedSkeletonAsset(handle: handle)
        }
        fbxPreviewSkinSourceDiagByMeshResource.removeAll(keepingCapacity: true)
        fbxRotationArmSamplesByMeshResource.removeAll(keepingCapacity: true)
        fbxPreviewModelXformExtrasByMeshResource.removeAll(keepingCapacity: true)
        fbxGlobalSkeletonRestGlobalsModel.removeAll(keepingCapacity: true)
        fbxGlobalTestPoseGlobals = nil
        activeCharacterAnimatedGlobals = nil
        fbxPosePersistenceDiagLastSummary = nil
        previewOwnerDiagLastSummary = nil
        crossSourceJointDiagLastSummary = nil
        fbxJointDiagSnapshot = nil
        fbxPoseControllerHydratedMeshResource = nil
        fbxGizmoController.clearLoadedSkeletonCache()
        fbxGlobalPoseController.clearLoadedSkeletonCache()
        clearActiveSkeletonInteractionState(
            tools: tools,
            reason: "fbxImportReset"
        )

        if previewOwnerDiagEnabled {
            let selectedChild = selectedChildJointIndex.map(String.init) ?? "nil"
            let gizmoJoint = selectedChildJointIndex.map { String(fbxGizmoController.resolveGizmoJointIndex(selectedChild: $0)) } ?? "nil"
            tools.appendFbxImportLogLine(
                "[FBXPanelSwitchDiag][afterImportReset] source=\(activePreviewSource.rawValue) activeMesh=\(activePreviewMeshResource?.debugIdentityLabel ?? "nil") " +
                "anchor=\(activeCharacterAnchorMeshResource?.debugIdentityLabel ?? "nil") selectedChild=\(selectedChild) " +
                "gizmoJoint=\(gizmoJoint) target=\(fbxGizmoController.targetJoint.rawValue) " +
                "fbxController{\(fbxGizmoController.debugCacheStateSummary())}"
            )
        }

        tools.appendFbxImportLogLine("=== FBX Import: \(debugName) ===")
        tools.appendFbxImportLogLine("[FBXImport] runId=\(runId)")
        tools.appendFbxImportLogLine("[FBXImport] features: zlibArrays=enabled")
        tools.appendFbxImportLogLine(
            "[FBXPreview] shading=\(fbxPreviewShadingMode.rawValue) lighting=\(fbxPreviewLightingPreset.rawValue) " +
            "backfaceCulling=\(fbxPreviewBackfaceCullingEnabled) skinned=\(fbxPreviewSkinnedEnabled) " +
            "skeletonEditable=\(fbxPreviewSkeletonEditableEnabled) testPose=\(fbxPreviewAutoTestPoseEnabled)"
        )

        let candidates: [String?] = [
            nil,
            "GameEngine_Ver_1",
            "GameEngine_Ver_1/SharedHost/Assets/Models/Raw/A2",
            "SharedHost/Assets/Models/Raw/A2",
        ]

        let url: URL? = {
            for subdir in candidates {
                if let u = Bundle.main.url(forResource: "2A", withExtension: "fbx", subdirectory: subdir) {
                    return u
                }
            }
            return nil
        }()

        guard let url else {
            tools.appendFbxImportLogLine("[FBXImport] NOT_FOUND \(debugName)")
            tools.appendFbxImportLogLine("[FBXImport] searchedSubdirectories=\(candidates.map { $0 ?? "<root>" })")
            return
        }

        tools.appendFbxImportLogLine("[FBXImport] url=\(url.path)")

        do {
            let data = try Data(contentsOf: url)
            tools.appendFbxImportLogLine("[FBXImport] bytes=\(data.count)")

            if fbxImportDiagEnabled {
                FBXBinaryParser.arrayDecodeDebugHook = { [weak tools] ev in
                    guard let tools else { return }
                    guard ev.nodePath.hasSuffix("Vertices") else { return }
                    // Focus on the problematic geometry's Vertices length (0-Body-0 in this file).
                    guard ev.count == 15342, ev.type == "d" else { return }

                    let prefix = ev.compressedPrefixHex ?? ""
                    let winBits = ev.zlibWindowBits.map(String.init) ?? ""
                    let rc = ev.zlibRC.map(String.init) ?? ""
                    tools.appendFbxImportLogLine(
                        "[FBXArray] runId=\(runId) nodePath=\(ev.nodePath) type=\(ev.type) count=\(ev.count) enc=\(ev.encoding) byteLen=\(ev.byteLen) expected=\(ev.expectedBytes ?? -1) method=\(ev.method) compBytes=\(ev.compressedBytes ?? -1) compHash=0x\(String(ev.compressedHash ?? 0, radix: 16)) decBytes=\(ev.decodedBytes ?? -1) decHash=0x\(String(ev.decodedHash ?? 0, radix: 16)) prefix=\(prefix) winBits=\(winBits) rc=\(rc)"
                    )
                }
                defer { FBXBinaryParser.arrayDecodeDebugHook = nil }
            }

            let doc = try FBXBinaryParser.parse(data, debugName: debugName)
            if fbxImportDiagEnabled {
                dumpFbxGeometryArraysDiag(doc: doc, tools: tools, runId: runId, geoId: watchGeoId)
            }
            // Phase 2: extract skeleton early so Phase 3 skinning can be computed per mesh.
            let skelPhase2: FBXSkeletonExtractor.Skeleton? = {
                do { return try FBXSkeletonExtractor.extractSkeleton(doc: doc) }
                catch { return nil }
            }()
            var importedAssetSkeletonDebug: GltfSkeletonDebugLoader.SkeletonDebugData? = nil
            if let skel = skelPhase2, !skel.jointGlobalRest.isEmpty, skel.jointGlobalRest.count == skel.jointParents.count {
                fbxGlobalSkeletonRestGlobalsModel = skel.jointGlobalRest
                let bindPos: [SIMD3<Float>] = skel.jointGlobalRest.map { m in
                    SIMD3<Float>(m.columns.3.x, m.columns.3.y, m.columns.3.z)
                }
                // Scheme A: global skeleton debug data (FBX Model-graph global space).
                // Bind globals are the Phase2 global rest; inverse binds are their inverses.
                let invBind = bindPos.isEmpty ? [] : fbxInverseBindForGlobals(skel.jointGlobalRest)
                let restPalette: [simd_float4x4] = invBind.isEmpty ? [] : zip(skel.jointGlobalRest, invBind).map { $0 * $1 }
                importedAssetSkeletonDebug = GltfSkeletonDebugLoader.SkeletonDebugData(
                    jointNodes: Array(0..<skel.jointParents.count),
                    jointParents: skel.jointParents,
                    jointBindPositionsModel: bindPos,
                    jointBindGlobalsModel: skel.jointGlobalRest,
                    inverseBindMatrices: invBind,
                    jointMatricesRestPose: restPalette
                )

                // Diagnostic: print joint #1 rest position (MODEL space) and scaled position (WORLD debug space).
                if skel.jointParents.count > 1, bindPos.count > 1 {
                    let j = 1
                    let p = skel.jointParents[j]
                    let posModel = bindPos[j]
                    let posScaled = posModel * fbxPreviewMeshScale
                    let name = skel.joints.indices.contains(j) ? skel.joints[j].name : "<unknown>"
                    tools.appendFbxImportLogLine(
                        "[FBXJoint] j=\(j) name=\(name) parent=\(p) posModel=\(fbxFmtVec3(posModel)) posScaled=\(fbxFmtVec3(posScaled)) scale=\(String(format: "%.3f", Double(fbxPreviewMeshScale)))"
                    )
                }
            }
            // Phase 1: extract static triangle meshes (rigid) from all Geometry nodes.
            do {
                let extractedAll = try FBXMeshExtractor.extractAllMeshes(doc: doc)
                let placement = try? FBXModelPlacementExtractor.extractPlacement(doc: doc)
                tools.appendFbxImportLogLine("[FBXMesh] extractedMeshes=\(extractedAll.count)")

                // Clear previous preview list before rebuilding the imported character snapshot.
                fbxPreviewMeshes.removeAll(keepingCapacity: true)

                // Register each mesh as its own temp resource name.
                var maxTris = 0
                var maxTrisIndex: Int? = nil
                var bestListIndex: Int? = nil
                var bestListTris: Int = -1
                var importedSkinningByMeshResource: [RenderMeshResource: ImportedMeshSkinningFacts] = [:]
                importedSkinningByMeshResource.reserveCapacity(extractedAll.count)

                for (i, one) in extractedAll.enumerated() {
                    let sum = one.summary
                    let tempName = "A2/2A#\(i)"
                    let localCenter = (sum.boundsMin + sum.boundsMax) * 0.5
                    let boundsFinite = isFinite3(sum.boundsMin) && isFinite3(sum.boundsMax) && isFinite3(localCenter)
                    let diag: MeshDiag? = (fbxImportDiagEnabled || !boundsFinite) ? makeMeshDiag(mesh: one.mesh) : nil

                    if fbxImportDiagEnabled, let diag {
                        tools.appendFbxImportLogLine(
                            "[FBXMeshGate] runId=\(runId) #\(i) include=\(boundsFinite) tempName=\(tempName) geoId=\(sum.geometryId) name=\(sum.geometryName) tris=\(sum.triangleCount) verts=\(sum.vertexCount) pos=\(one.mesh.positions.count) nrm=\(one.mesh.normals.count) idx=\(one.mesh.indices.count) boundsMin=\(sum.boundsMin) boundsMax=\(sum.boundsMax) center=\(localCenter) nanPos=\(diag.nanPos) nanNrm=\(diag.nanNrm) zeroNrm=\(diag.zeroNrm) avgNrmLen=\(String(format: "%.3f", Double(diag.avgNrmLen))) degenerateTris=\(diag.degenerateTris)"
                        )
                        if sum.geometryId == watchGeoId {
                            tools.appendFbxImportLogLine("[FBXWatch] runId=\(runId) hit geometryId=\(watchGeoId) gateInclude=\(boundsFinite) tempName=\(tempName)")
                        }
                    }
                    if !boundsFinite {
                        if let diag {
                            tools.appendFbxImportLogLine("[FBXMesh] runId=\(runId) #\(i) SKIP nonFiniteBounds min=\(sum.boundsMin) max=\(sum.boundsMax) center=\(localCenter) nanPos=\(diag.nanPos) nanNrm=\(diag.nanNrm) zeroNrm=\(diag.zeroNrm) avgNrmLen=\(String(format: "%.3f", Double(diag.avgNrmLen))) degenerateTris=\(diag.degenerateTris)")
                        } else {
                            tools.appendFbxImportLogLine("[FBXMesh] runId=\(runId) #\(i) SKIP nonFiniteBounds min=\(sum.boundsMin) max=\(sum.boundsMax) center=\(localCenter)")
                        }
                    } else {
                        assets.setFbxMesh(name: tempName, mesh: one.mesh)
                        let resource = fbxPreviewResource(named: tempName)
                        if fbxImportDiagEnabled, let diag {
                            let gpuOk = assets.getOrLoadMeshGPU(resource: resource, variant: .rigid) != nil
                            if !gpuOk {
                                tools.appendFbxImportLogLine("[FBXMesh] runId=\(runId) #\(i) WARN gpuLoadFailed resource=.fbx(name: \"\(tempName)\") pos=\(one.mesh.positions.count) nrm=\(one.mesh.normals.count) idx=\(one.mesh.indices.count) nanPos=\(diag.nanPos) nanNrm=\(diag.nanNrm) zeroNrm=\(diag.zeroNrm) avgNrmLen=\(String(format: "%.3f", Double(diag.avgNrmLen)))")
                            }
                        }

                        // Phase 3: if a skeleton exists, attempt to extract skinning and register a skinned temp mesh.
                        if let skel = skelPhase2 {
                            do {
                                let (skinnedMesh, skin) = try FBXSkinningExtractor.extractSkinning(
                                    doc: doc,
                                    geometryId: sum.geometryId,
                                    skeleton: skel,
                                    rigidMesh: one.mesh
                                )
                                fbxPreviewSkinSourceDiagByMeshResource[resource] = FBXSkinningExtractor.makeBindingDiagnostics(
                                    doc: doc,
                                    geometryId: sum.geometryId,
                                    skeleton: skel
                                )
                                assets.setFbxSkinnedMesh(name: tempName, mesh: skinnedMesh)
                                importedSkinningByMeshResource[resource] = ImportedMeshSkinningFacts(
                                    meshResource: resource,
                                    geometryId: sum.geometryId,
                                    skinning: skin
                                )

                                // Precompute a small vertex sample set for dynamic rotation-arm endpoint.
                                // We keep this light (<=256 samples) to avoid per-frame CPU cost explosion.
                                do {
                                    let vCount = skinnedMesh.positions.count
                                    let target = min(256, max(16, vCount))
                                    let stride = max(1, vCount / target)
                                    var samples: [FbxArmSample] = []
                                    samples.reserveCapacity(min(target, vCount))
                                    var idx = 0
                                    while idx < vCount && samples.count < target {
                                        let w = skinnedMesh.weights0[idx]
                                        let sumW = w.x + w.y + w.z + w.w
                                        if sumW.isFinite && sumW > 1e-6 {
                                            samples.append(
                                                FbxArmSample(
                                                    p: skinnedMesh.positions[idx],
                                                    j: skinnedMesh.joints0[idx],
                                                    w: w
                                                )
                                            )
                                        }
                                        idx += stride
                                    }
                                    if samples.isEmpty, vCount > 0 {
                                        // Fallback: take a few vertices even if weights are zero (should be rare).
                                        let take = min(32, vCount)
                                        for i in 0..<take {
                                            samples.append(
                                                FbxArmSample(
                                                    p: skinnedMesh.positions[i],
                                                    j: skinnedMesh.joints0[i],
                                                    w: skinnedMesh.weights0[i]
                                                )
                                            )
                                        }
                                    }
                                    if !samples.isEmpty {
                                        fbxRotationArmSamplesByMeshResource[resource] = samples
                                    }
                                }

                                if fbxImportDiagEnabled {
                                    let skGpuOk = assets.getOrLoadMeshGPU(resource: resource, variant: .skinned) != nil
                                    tools.appendFbxImportLogLine(
                                        "[FBXSkin] runId=\(runId) #\(i) ok=1 skGpuOk=\(skGpuOk) zeroW=\(skin.verticesZeroWeight) maxInf=\(skin.maxInfluencesBeforeClamp) dropW=\(String(format: "%.3f", Double(skin.droppedWeightSum))) missingBind=\(skin.jointsMissingClusterBind)"
                                    )
                                }
                            } catch {
                                tools.appendFbxImportLogLine("[FBXSkin] runId=\(runId) #\(i) FAILED geoId=\(sum.geometryId) error=\(error)")
                            }
                        }
                        let geoId = sum.geometryId
                        let modelId = placement?.modelIdByGeometryId[geoId]
                        let modelName = modelId.flatMap { placement?.modelNameById[$0] }
                        let modelGlobal = modelId.flatMap { placement?.modelGlobalById[$0] } ?? matrix_identity_float4x4

                        // Cache Model xform extras for this mesh so we can log on selection changes
                        // without re-walking the FBX DOM later.
                        if let mid = modelId, let extra = fbxModelXformExtrasSummary(doc: doc, modelId: mid) {
                            fbxPreviewModelXformExtrasByMeshResource[resource] = extra
                        }

                        fbxPreviewMeshes.append(
                            FbxPreviewMeshEntry(
                                name: tempName,
                                boundsMin: sum.boundsMin,
                                boundsMax: sum.boundsMax,
                                triangleCount: sum.triangleCount,
                                geometryId: geoId,
                                modelId: modelId,
                                modelName: modelName,
                                modelGlobal: modelGlobal
                            )
                        )

                        let listIndex = fbxPreviewMeshes.count - 1
                        if sum.triangleCount > bestListTris {
                            bestListTris = sum.triangleCount
                            bestListIndex = listIndex
                        }
                    }

                    // Log a compact per-mesh line (cap to avoid spamming).
                    if i < 24 {
                        let modelInfo: String = {
                            let mid = placement?.modelIdByGeometryId[sum.geometryId]
                            let mname = mid.flatMap { placement?.modelNameById[$0] }
                            if let mid, let mname { return " model=\(mname)(\(mid))" }
                            if let mid { return " modelId=\(mid)" }
                            return ""
                        }()
                        tools.appendFbxImportLogLine("[FBXMesh] #\(i) id=\(sum.geometryId) name=\(sum.geometryName) tris=\(sum.triangleCount) verts=\(sum.vertexCount) normals=\(sum.hasNormals) uvs=\(sum.hasUVs)\(modelInfo)")
                    } else if i == 24 {
                        tools.appendFbxImportLogLine("[FBXMesh] ... (truncated)")
                    }

                    if sum.triangleCount > maxTris {
                        maxTris = sum.triangleCount
                        maxTrisIndex = i
                    }
                }

                // Use original FBX placement (Model transforms), not the debug grid normalization.
                tools.appendFbxImportLogLine("[FBXMesh] placement=fbxModelTransforms (no grid normalization)")

                // Publish mesh list to panel UI.
                let listItems: [MotionEditorToolState.PreviewMeshListItem] = fbxPreviewMeshes.enumerated().map { (i, e) in
                    let dn = e.modelName ?? "geoId=\(e.geometryId)"
                    return MotionEditorToolState.PreviewMeshListItem(
                        index: i,
                        meshResource: fbxPreviewResource(for: e),
                        displayName: dn,
                        triangleCount: e.triangleCount
                    )
                }
                tools.setPreviewMeshList(listItems, source: .fbx)
                if fbxImportDiagEnabled {
                    tools.appendFbxImportLogLine("[FBXMeshList] runId=\(runId) count=\(listItems.count)")
                    if !listItems.isEmpty {
                        for (i, it) in listItems.enumerated() {
                            if i < 32 {
                                tools.appendFbxImportLogLine("[FBXMeshList] runId=\(runId) #\(i) res=\(it.meshResource.debugIdentityLabel) display=\(it.displayName) tris=\(it.triangleCount)")
                            } else if i == 32 {
                                tools.appendFbxImportLogLine("[FBXMeshList] runId=\(runId) ... (truncated)")
                            }
                        }
                    }
                }

                // Phase 1:
                // Register a minimal imported skeletal asset so MotionEditor no longer relies
                // solely on runtime-private `ByTempName` caches as the source of truth.
                var registeredSkinnedMeshCount = 0
                if let skeletonDebug = importedAssetSkeletonDebug, !fbxPreviewMeshes.isEmpty {
                    let handle = ImportedSkeletonAssetHandle(rawValue: "fbxImport:\(debugName)")
                    let meshEntries: [ImportedSkeletonAssetMeshEntry] = fbxPreviewMeshes.map { e in
                        ImportedSkeletonAssetMeshEntry(
                            meshName: e.name,
                            meshResource: fbxPreviewResource(for: e),
                            geometryId: e.geometryId,
                            modelId: e.modelId,
                            modelName: e.modelName,
                            modelGlobal: e.modelGlobal
                        )
                    }
                    registeredSkinnedMeshCount = importedSkinningByMeshResource.count
                    assets.setImportedSkeletonAsset(
                        ImportedSkeletonAssetFacts(
                            handle: handle,
                            skeletonDebug: skeletonDebug,
                            meshEntries: meshEntries,
                            skinningByMeshResource: importedSkinningByMeshResource
                        )
                    )
                    tools.appendFbxImportLogLine(
                        "[FBXAsset] registered handle=\(handle.rawValue) meshes=\(meshEntries.count) skinnedMeshes=\(importedSkinningByMeshResource.count)"
                    )
                } else {
                    tools.appendFbxImportLogLine("[FBXAsset] registerSkipped reason=missingSkeletonOrMeshes")
                }

                // Select mesh: keep prior selection if valid, else pick the largest visible mesh.
                let preferred = tools.getPreviewSelectedMeshResource(source: .fbx)
                let selectedResource: RenderMeshResource? = {
                    if let preferred, importedPreviewEntry(for: preferred) != nil { return preferred }
                    if let b = bestListIndex, b >= 0, b < fbxPreviewMeshes.count {
                        return fbxPreviewResource(for: fbxPreviewMeshes[b])
                    }
                    return fbxPreviewMeshes.first.map(fbxPreviewResource(for:))
                }()
                fbxPreviewSelectedMeshResource = selectedResource
                tools.setPreviewSelectedMeshResource(selectedResource, source: .fbx)
                activePreviewMeshResource = selectedResource
                activeCharacterAnchorMeshResource = selectedResource
                if let selectedResource,
                   let selectedMatch = importedPreviewEntry(for: selectedResource) {
                    let s = selectedMatch.index
                    let selectedEntry = selectedMatch.entry
                    tools.appendFbxImportLogLine("[FBXMesh] selectedPreviewIndex=\(s) resource=\(selectedResource.debugIdentityLabel)")
                    if let selectedSkin = importedDiagnosticSkinning(for: fbxPreviewResource(for: selectedEntry), assets: assets) {
                        fbxLogImportedSkinDiagnostics(
                            tools: tools,
                            entry: selectedEntry,
                            skin: selectedSkin,
                            palette: nil,
                            tag: "importAutoSelect"
                        )
                    }
                } else {
                    tools.appendFbxImportLogLine("[FBXMesh] selectedPreviewIndex=none (no visible meshes)")
                }

                // Diagnostic: print Pre/Post/Geometric* properties for the selected mesh's Model (if any).
                if let selectedResource,
                   let selectedMatch = importedPreviewEntry(for: selectedResource) {
                    let e = selectedMatch.entry
                    let resource = fbxPreviewResource(for: e)
                    if let mid = e.modelId {
                        if let extra = fbxPreviewModelXformExtrasByMeshResource[resource] {
                            tools.appendFbxImportLogLine("[FBXModelXform] selected res=\(e.name) geoId=\(e.geometryId) modelId=\(mid) \(extra)")
                        } else {
                            tools.appendFbxImportLogLine("[FBXModelXform] selected res=\(e.name) geoId=\(e.geometryId) modelId=\(mid) (no Pre/Post/Geometric* props detected)")
                        }
                    } else {
                        tools.appendFbxImportLogLine("[FBXModelXform] selected res=\(e.name) geoId=\(e.geometryId) modelId=nil (geometry not bound to a Model?)")
                    }
                }

                // Diagnostic: list up to a few meshes that have non-trivial Model extras.
                var extraPrinted = 0
                for e in fbxPreviewMeshes {
                    guard let mid = e.modelId else { continue }
                    guard let extra = fbxPreviewModelXformExtrasByMeshResource[fbxPreviewResource(for: e)] else { continue }
                    if extraPrinted < 12 {
                        tools.appendFbxImportLogLine("[FBXModelXform] res=\(e.name) geoId=\(e.geometryId) modelId=\(mid) \(extra)")
                    } else if extraPrinted == 12 {
                        tools.appendFbxImportLogLine("[FBXModelXform] ... (truncated)")
                        break
                    }
                    extraPrinted += 1
                }

                // Sync initial scale from ToolState once preview meshes become available.
                fbxPreviewMeshScale = tools.getFbxPreviewScale()

                // Phase 3 summary (stay_preview): how many preview meshes have skinned data extracted.
                tools.appendFbxImportLogLine("[FBXSkin] skinnedMeshes=\(registeredSkinnedMeshCount)/\(fbxPreviewMeshes.count)")

                // Optional diag: run on the selected (largest) mesh only.
                if fbxImportDiagEnabled, let idx = maxTrisIndex, idx < extractedAll.count {
                    let diag = makeMeshDiag(mesh: extractedAll[idx].mesh)
                    let triCount = max(1, extractedAll[idx].summary.triangleCount)
                    tools.appendFbxImportLogLine("[FBXMeshDiag] selected nanPos=\(diag.nanPos) nanNrm=\(diag.nanNrm) zeroNrm=\(diag.zeroNrm) avgNrmLen=\(String(format: "%.3f", Double(diag.avgNrmLen))) degenerateTris=\(diag.degenerateTris)/\(triCount)")
                }
            } catch {
                tools.appendFbxImportLogLine("[FBXMesh] extract FAILED error=\(error)")
            }

            // Phase 2: extract skeleton (rest pose) and log summary.
            do {
                let skel = try FBXSkeletonExtractor.extractSkeleton(doc: doc)
                let jointCount = skel.joints.count
                let rootCount = skel.jointParents.filter { $0 < 0 }.count
                tools.appendFbxImportLogLine("[FBXSkeleton] joints=\(jointCount) roots=\(rootCount)")
            } catch {
                tools.appendFbxImportLogLine("[FBXSkeleton] extract FAILED error=\(error)")
            }

            let lines = FBXDump.makeSummaryLines(doc)
            for l in lines {
                tools.appendFbxImportLogLine(l)
            }

            let dtMs = Int(((CFAbsoluteTimeGetCurrent() - t0) * 1000.0).rounded())
            tools.appendFbxImportLogLine("[FBXImport] OK dtMs=\(dtMs)")
        } catch {
            let dtMs = Int(((CFAbsoluteTimeGetCurrent() - t0) * 1000.0).rounded())
            tools.appendFbxImportLogLine("[FBXImport] FAILED dtMs=\(dtMs)")
            tools.appendFbxImportLogLine("[FBXImport] error=\(error)")
        }
    }

    private func dumpFbxGeometryArraysDiag(doc: FBXDocument, tools: MotionEditorToolState, runId: Int, geoId: Int64) {
        guard let objects = doc.findFirst(path: ["Objects"]) else {
            tools.appendFbxImportLogLine("[FBXGeoDiag] runId=\(runId) geoId=\(geoId) objectsMissing")
            return
        }

        let geos = objects.children(named: "Geometry")
        guard !geos.isEmpty else {
            tools.appendFbxImportLogLine("[FBXGeoDiag] runId=\(runId) geoId=\(geoId) noGeometryNodes")
            return
        }

        func geometryId(_ geo: FBXNode) -> Int64? {
            for p in geo.properties {
                if case .int64(let v) = p { return v }
            }
            return nil
        }

        func sanitizeDisplayString(_ s: String) -> String {
            let prefix = s.split(separator: "\0", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? s
            return prefix.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        func geometryDisplayName(_ geo: FBXNode) -> String {
            for p in geo.properties {
                if case .string(let s) = p, !s.isEmpty, s != "Mesh" { return sanitizeDisplayString(s) }
            }
            return "Geometry(\(geometryId(geo) ?? 0))"
        }

        guard let g = geos.first(where: { geometryId($0) == geoId }) else {
            tools.appendFbxImportLogLine("[FBXGeoDiag] runId=\(runId) geoId=\(geoId) notFound geometryCount=\(geos.count)")
            return
        }

        let gName = geometryDisplayName(g)
        tools.appendFbxImportLogLine("[FBXGeoDiag] runId=\(runId) geoId=\(geoId) name=\(gName)")

        func firstArrayInt32(_ node: FBXNode) -> [Int32]? {
            for p in node.properties {
                if case .arrayInt32(let a) = p { return a }
            }
            return nil
        }

        func firstArrayDoubleOrFloat(_ node: FBXNode) -> [Double]? {
            for p in node.properties {
                switch p {
                case .arrayDouble(let a):
                    return a
                case .arrayFloat(let f):
                    return f.map(Double.init)
                default:
                    break
                }
            }
            return nil
        }

        func fnv1a64Add(_ x: UInt64, _ h: inout UInt64) {
            h ^= x
            h &*= 1099511628211
        }

        // Vertices: detect whether the raw decoded array already contains NaN/Inf or values too large for Float conversion.
        if let vNode = g.firstChild(named: "Vertices"), let a = firstArrayDoubleOrFloat(vNode) {
            var nan = 0
            var posInf = 0
            var negInf = 0
            var tooLargeForFloat = 0
            var maxAbsFinite: Double = 0
            var firstBad: [(i: Int, v: Double)] = []
            firstBad.reserveCapacity(8)

            let floatMax = Double(Float.greatestFiniteMagnitude)
            for (i, v) in a.enumerated() {
                if v.isNaN {
                    nan += 1
                    if firstBad.count < 8 { firstBad.append((i, v)) }
                } else if v == Double.infinity {
                    posInf += 1
                    if firstBad.count < 8 { firstBad.append((i, v)) }
                } else if v == -Double.infinity {
                    negInf += 1
                    if firstBad.count < 8 { firstBad.append((i, v)) }
                } else {
                    let av = abs(v)
                    if av > maxAbsFinite { maxAbsFinite = av }
                    if av > floatMax { tooLargeForFloat += 1 }
                }
            }

            // Stable-ish fingerprint via sampling the bitPatterns (avoid huge cost for massive arrays).
            let limit = 200_000
            let stride = max(1, a.count / limit)
            var h: UInt64 = 1469598103934665603
            var hashed = 0
            for i in Swift.stride(from: 0, to: a.count, by: stride) {
                fnv1a64Add(a[i].bitPattern, &h)
                hashed += 1
            }

            let badStr: String = firstBad.isEmpty
                ? "none"
                : firstBad.map { "\($0.i)=\($0.v)" }.joined(separator: ",")
            tools.appendFbxImportLogLine(
                "[FBXGeoDiag.Vertices] runId=\(runId) geoId=\(geoId) count=\(a.count) mod3=\(a.count % 3) nan=\(nan) posInf=\(posInf) negInf=\(negInf) tooLargeForFloat=\(tooLargeForFloat) maxAbsFinite=\(maxAbsFinite) hash=0x\(String(h, radix: 16)) hashStride=\(stride) hashedCount=\(hashed) firstBad=\(badStr)"
            )
        } else {
            tools.appendFbxImportLogLine("[FBXGeoDiag.Vertices] runId=\(runId) geoId=\(geoId) missing")
        }

        // PolygonVertexIndex: basic sanity + fingerprint (helps detect read-offset corruption).
        if let pNode = g.firstChild(named: "PolygonVertexIndex"), let a = firstArrayInt32(pNode) {
            var minV = Int32.max
            var maxV = Int32.min
            var negCount = 0
            for v in a {
                if v < minV { minV = v }
                if v > maxV { maxV = v }
                if v < 0 { negCount += 1 }
            }
            let limit = 200_000
            let stride = max(1, a.count / limit)
            var h: UInt64 = 1469598103934665603
            var hashed = 0
            for i in Swift.stride(from: 0, to: a.count, by: stride) {
                fnv1a64Add(UInt64(UInt32(bitPattern: a[i])), &h)
                hashed += 1
            }
            tools.appendFbxImportLogLine(
                "[FBXGeoDiag.PolygonVertexIndex] runId=\(runId) geoId=\(geoId) count=\(a.count) min=\(minV) max=\(maxV) negCount=\(negCount) hash=0x\(String(h, radix: 16)) hashStride=\(stride) hashedCount=\(hashed)"
            )
        } else {
            tools.appendFbxImportLogLine("[FBXGeoDiag.PolygonVertexIndex] runId=\(runId) geoId=\(geoId) missing")
        }
    }

    private struct MeshDiag {
        var nanPos: Int
        var nanNrm: Int
        var zeroNrm: Int
        var avgNrmLen: Float
        var degenerateTris: Int
    }

    private func makeMeshDiag(mesh: FBXMeshExtractor.MeshData) -> MeshDiag {
        func isBad(_ v: SIMD3<Float>) -> Bool {
            !(v.x.isFinite && v.y.isFinite && v.z.isFinite)
        }

        let nanPos = mesh.positions.reduce(0) { $0 + (isBad($1) ? 1 : 0) }
        let nanNrm = mesh.normals.reduce(0) { $0 + (isBad($1) ? 1 : 0) }
        let zeroNrm = mesh.normals.reduce(0) { acc, n in
            let len2 = simd_length_squared(n)
            return acc + ((len2.isFinite && len2 < 1e-10) ? 1 : 0)
        }
        let avgNrmLen: Float = {
            guard !mesh.normals.isEmpty else { return 0 }
            var sum: Float = 0
            var count: Float = 0
            for n in mesh.normals {
                let len = simd_length(n)
                if len.isFinite {
                    sum += len
                    count += 1
                }
            }
            if count <= 0 { return 0 }
            return sum / count
        }()

        var degenerate = 0
        if mesh.indices.count >= 3 {
            for t in stride(from: 0, to: mesh.indices.count - 2, by: 3) {
                let i0 = Int(mesh.indices[t + 0])
                let i1 = Int(mesh.indices[t + 1])
                let i2 = Int(mesh.indices[t + 2])
                if i0 < 0 || i1 < 0 || i2 < 0 || i0 >= mesh.positions.count || i1 >= mesh.positions.count || i2 >= mesh.positions.count {
                    degenerate += 1
                    continue
                }
                let p0 = mesh.positions[i0]
                let p1 = mesh.positions[i1]
                let p2 = mesh.positions[i2]
                let e1 = p1 - p0
                let e2 = p2 - p0
                let a2 = simd_length_squared(simd_cross(e1, e2))
                if !a2.isFinite || a2 < 1e-10 {
                    degenerate += 1
                }
            }
        }

        return MeshDiag(nanPos: nanPos, nanNrm: nanNrm, zeroNrm: zeroNrm, avgNrmLen: avgNrmLen, degenerateTris: degenerate)
    }
}

