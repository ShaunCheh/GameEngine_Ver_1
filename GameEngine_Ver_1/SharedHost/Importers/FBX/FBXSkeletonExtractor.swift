import Foundation
import simd

/// Phase 2: Extract a joint hierarchy (rest pose) from FBX DOM.
///
/// Scope (Phase 2):
/// - Build a joint list from `Objects/Model` nodes (typically `LimbNode` + `Root`)
/// - Use `Connections/C("OO", childId, parentId)` to establish parent relationships
/// - Read local TRS from `Properties70/P` (Lcl Translation/Rotation/Scaling)
/// - Compute local/global rest matrices (no PreRotation/PostRotation/GeometricTransform yet)
///
/// IMPORTANT (Phase 3+ skinning alignment):
/// - FBX skinning Cluster payload (`Transform` / `TransformLink`) is expressed in the FBX Model graph global space.
/// - If we compute joint globals only over the skeleton-subgraph (LimbNode/Root only), we can miss non-skeleton parents
///   (e.g. Null/Armature groups), producing joint globals in a different space than `TransformLink`.
/// - To keep Phase2 skeleton globals compatible with Phase3 Cluster binds, we prefer full-Model-graph globals when available.
enum FBXSkeletonExtractor {
    struct Joint: Equatable {
        var id: Int64
        var name: String
        /// `LimbNode` / `Root` / etc (as in FBX Model type string).
        var modelType: String
        var parentId: Int64?

        var localT: SIMD3<Float>
        var localRDeg: SIMD3<Float>
        var localS: SIMD3<Float>
    }

    struct Skeleton: Equatable {
        var debugName: String
        var joints: [Joint]
        /// Parent indices (same ordering as `joints`, -1 means root).
        var jointParents: [Int]
        /// Local rest matrices (MODEL space).
        var jointLocalRest: [simd_float4x4]
        /// Global rest matrices in FBX Model-graph global space.
        var jointGlobalRest: [simd_float4x4]
    }

    enum ExtractError: Error, CustomStringConvertible {
        case objectsMissing
        case connectionsMissing
        case noModels
        case noSkeletonModels

        var description: String {
            switch self {
            case .objectsMissing: return "FBXSkeletonExtractor: Objects node missing"
            case .connectionsMissing: return "FBXSkeletonExtractor: Connections node missing"
            case .noModels: return "FBXSkeletonExtractor: no Model nodes found"
            case .noSkeletonModels: return "FBXSkeletonExtractor: no skeleton-like Model nodes (LimbNode/Root)"
            }
        }
    }

    static func extractSkeleton(doc: FBXDocument) throws -> Skeleton {
        guard let objects = doc.findFirst(path: ["Objects"]) else { throw ExtractError.objectsMissing }
        guard let conns = doc.findFirst(path: ["Connections"]) else { throw ExtractError.connectionsMissing }

        let models = objects.children(named: "Model")
        guard !models.isEmpty else { throw ExtractError.noModels }

        // 1) Parse all Model nodes.
        var modelById: [Int64: Joint] = [:]
        modelById.reserveCapacity(models.count)
        for m in models {
            guard let id = firstInt64(m.properties) else { continue }
            let name = firstString(m.properties) ?? "Model(\(id))"
            let modelType = secondString(m.properties) ?? ""
            let (t, rDeg, s) = parseLclTRS(m)
            modelById[id] = Joint(
                id: id,
                name: sanitizeName(name),
                modelType: modelType,
                parentId: nil,
                localT: t,
                localRDeg: rDeg,
                localS: s
            )
        }

        // 2) Build parent relationships from Connections.
        // C: "OO", childId, parentId (Object-Object)
        for c in conns.children {
            guard c.name == "C" else { continue }
            guard let conn = parseConnection(c) else { continue }
            if conn.kind != "OO" { continue }
            let child = conn.fromId
            let parent = conn.toId
            if var j = modelById[child] {
                // Take the first parent; FBX can contain other graph edges (geometry->model etc).
                if j.parentId == nil {
                    j.parentId = parent
                    modelById[child] = j
                }
            }
        }

        // 3) Filter skeleton-like joints.
        // Keep LimbNode and Root; allow unknown if it has a LimbNode child? (not yet, keep strict).
        let skeletonIds: Set<Int64> = Set(modelById.values.compactMap { j in
            if j.modelType == "LimbNode" || j.modelType == "Root" { return j.id }
            return nil
        })
        guard !skeletonIds.isEmpty else { throw ExtractError.noSkeletonModels }

        // 4) Build adjacency among skeleton nodes only.
        var childrenByParent: [Int64: [Int64]] = [:]
        for id in skeletonIds {
            if let p = modelById[id]?.parentId, skeletonIds.contains(p) {
                childrenByParent[p, default: []].append(id)
            }
        }
        // Deterministic order.
        for k in childrenByParent.keys {
            childrenByParent[k]?.sort()
        }

        // 5) Find roots (skeleton nodes whose parent is not a skeleton node).
        var roots: [Int64] = []
        roots.reserveCapacity(8)
        for id in skeletonIds {
            let p = modelById[id]?.parentId
            if p == nil || !skeletonIds.contains(p!) {
                roots.append(id)
            }
        }
        roots.sort()

        // 6) DFS order from roots.
        var ordered: [Joint] = []
        ordered.reserveCapacity(skeletonIds.count)
        var visited: Set<Int64> = []
        visited.reserveCapacity(skeletonIds.count)

        func dfs(_ id: Int64) {
            if visited.contains(id) { return }
            visited.insert(id)
            if let j = modelById[id] {
                ordered.append(j)
            }
            for ch in childrenByParent[id] ?? [] {
                dfs(ch)
            }
        }
        for r in roots { dfs(r) }
        // In case of disconnected nodes, include remaining.
        if ordered.count < skeletonIds.count {
            let remaining = skeletonIds.subtracting(visited).sorted()
            for r in remaining { dfs(r) }
        }

        // 7) Build id->index and parent indices.
        var indexById: [Int64: Int] = [:]
        indexById.reserveCapacity(ordered.count)
        for (i, j) in ordered.enumerated() { indexById[j.id] = i }

        var parents: [Int] = Array(repeating: -1, count: ordered.count)
        for (i, j) in ordered.enumerated() {
            if let p = j.parentId, let pi = indexById[p] {
                parents[i] = pi
            }
        }

        // 8) Compute local rest matrices.
        var localM: [simd_float4x4] = []
        localM.reserveCapacity(ordered.count)
        for j in ordered {
            localM.append(makeLocalMatrixRest(t: j.localT, rDeg: j.localRDeg, s: j.localS))
        }

        // 9) Compute global rest matrices.
        //
        // Prefer full Model-graph globals (includes non-skeleton parents) so Phase2 matches Phase3 Cluster.TransformLink space.
        // Fallback: skeleton-subgraph globals.
        var globalM: [simd_float4x4] = Array(repeating: matrix_identity_float4x4, count: ordered.count)
        if let placement = try? FBXModelPlacementExtractor.extractPlacement(doc: doc) {
            for i in 0..<ordered.count {
                let id = ordered[i].id
                globalM[i] = placement.modelGlobalById[id] ?? localM[i]
            }
        } else {
            for i in 0..<ordered.count {
                let p = parents[i]
                if p >= 0 {
                    globalM[i] = globalM[p] * localM[i]
                } else {
                    globalM[i] = localM[i]
                }
            }
        }

        return Skeleton(
            debugName: doc.debugName,
            joints: ordered,
            jointParents: parents,
            jointLocalRest: localM,
            jointGlobalRest: globalM
        )
    }

