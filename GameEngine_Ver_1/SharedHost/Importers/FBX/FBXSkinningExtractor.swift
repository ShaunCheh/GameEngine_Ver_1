import Foundation
import simd

/// Phase 3: Extract skinning (Skin/Cluster) data from FBX DOM.
///
/// Scope (Phase 3):
/// - Parse `Objects/Deformer` nodes: Skin + Cluster
/// - Parse `Connections/C("OO", fromId, toId)` graph:
///   - Geometry -> Skin
///   - Skin -> Cluster
///   - Cluster -> Model (joint link)
/// - Read Cluster payload:
///   - Indexes (control point indices)
///   - Weights
///   - Transform (mesh bind global)
///   - TransformLink (joint bind global)
/// - Build per-vertex `JOINTS_0` / `WEIGHTS_0` (4 influences, normalized)
/// - Build per-joint bind globals (MODEL space for the mesh) and inverseBindMatrices.
///
/// Notes:
/// - All matrices returned are in **mesh MODEL space** (same space as Phase 1 mesh positions),
///   before applying `RenderItem.modelMatrix`.
enum FBXSkinningExtractor {
    private enum MatrixLayout {
        case rowMajor
        case columnMajor
    }

    private struct DeformerNode {
        var id: Int64
        var name: String
        var type: String // "Skin" / "Cluster" / etc
        var node: FBXNode
    }

    private struct GeometryBindResolution {
        var geometryModelId: Int64?
        var geometryBindGlobal: simd_float4x4
        var source: String
    }

    struct SkinnedMeshData: Equatable {
        var positions: [SIMD3<Float>]
        var normals: [SIMD3<Float>]
        var joints0: [SIMD4<UInt8>]
        var weights0: [SIMD4<Float>]
        var indices: [UInt32]
    }

    struct SkinningData: Equatable {
        /// Per-joint parent index (same ordering as `skeleton.joints`). -1 means root.
        var jointParents: [Int]
        /// Inverse of mesh bind global (FBX global -> mesh MODEL space).
        ///
        /// Preferred source is the Geometry's bound `Model` pose/global matrix.
        /// Legacy fallback uses the first Cluster `Transform` only when no better
        /// geometry bind/global can be resolved from the FBX.
        ///
        /// Rationale:
        /// - GPU skinning operates in mesh MODEL space.
        /// - Test Pose in a global skeleton space needs a per-mesh conversion: `jointGlobalMesh = meshInvBindGlobal * jointGlobalGlobal`.
        var meshInvBindGlobal: simd_float4x4
        /// Joint global bind matrices in mesh MODEL space (one per joint).
        var jointBindGlobalsModel: [simd_float4x4]
        /// inverseBindMatrices in mesh MODEL space (one per joint).
        var inverseBindMatrices: [simd_float4x4]
        /// Rest-pose joint matrices for palette: `jointMatrix[j] = jointBindGlobal[j] * inverseBind[j]`.
        var jointMatricesRestPose: [simd_float4x4]

        /// Diagnostics.
        var verticesZeroWeight: Int
        var maxInfluencesBeforeClamp: Int
        var droppedWeightSum: Float
        var jointsMissingClusterBind: Int
    }

    enum ExtractError: Error, CustomStringConvertible {
        case objectsMissing
        case connectionsMissing
        case noDeformers
        case noSkinForGeometry(geoId: Int64)
        case noClustersForSkin(skinId: Int64)
        case skeletonEmpty
        case jointIndexOutOfRange(jointId: Int64, index: Int)
        case malformedCluster(clusterId: Int64, reason: String)
        case missingControlPointMap

        var description: String {
            switch self {
            case .objectsMissing:
                return "FBXSkinningExtractor: Objects node missing"
            case .connectionsMissing:
                return "FBXSkinningExtractor: Connections node missing"
            case .noDeformers:
                return "FBXSkinningExtractor: no Deformer nodes found"
            case .noSkinForGeometry(let geoId):
                return "FBXSkinningExtractor: no Skin Deformer connected to Geometry(\(geoId))"
            case .noClustersForSkin(let skinId):
                return "FBXSkinningExtractor: no Cluster Deformers connected to Skin(\(skinId))"
            case .skeletonEmpty:
                return "FBXSkinningExtractor: skeleton has no joints"
            case .jointIndexOutOfRange(let jointId, let idx):
                return "FBXSkinningExtractor: joint index out of range for jointId=\(jointId) idx=\(idx)"
            case .malformedCluster(let cid, let reason):
                return "FBXSkinningExtractor: malformed Cluster(\(cid)): \(reason)"
            case .missingControlPointMap:
                return "FBXSkinningExtractor: missing controlPointIndexByVertex mapping (Phase 1 output required)"
            }
        }
    }

    /// Extract skinning for one Geometry mesh, producing:
    /// - skinned vertex attributes (`joints0/weights0`)
    /// - bind globals + inverseBindMatrices for the given skeleton ordering
    static func extractSkinning(
        doc: FBXDocument,
        geometryId: Int64,
        skeleton: FBXSkeletonExtractor.Skeleton,
        rigidMesh: FBXMeshExtractor.MeshData
    ) throws -> (skinnedMesh: SkinnedMeshData, skin: SkinningData) {
        guard let objects = doc.findFirst(path: ["Objects"]) else { throw ExtractError.objectsMissing }
        guard let conns = doc.findFirst(path: ["Connections"]) else { throw ExtractError.connectionsMissing }
        guard !skeleton.joints.isEmpty else { throw ExtractError.skeletonEmpty }
        guard rigidMesh.controlPointIndexByVertex.count == rigidMesh.positions.count else {
            throw ExtractError.missingControlPointMap
        }

        // Gather Deformer nodes.
        let deformers = objects.children(named: "Deformer")
        guard !deformers.isEmpty else { throw ExtractError.noDeformers }

        var deformerById: [Int64: DeformerNode] = [:]
        deformerById.reserveCapacity(deformers.count)
        for d in deformers {
            guard let id = firstInt64(d.properties) else { continue }
            let name = sanitizeName(firstString(d.properties) ?? "Deformer(\(id))")
            let type = secondString(d.properties) ?? ""
            deformerById[id] = DeformerNode(id: id, name: name, type: type, node: d)
        }

        // Parse OO connections into adjacency lists.
        // We keep *all* OO edges and filter later (geometry->skin, skin->cluster, cluster->model).
        var toListByFrom: [Int64: [Int64]] = [:]
        toListByFrom.reserveCapacity(conns.children.count)
        var fromListByTo: [Int64: [Int64]] = [:]
        fromListByTo.reserveCapacity(conns.children.count)
        for c in conns.children {
            guard c.name == "C" else { continue }
            guard let conn = parseConnection(c), conn.kind == "OO" else { continue }
            toListByFrom[conn.fromId, default: []].append(conn.toId)
            fromListByTo[conn.toId, default: []].append(conn.fromId)
        }

        // 1) Geometry <-> Skin
        // FBX exporters are inconsistent about the edge direction here:
        // - some emit Geometry -> Skin
        // - others emit Skin -> Geometry
        let skinIds: [Int64] = ((toListByFrom[geometryId] ?? []) + (fromListByTo[geometryId] ?? [])).filter { id in
            deformerById[id]?.type == "Skin"
        }
        guard let skinId = skinIds.first else { throw ExtractError.noSkinForGeometry(geoId: geometryId) }

        // 2) Skin <-> Cluster*
        let clusterIds: [Int64] = ((toListByFrom[skinId] ?? []) + (fromListByTo[skinId] ?? [])).filter { id in
            deformerById[id]?.type == "Cluster"
        }
        guard !clusterIds.isEmpty else { throw ExtractError.noClustersForSkin(skinId: skinId) }

        // Skeleton joint id -> joint index.
        var jointIndexByModelId: [Int64: Int] = [:]
        jointIndexByModelId.reserveCapacity(skeleton.joints.count)
        for (i, j) in skeleton.joints.enumerated() {
            jointIndexByModelId[j.id] = i
        }

        // Per control-point influence list.
        // key: controlPointIndex, value: [(jointIndex, weight)]
        var influencesByCP: [Int: [(j: Int, w: Float)]] = [:]
        influencesByCP.reserveCapacity(64_000)

        let jointCount = skeleton.joints.count
        var bindGlobals: [simd_float4x4] = Array(repeating: matrix_identity_float4x4, count: jointCount)
        var invBind: [simd_float4x4] = Array(repeating: matrix_identity_float4x4, count: jointCount)
        var didBind: [Bool] = Array(repeating: false, count: jointCount)

        var maxInfluencesBeforeClamp = 0
        var jointsMissingClusterBind = 0
        var jointsFilledFromSkeletonRest = 0

        var layout: MatrixLayout? = nil

        @inline(__always)
        func linkBindError(_ m: simd_float4x4, _ ref: simd_float4x4) -> Double {
            // Compare translation + 3x3 basis columns; enough to distinguish transpose errors.
            let dt = SIMD3<Double>(Double(m.columns.3.x - ref.columns.3.x),
                                   Double(m.columns.3.y - ref.columns.3.y),
                                   Double(m.columns.3.z - ref.columns.3.z))
            let eT = simd_length_squared(dt)
            let a0 = SIMD3<Double>(Double(m.columns.0.x - ref.columns.0.x),
                                   Double(m.columns.0.y - ref.columns.0.y),
                                   Double(m.columns.0.z - ref.columns.0.z))
            let a1 = SIMD3<Double>(Double(m.columns.1.x - ref.columns.1.x),
                                   Double(m.columns.1.y - ref.columns.1.y),
                                   Double(m.columns.1.z - ref.columns.1.z))
            let a2 = SIMD3<Double>(Double(m.columns.2.x - ref.columns.2.x),
                                   Double(m.columns.2.y - ref.columns.2.y),
                                   Double(m.columns.2.z - ref.columns.2.z))
            return Double(eT + simd_length_squared(a0) + simd_length_squared(a1) + simd_length_squared(a2))
        }

        for cid in clusterIds {
            guard let dn = deformerById[cid] else { continue }
            let linked: [Int64] = ((toListByFrom[cid] ?? []) + (fromListByTo[cid] ?? []))
            guard let linkModelId = linked.first(where: { jointIndexByModelId[$0] != nil }),
                  let jointIndex = jointIndexByModelId[linkModelId],
                  let linkBindArr = dn.node.firstChild(named: "TransformLink").flatMap(firstArrayDoubleOrFloat),
                  linkBindArr.count >= 16 else { continue }
            let ref = skeleton.jointGlobalRest[jointIndex]
            let linkRow = mat4FromRowMajor16(linkBindArr)
            let linkCol = mat4FromColumnMajor16(linkBindArr)
            let errRow = linkBindError(linkRow, ref)
            let errCol = linkBindError(linkCol, ref)
            layout = (errCol < errRow) ? .columnMajor : .rowMajor
            break
        }
        let resolvedLayout = layout ?? .rowMajor
        let geometryBind = try resolveGeometryBindGlobal(
            doc: doc,
            geometryId: geometryId,
            layout: resolvedLayout,
            clusterIds: clusterIds,
            deformerById: deformerById,
            toListByFrom: toListByFrom,
            fromListByTo: fromListByTo
        )
        let meshInvBindGlobal = simd_inverse(geometryBind.geometryBindGlobal)

        // 3) For each Cluster, read payload and collect influences.
        for cid in clusterIds {
            guard let dn = deformerById[cid] else { continue }
            let node = dn.node

            // Cluster <-> joint Model link (pick the first connected Model id that exists in the skeleton).
            let linked: [Int64] = ((toListByFrom[cid] ?? []) + (fromListByTo[cid] ?? []))
            guard let linkModelId = linked.first(where: { jointIndexByModelId[$0] != nil }) else {
                throw ExtractError.malformedCluster(clusterId: cid, reason: "missing Cluster<->Model link in Connections (no linked skeleton joint id found)")
            }
            guard let jointIndex = jointIndexByModelId[linkModelId] else {
                // Cluster could be linked to a non-skeleton model; treat as malformed for Phase 3.
                throw ExtractError.malformedCluster(clusterId: cid, reason: "linked modelId=\(linkModelId) not found in skeleton joints")
            }
            if jointIndex < 0 || jointIndex >= jointCount {
                throw ExtractError.jointIndexOutOfRange(jointId: linkModelId, index: jointIndex)
            }

            guard let indexes = node.firstChild(named: "Indexes").flatMap(firstArrayInt32) else {
                throw ExtractError.malformedCluster(clusterId: cid, reason: "missing Indexes")
            }
            guard let weightsRaw = node.firstChild(named: "Weights").flatMap(firstArrayDoubleOrFloat) else {
                throw ExtractError.malformedCluster(clusterId: cid, reason: "missing Weights")
            }
            guard indexes.count == weightsRaw.count else {
                throw ExtractError.malformedCluster(clusterId: cid, reason: "Indexes/Weights count mismatch (\(indexes.count) vs \(weightsRaw.count))")
            }

            guard let linkBindArr = node.firstChild(named: "TransformLink").flatMap(firstArrayDoubleOrFloat), linkBindArr.count >= 16 else {
                throw ExtractError.malformedCluster(clusterId: cid, reason: "missing TransformLink (joint bind)")
            }
            let linkBind: simd_float4x4 = {
                switch resolvedLayout {
                case .rowMajor: return mat4FromRowMajor16(linkBindArr)
                case .columnMajor: return mat4FromColumnMajor16(linkBindArr)
                }
            }()

            // Convert joint bind to mesh MODEL space using the resolved geometry-wide bind basis.
            let jointBindModel = meshInvBindGlobal * linkBind
            let invBindModel = simd_inverse(jointBindModel)

            bindGlobals[jointIndex] = jointBindModel
            invBind[jointIndex] = invBindModel
            didBind[jointIndex] = true

            // Collect weights (control point indices).
            for i in 0..<indexes.count {
                let cp = Int(indexes[i])
                let w = Float(weightsRaw[i])
                if cp < 0 { continue }
                if !w.isFinite || w <= 0 { continue }
                influencesByCP[cp, default: []].append((j: jointIndex, w: w))
            }
        }

        // Fill missing joint bind globals using Phase-2 skeleton rest globals.
        //
        // Why:
        // - Some exporters do not emit Cluster bind matrices for every joint, especially for joints that have no weights.
        // - Leaving missing joints as identity collapses their positions to the origin and makes debug skeleton lines look wrong.
        // - We already trust `skeleton.jointGlobalRest` enough to disambiguate matrix layout; use it as a consistent fallback.
        //
        // How:
        // - `linkBind` and `skeleton.jointGlobalRest` are in the same FBX global space.
        // - We convert to mesh MODEL space using the resolved geometry-wide bind basis.
        // - This matches the space of Phase-1 vertex positions and the skinning palette.
        for j in 0..<jointCount where !didBind[j] {
            let restGlobal = skeleton.jointGlobalRest[j]
            let jointBindModel = meshInvBindGlobal * restGlobal
            bindGlobals[j] = jointBindModel
            invBind[j] = simd_inverse(jointBindModel)
            didBind[j] = true
            jointsFilledFromSkeletonRest += 1
        }

        // Diagnostics: original count of joints missing Cluster bind.
        jointsMissingClusterBind = jointsFilledFromSkeletonRest
        _ = maxInfluencesBeforeClamp // kept for output; updated below

        // 4) Build per-vertex joints/weights by mapping from control points.
        var joints0: [SIMD4<UInt8>] = []
        var weights0: [SIMD4<Float>] = []
        joints0.reserveCapacity(rigidMesh.positions.count)
        weights0.reserveCapacity(rigidMesh.positions.count)

        var verticesZeroWeight = 0
        var droppedWeightSum: Float = 0

        for v in 0..<rigidMesh.positions.count {
            let cp = Int(rigidMesh.controlPointIndexByVertex[v])
            let inf = influencesByCP[cp] ?? []
            if inf.isEmpty {
                verticesZeroWeight += 1
                joints0.append(SIMD4<UInt8>(0, 0, 0, 0))
                weights0.append(SIMD4<Float>(0, 0, 0, 0))
                continue
            }

            // Sort by weight descending.
            let sorted = inf.sorted { a, b in a.w > b.w }
            if sorted.count > maxInfluencesBeforeClamp { maxInfluencesBeforeClamp = sorted.count }

            let top = sorted.prefix(4)
            var js: [UInt8] = [0, 0, 0, 0]
            var ws: [Float] = [0, 0, 0, 0]
            var sum: Float = 0
            var k = 0
            for one in top {
                let j = one.j
                if j < 0 || j >= 256 { continue } // hard limit for JOINTS_0 U8
                js[k] = UInt8(j)
                let w = max(0, one.w)
                ws[k] = w
                sum += w
                k += 1
                if k >= 4 { break }
            }

            if sorted.count > 4 {
                for i in 4..<sorted.count {
                    droppedWeightSum += max(0, sorted[i].w)
                }
            }

            if sum > 1e-12 {
                let inv = 1.0 / sum
                ws[0] *= inv
                ws[1] *= inv
                ws[2] *= inv
                ws[3] *= inv
            } else {
                // All weights collapsed to 0 (e.g. non-finite inputs); treat as unweighted.
                verticesZeroWeight += 1
                js = [0, 0, 0, 0]
                ws = [0, 0, 0, 0]
            }

            joints0.append(SIMD4<UInt8>(js[0], js[1], js[2], js[3]))
            weights0.append(SIMD4<Float>(ws[0], ws[1], ws[2], ws[3]))
        }

        // 5) Rest-pose palette: bindGlobal * invBind (should be identity where bind is present).
        var restPalette: [simd_float4x4] = []
        restPalette.reserveCapacity(jointCount)
        for j in 0..<jointCount {
            restPalette.append(bindGlobals[j] * invBind[j])
        }

        let skinnedMesh = SkinnedMeshData(
            positions: rigidMesh.positions,
            normals: rigidMesh.normals,
            joints0: joints0,
            weights0: weights0,
            indices: rigidMesh.indices
        )

        let skin = SkinningData(
            jointParents: skeleton.jointParents,
            meshInvBindGlobal: meshInvBindGlobal,
            jointBindGlobalsModel: bindGlobals,
            inverseBindMatrices: invBind,
            jointMatricesRestPose: restPalette,
            verticesZeroWeight: verticesZeroWeight,
            maxInfluencesBeforeClamp: maxInfluencesBeforeClamp,
            droppedWeightSum: droppedWeightSum,
            jointsMissingClusterBind: jointsMissingClusterBind
        )

        return (skinnedMesh, skin)
    }