    // MARK: - Parsing helpers

    private struct Connection {
        var kind: String
        var fromId: Int64
        var toId: Int64
    }

    private static func parseConnection(_ c: FBXNode) -> Connection? {
        // Expected: ["OO", childId, parentId] plus sometimes extra property.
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

    private static func parseLclTRS(_ model: FBXNode) -> (t: SIMD3<Float>, rDeg: SIMD3<Float>, s: SIMD3<Float>) {
        // Defaults per FBX convention.
        var t = SIMD3<Float>(0, 0, 0)
        var r = SIMD3<Float>(0, 0, 0)
        var s = SIMD3<Float>(1, 1, 1)

        guard let props70 = model.firstChild(named: "Properties70") else {
            return (t, r, s)
        }
        for p in props70.children where p.name == "P" {
            guard let propName = firstString(p.properties) else { continue }
            let values = numericTail(p.properties)
            if values.count < 3 { continue }
            let v = SIMD3<Float>(Float(values[0]), Float(values[1]), Float(values[2]))
            switch propName {
            case "Lcl Translation":
                t = v
            case "Lcl Rotation":
                r = v
            case "Lcl Scaling":
                s = v
            default:
                break
            }
        }
        return (t, r, s)
    }

    private static func numericTail(_ props: [FBXProperty]) -> [Double] {
        // FBX Properties70/P layout typically has strings in front and numeric values near the end.
        // Collect numeric scalars in order.
        var out: [Double] = []
        out.reserveCapacity(4)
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

    private static func firstInt64(_ props: [FBXProperty]) -> Int64? {
        for p in props {
            if case .int64(let v) = p { return v }
        }
        return nil
    }

    private static func firstString(_ props: [FBXProperty]) -> String? {
        for p in props {
            if case .string(let s) = p { return s }
        }
        return nil
    }

    private static func secondString(_ props: [FBXProperty]) -> String? {
        var found = 0
        for p in props {
            if case .string(let s) = p {
                found += 1
                if found == 2 { return s }
            }
        }
        return nil
    }

    private static func sanitizeName(_ s: String) -> String {
        // Similar to mesh extractor: strip NUL/control bytes for UI/log readability.
        let prefix = s.split(separator: "\0", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? s
        let filtered = prefix.unicodeScalars.filter { u in
            if u.value < 0x20 { return u == "\n" || u == "\t" }
            return true
        }
        let cleaned = String(String.UnicodeScalarView(filtered))
        return cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - Math

    private static func makeLocalMatrixRest(t: SIMD3<Float>, rDeg: SIMD3<Float>, s: SIMD3<Float>) -> simd_float4x4 {
        let rRad = rDeg * (Float.pi / 180.0)

        // Minimal Phase 2: assume intrinsic XYZ order.
        // This is not fully FBX-accurate (RotationOrder/PreRotation/PostRotation are ignored for now).
        let qx = simd_quatf(angle: rRad.x, axis: SIMD3<Float>(1, 0, 0))
        let qy = simd_quatf(angle: rRad.y, axis: SIMD3<Float>(0, 1, 0))
        let qz = simd_quatf(angle: rRad.z, axis: SIMD3<Float>(0, 0, 1))
        let q = simd_normalize(qz * qy * qx)

        let mt = simd_float4x4.translation(t)
        let mr = simd_float4x4.rotation(q)
        let ms = simd_float4x4(
            SIMD4<Float>(s.x, 0, 0, 0),
            SIMD4<Float>(0, s.y, 0, 0),
            SIMD4<Float>(0, 0, s.z, 0),
            SIMD4<Float>(0, 0, 0, 1)
        )
        return mt * mr * ms
    }
}