    static func makeBindingDiagnostics(
        doc: FBXDocument,
        geometryId: Int64,
        skeleton: FBXSkeletonExtractor.Skeleton,
        maxClusters: Int = 6
    ) -> [String] {
        guard let objects = doc.findFirst(path: ["Objects"]) else {
            return ["error=objectsMissing geoId=\(geometryId)"]
        }
        guard let conns = doc.findFirst(path: ["Connections"]) else {
            return ["error=connectionsMissing geoId=\(geometryId)"]
        }

        let models = objects.children(named: "Model")
        let deformers = objects.children(named: "Deformer")
        var modelNameById: [Int64: String] = [:]
        modelNameById.reserveCapacity(models.count)
        for m in models {
            guard let id = firstInt64(m.properties) else { continue }
            let name = sanitizeName(firstString(m.properties) ?? "Model(\(id))")
            let type = secondString(m.properties) ?? ""
            modelNameById[id] = type.isEmpty ? name : "\(name):\(type)"
        }

        var deformerById: [Int64: DeformerNode] = [:]
        deformerById.reserveCapacity(deformers.count)
        for d in deformers {
            guard let id = firstInt64(d.properties) else { continue }
            let name = sanitizeName(firstString(d.properties) ?? "Deformer(\(id))")
            let type = secondString(d.properties) ?? ""
            deformerById[id] = DeformerNode(id: id, name: name, type: type, node: d)
        }

        var toListByFrom: [Int64: [Int64]] = [:]
        var fromListByTo: [Int64: [Int64]] = [:]
        toListByFrom.reserveCapacity(conns.children.count)
        fromListByTo.reserveCapacity(conns.children.count)
        for c in conns.children {
            guard c.name == "C" else { continue }
            guard let conn = parseConnection(c), conn.kind == "OO" else { continue }
            toListByFrom[conn.fromId, default: []].append(conn.toId)
            fromListByTo[conn.toId, default: []].append(conn.fromId)
        }

        var jointIndexByModelId: [Int64: Int] = [:]
        jointIndexByModelId.reserveCapacity(skeleton.joints.count)
        for (i, joint) in skeleton.joints.enumerated() {
            jointIndexByModelId[joint.id] = i
        }

        let geometryModelId: Int64? = ((toListByFrom[geometryId] ?? []) + (fromListByTo[geometryId] ?? [])).first {
            modelNameById[$0] != nil
        }
        let skinIds: [Int64] = ((toListByFrom[geometryId] ?? []) + (fromListByTo[geometryId] ?? [])).filter {
            deformerById[$0]?.type == "Skin"
        }
        guard let skinId = skinIds.first else {
            return ["error=noSkinForGeometry geoId=\(geometryId) geometryModelId=\(geometryModelId.map(String.init) ?? "nil")"]
        }
        let clusterIds: [Int64] = ((toListByFrom[skinId] ?? []) + (fromListByTo[skinId] ?? [])).filter {
            deformerById[$0]?.type == "Cluster"
        }

        func linkedJointInfo(clusterId: Int64) -> (modelId: Int64, jointIndex: Int)? {
            let linked = ((toListByFrom[clusterId] ?? []) + (fromListByTo[clusterId] ?? []))
            guard let linkModelId = linked.first(where: { jointIndexByModelId[$0] != nil }),
                  let jointIndex = jointIndexByModelId[linkModelId] else {
                return nil
            }
            return (linkModelId, jointIndex)
        }

        var layout: MatrixLayout = .rowMajor
        var layoutSourceClusterId: Int64? = nil
        var layoutErrRow: Double = .nan
        var layoutErrCol: Double = .nan
        for cid in clusterIds {
            guard let info = linkedJointInfo(clusterId: cid),
                  let linkBindArr = deformerById[cid]?.node.firstChild(named: "TransformLink").flatMap(firstArrayDoubleOrFloat),
                  linkBindArr.count >= 16 else { continue }
            let ref = skeleton.jointGlobalRest[info.jointIndex]
            let linkRow = mat4FromRowMajor16(linkBindArr)
            let linkCol = mat4FromColumnMajor16(linkBindArr)
            layoutErrRow = linkBindError(linkRow, ref)
            layoutErrCol = linkBindError(linkCol, ref)
            layout = (layoutErrCol < layoutErrRow) ? .columnMajor : .rowMajor
            layoutSourceClusterId = cid
            break
        }

        let poseMatrixByNodeId = loadPoseMatrices(doc: doc, layout: layout)
        let geometryBind = try? resolveGeometryBindGlobal(
            doc: doc,
            geometryId: geometryId,
            layout: layout,
            clusterIds: clusterIds,
            deformerById: deformerById,
            toListByFrom: toListByFrom,
            fromListByTo: fromListByTo
        )

        var lines: [String] = []
        lines.reserveCapacity(16)
        let geometryModelName = geometryModelId.flatMap { modelNameById[$0] } ?? "nil"
        lines.append(
            "summary geoId=\(geometryId) geometryModelId=\(geometryModelId.map(String.init) ?? "nil") geometryModel=\(geometryModelName) skinId=\(skinId) clusterCount=\(clusterIds.count) poseNodeCount=\(poseMatrixByNodeId.count) layout=\(layout == .rowMajor ? "rowMajor" : "columnMajor") layoutSourceClusterId=\(layoutSourceClusterId.map(String.init) ?? "nil") geometryBindSource=\(geometryBind?.source ?? "unresolved") errRow=\(fmtDouble(layoutErrRow)) errCol=\(fmtDouble(layoutErrCol))"
        )

        if let geometryModelId, let pose = poseMatrixByNodeId[geometryModelId] {
            lines.append(
                "pose geometryModelId=\(geometryModelId) matrix{\(fmtMatBasisAndT(pose))}"
            )
        } else if let geometryModelId {
            lines.append("pose geometryModelId=\(geometryModelId) matrix=nil")
        }
        if let geometryBind {
            lines.append("geometryBind selected{\(fmtMatBasisAndT(geometryBind.geometryBindGlobal))}")
        }

        var interestingClusterIds: [Int64] = Array(clusterIds.prefix(max(1, maxClusters)))
        let rootIdx = skeleton.jointParents.firstIndex(where: { $0 < 0 }) ?? 0
        let j1 = min(1, max(0, skeleton.joints.count - 1))
        for targetIdx in [rootIdx, j1] {
            guard skeleton.joints.indices.contains(targetIdx) else { continue }
            let targetModelId = skeleton.joints[targetIdx].id
            if let cid = clusterIds.first(where: { linkedJointInfo(clusterId: $0)?.modelId == targetModelId }),
               !interestingClusterIds.contains(cid) {
                interestingClusterIds.append(cid)
            }
        }

        var firstMeshBind: simd_float4x4? = nil
        for cid in clusterIds {
            guard let meshBindArr = deformerById[cid]?.node.firstChild(named: "Transform").flatMap(firstArrayDoubleOrFloat),
                  meshBindArr.count >= 16 else { continue }
            firstMeshBind = decodeMatrix(meshBindArr, layout: layout)
            break
        }
        if let firstMeshBind {
            lines.append("clusterMeshBind first{\(fmtMatBasisAndT(firstMeshBind))}")
            if let geometryBind {
                lines.append(
                    "clusterMeshBindVsGeometryBind delta{\(fmtMatDelta(firstMeshBind, geometryBind.geometryBindGlobal))}"
                )
            }
        }

        for cid in interestingClusterIds {
            guard let dn = deformerById[cid] else { continue }
            let node = dn.node
            let info = linkedJointInfo(clusterId: cid)
            let linkModelId = info?.modelId
            let jointIndex = info?.jointIndex
            let jointName = jointIndex.flatMap { skeleton.joints.indices.contains($0) ? skeleton.joints[$0].name : nil } ?? "nil"
            let mode = node.firstChild(named: "Mode").flatMap(firstString) ?? "nil"
            let indexCount = node.firstChild(named: "Indexes").flatMap(firstArrayInt32)?.count ?? 0
            let weightCount = node.firstChild(named: "Weights").flatMap(firstArrayDoubleOrFloat)?.count ?? 0
            let meshBind = node.firstChild(named: "Transform").flatMap(firstArrayDoubleOrFloat).flatMap { $0.count >= 16 ? decodeMatrix($0, layout: layout) : nil }
            let linkBind = node.firstChild(named: "TransformLink").flatMap(firstArrayDoubleOrFloat).flatMap { $0.count >= 16 ? decodeMatrix($0, layout: layout) : nil }
            let assocBind = node.firstChild(named: "TransformAssociateModel").flatMap(firstArrayDoubleOrFloat).flatMap { $0.count >= 16 ? decodeMatrix($0, layout: layout) : nil }
            let pose = linkModelId.flatMap { poseMatrixByNodeId[$0] }
            let rest = jointIndex.flatMap { skeleton.jointGlobalRest.indices.contains($0) ? skeleton.jointGlobalRest[$0] : nil }

            lines.append(
                "cluster id=\(cid) name=\(dn.name) linkModelId=\(linkModelId.map(String.init) ?? "nil") jointIndex=\(jointIndex.map(String.init) ?? "nil") jointName=\(jointName) mode=\(mode) indexes=\(indexCount) weights=\(weightCount)"
            )
            if let meshBind {
                lines.append("cluster id=\(cid) transform{\(fmtMatBasisAndT(meshBind))}")
            } else {
                lines.append("cluster id=\(cid) transform=nil")
            }
            if let linkBind {
                lines.append("cluster id=\(cid) transformLink{\(fmtMatBasisAndT(linkBind))}")
            } else {
                lines.append("cluster id=\(cid) transformLink=nil")
            }
            if let assocBind {
                lines.append("cluster id=\(cid) transformAssociateModel{\(fmtMatBasisAndT(assocBind))}")
            } else {
                lines.append("cluster id=\(cid) transformAssociateModel=nil")
            }
            if let pose {
                lines.append("cluster id=\(cid) poseJoint{\(fmtMatBasisAndT(pose))}")
            } else {
                lines.append("cluster id=\(cid) poseJoint=nil")
            }
            if let rest {
                lines.append("cluster id=\(cid) skeletonRest{\(fmtMatBasisAndT(rest))}")
            } else {
                lines.append("cluster id=\(cid) skeletonRest=nil")
            }
            if let linkBind, let pose {
                lines.append("cluster id=\(cid) transformLinkVsPose delta{\(fmtMatDelta(linkBind, pose))}")
            }
            if let linkBind, let rest {
                lines.append("cluster id=\(cid) transformLinkVsRest delta{\(fmtMatDelta(linkBind, rest))}")
            }
            if let meshBind, let firstMeshBind {
                lines.append("cluster id=\(cid) transformVsFirstMeshBind delta{\(fmtMatDelta(meshBind, firstMeshBind))}")
            }
        }

        return lines
    }

    // MARK: - DOM helpers (local copies; can be deduplicated later)

    private struct Connection {
        var kind: String
        var fromId: Int64
        var toId: Int64
    }

    private static func parseConnection(_ c: FBXNode) -> Connection? {
        guard c.properties.count >= 3 else { return nil }
        guard let kind = firstString(c.properties) else { return nil }
        let ids = c.properties.compactMap { p -> Int64? in
            switch p {
            case .int64(let v): return v
            case .int32(let v): return Int64(v)
            case .int16(let v): return Int64(v)
            default: return nil
            }
        }
        guard ids.count >= 2 else { return nil }
        return Connection(kind: kind, fromId: ids[0], toId: ids[1])
    }

    private static func firstInt64(_ props: [FBXProperty]) -> Int64? {
        for p in props {
            if case .int64(let v) = p { return v }
        }
        return nil
    }

    private static func firstInt64(_ node: FBXNode) -> Int64? {
        firstInt64(node.properties)
    }

    private static func firstString(_ props: [FBXProperty]) -> String? {
        for p in props {
            if case .string(let s) = p { return s }
        }
        return nil
    }

    private static func firstString(_ node: FBXNode) -> String? {
        firstString(node.properties)
    }

    private static func secondString(_ props: [FBXProperty]) -> String? {
        var count = 0
        for p in props {
            if case .string(let s) = p {
                count += 1
                if count == 2 { return s }
            }
        }
        return nil
    }

    private static func sanitizeName(_ s: String) -> String {
        let prefix = s.split(separator: "\0", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? s
        let filtered = prefix.unicodeScalars.filter { u in
            if u.value < 0x20 { return u == "\n" || u == "\t" }
            return true
        }
        let cleaned = String(String.UnicodeScalarView(filtered))
        return cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func firstArrayInt32(_ node: FBXNode) -> [Int32]? {
        for p in node.properties {
            if case .arrayInt32(let a) = p { return a }
        }
        return nil
    }

    private static func firstArrayDoubleOrFloat(_ node: FBXNode) -> [Double]? {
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

    private static func loadPoseMatrices(
        doc: FBXDocument,
        layout: MatrixLayout
    ) -> [Int64: simd_float4x4] {
        guard let objects = doc.findFirst(path: ["Objects"]) else { return [:] }
        let poses = objects.children(named: "Pose")
        var poseMatrixByNodeId: [Int64: simd_float4x4] = [:]
        poseMatrixByNodeId.reserveCapacity(256)
        for pose in poses {
            for poseNode in pose.children where poseNode.name == "PoseNode" {
                guard let nodeId = poseNode.firstChild(named: "Node").flatMap(firstInt64),
                      let matrixArr = poseNode.firstChild(named: "Matrix").flatMap(firstArrayDoubleOrFloat),
                      matrixArr.count >= 16 else { continue }
                poseMatrixByNodeId[nodeId] = decodeMatrix(matrixArr, layout: layout)
            }
        }
        return poseMatrixByNodeId
    }

    private static func resolveGeometryModelId(
        doc: FBXDocument,
        geometryId: Int64,
        toListByFrom: [Int64: [Int64]],
        fromListByTo: [Int64: [Int64]]
    ) -> Int64? {
        if let placement = try? FBXModelPlacementExtractor.extractPlacement(doc: doc),
           let modelId = placement.modelIdByGeometryId[geometryId] {
            return modelId
        }
        guard let objects = doc.findFirst(path: ["Objects"]) else { return nil }
        let modelIds = Set(objects.children(named: "Model").compactMap { firstInt64($0.properties) })
        return ((toListByFrom[geometryId] ?? []) + (fromListByTo[geometryId] ?? [])).first { modelIds.contains($0) }
    }

    private static func resolveGeometryBindGlobal(
        doc: FBXDocument,
        geometryId: Int64,
        layout: MatrixLayout,
        clusterIds: [Int64],
        deformerById: [Int64: DeformerNode],
        toListByFrom: [Int64: [Int64]],
        fromListByTo: [Int64: [Int64]]
    ) throws -> GeometryBindResolution {
        let geometryModelId = resolveGeometryModelId(
            doc: doc,
            geometryId: geometryId,
            toListByFrom: toListByFrom,
            fromListByTo: fromListByTo
        )
        let poseMatrixByNodeId = loadPoseMatrices(doc: doc, layout: layout)
        if let geometryModelId, let pose = poseMatrixByNodeId[geometryModelId] {
            return GeometryBindResolution(
                geometryModelId: geometryModelId,
                geometryBindGlobal: pose,
                source: "poseGeometryModel"
            )
        }
        if let geometryModelId,
           let placement = try? FBXModelPlacementExtractor.extractPlacement(doc: doc),
           let modelGlobal = placement.modelGlobalById[geometryModelId] {
            return GeometryBindResolution(
                geometryModelId: geometryModelId,
                geometryBindGlobal: modelGlobal,
                source: "placementModelGlobalFallback"
            )
        }
        for cid in clusterIds {
            guard let meshBindArr = deformerById[cid]?.node.firstChild(named: "Transform").flatMap(firstArrayDoubleOrFloat),
                  meshBindArr.count >= 16 else { continue }
            return GeometryBindResolution(
                geometryModelId: geometryModelId,
                geometryBindGlobal: decodeMatrix(meshBindArr, layout: layout),
                source: "legacyFirstClusterTransformFallback"
            )
        }
        throw ExtractError.malformedCluster(clusterId: clusterIds.first ?? -1, reason: "unable to resolve geometry bind/global for Geometry(\(geometryId))")
    }

    private static func decodeMatrix(_ a: [Double], layout: MatrixLayout) -> simd_float4x4 {
        switch layout {
        case .rowMajor:
            return mat4FromRowMajor16(a)
        case .columnMajor:
            return mat4FromColumnMajor16(a)
        }
    }

    private static func fmtDouble(_ v: Double) -> String {
        guard v.isFinite else { return "nan" }
        return String(format: "%.3f", v)
    }

    private static func fmtVec3(_ v: SIMD3<Float>) -> String {
        String(format: "(%.3f,%.3f,%.3f)", Double(v.x), Double(v.y), Double(v.z))
    }

    private static func fmtMatBasisAndT(_ m: simd_float4x4) -> String {
        let x = SIMD3<Float>(m.columns.0.x, m.columns.0.y, m.columns.0.z)
        let y = SIMD3<Float>(m.columns.1.x, m.columns.1.y, m.columns.1.z)
        let z = SIMD3<Float>(m.columns.2.x, m.columns.2.y, m.columns.2.z)
        let t = SIMD3<Float>(m.columns.3.x, m.columns.3.y, m.columns.3.z)
        return "t=\(fmtVec3(t)) x=\(fmtVec3(x)) y=\(fmtVec3(y)) z=\(fmtVec3(z))"
    }

    private static func fmtMatDelta(_ a: simd_float4x4, _ b: simd_float4x4) -> String {
        let ta = SIMD3<Float>(a.columns.3.x, a.columns.3.y, a.columns.3.z)
        let tb = SIMD3<Float>(b.columns.3.x, b.columns.3.y, b.columns.3.z)
        let dt = tb - ta
        let dx = SIMD3<Float>(b.columns.0.x - a.columns.0.x, b.columns.0.y - a.columns.0.y, b.columns.0.z - a.columns.0.z)
        let dy = SIMD3<Float>(b.columns.1.x - a.columns.1.x, b.columns.1.y - a.columns.1.y, b.columns.1.z - a.columns.1.z)
        let dz = SIMD3<Float>(b.columns.2.x - a.columns.2.x, b.columns.2.y - a.columns.2.y, b.columns.2.z - a.columns.2.z)
        return "dt=\(fmtVec3(dt)) dx=\(fmtVec3(dx)) dy=\(fmtVec3(dy)) dz=\(fmtVec3(dz))"
    }

    private static func linkBindError(_ m: simd_float4x4, _ ref: simd_float4x4) -> Double {
        let dt = SIMD3<Double>(Double(m.columns.3.x - ref.columns.3.x),
                               Double(m.columns.3.y - ref.columns.3.y),
                               Double(m.columns.3.z - ref.columns.3.z))
        let eT = simd_length_squared(dt)
        let a0 = SIMD3<Double>(Double(m.columns.0.x - ref.columns.0.x),
                               Double(m.columns.0.y - ref.columns.0.y),
                               Double(m.columns.0.z - ref.columns.0.z))
        let a1 = SIMD3<Double>(Double(m.columns.1.x - ref.columns.1.x),
                               Double(m.columns.1.y - ref.columns.1.y),
                               Double(m.columns.1.z - ref.columns.1.z))
        let a2 = SIMD3<Double>(Double(m.columns.2.x - ref.columns.2.x),
                               Double(m.columns.2.y - ref.columns.2.y),
                               Double(m.columns.2.z - ref.columns.2.z))
        return Double(eT + simd_length_squared(a0) + simd_length_squared(a1) + simd_length_squared(a2))
    }

    /// FBX matrices are commonly stored as 16 scalars in row-major order.
    /// Swift `simd_float4x4` is column-major; convert accordingly.
    private static func mat4FromRowMajor16(_ a: [Double]) -> simd_float4x4 {
        let v0 = Float(a[0]), v1 = Float(a[1]), v2 = Float(a[2]), v3 = Float(a[3])
        let v4 = Float(a[4]), v5 = Float(a[5]), v6 = Float(a[6]), v7 = Float(a[7])
        let v8 = Float(a[8]), v9 = Float(a[9]), v10 = Float(a[10]), v11 = Float(a[11])
        let v12 = Float(a[12]), v13 = Float(a[13]), v14 = Float(a[14]), v15 = Float(a[15])
        return simd_float4x4(columns: (
            SIMD4<Float>(v0, v4, v8, v12),
            SIMD4<Float>(v1, v5, v9, v13),
            SIMD4<Float>(v2, v6, v10, v14),
            SIMD4<Float>(v3, v7, v11, v15)
        ))
    }

    /// Interpret 16 scalars as column-major (already in `simd_float4x4` column order).
    private static func mat4FromColumnMajor16(_ a: [Double]) -> simd_float4x4 {
        let v0 = Float(a[0]), v1 = Float(a[1]), v2 = Float(a[2]), v3 = Float(a[3])
        let v4 = Float(a[4]), v5 = Float(a[5]), v6 = Float(a[6]), v7 = Float(a[7])
        let v8 = Float(a[8]), v9 = Float(a[9]), v10 = Float(a[10]), v11 = Float(a[11])
        let v12 = Float(a[12]), v13 = Float(a[13]), v14 = Float(a[14]), v15 = Float(a[15])
        return simd_float4x4(columns: (
            SIMD4<Float>(v0, v1, v2, v3),
            SIMD4<Float>(v4, v5, v6, v7),
            SIMD4<Float>(v8, v9, v10, v11),
            SIMD4<Float>(v12, v13, v14, v15)
        ))
    }
}

