import Foundation
import simd

/// Phase 3 (prep): Extract Model transforms and Geometry->Model bindings for placement.
///
/// Purpose (immediate need):
/// - Phase 1 multi-mesh preview previously used a debug grid layout + per-mesh normalization.
/// - To preview meshes in their **original FBX placement**, we must apply the corresponding `Model` node transforms.
///
/// Scope:
/// - Parse `Objects/Model` local TRS from `Properties70/P` (Lcl Translation/Rotation/Scaling)
/// - Parse `Connections/C("OO", childId, parentId)`:
///   - Model -> Model edges define the transform hierarchy
///   - Geometry -> Model edges bind a Geometry to a Model (mesh node)
/// - Compute global matrices from the Model hierarchy (no PreRotation/PostRotation/GeometricTransform yet)
enum FBXModelPlacementExtractor {
    struct Placement: Equatable {
        /// Global matrices for all parsed `Model` nodes.
        var modelGlobalById: [Int64: simd_float4x4]
        /// Optional debug names for models.
        var modelNameById: [Int64: String]
        /// Geometry id -> Model id (first binding edge found).
        var modelIdByGeometryId: [Int64: Int64]
        /// Diagnostics emitted while parsing TRS / building matrices.
        ///
        /// Intended for debug UI logs (e.g. MotionEditor FBX panel).
        var diagnostics: [String]
    }

    enum ExtractError: Error, CustomStringConvertible {
        case objectsMissing
        case connectionsMissing

        var description: String {
            switch self {
            case .objectsMissing: return "FBXModelPlacementExtractor: Objects node missing"
            case .connectionsMissing: return "FBXModelPlacementExtractor: Connections node missing"
            }
        }
    }

    static func extractPlacement(doc: FBXDocument) throws -> Placement {
        guard let objects = doc.findFirst(path: ["Objects"]) else { throw ExtractError.objectsMissing }
        guard let conns = doc.findFirst(path: ["Connections"]) else { throw ExtractError.connectionsMissing }

        // Gather Geometry ids (used for geometry->model binding).
        var geometryIds: Set<Int64> = []
        for g in objects.children(named: "Geometry") {
            if let id = firstInt64(g.properties) {
                geometryIds.insert(id)
            }
        }

        // Parse all Model nodes with local TRS.
        let models = objects.children(named: "Model")
        struct ModelNode {
            var id: Int64
            var name: String
            var modelType: String
            var parentId: Int64?
            var local: simd_float4x4
        }

        var modelById: [Int64: ModelNode] = [:]
        modelById.reserveCapacity(models.count)
        var diagnostics: [String] = []
        diagnostics.reserveCapacity(32)
        for m in models {
            guard let id = firstInt64(m.properties) else { continue }
            let name = sanitizeName(firstString(m.properties) ?? "Model(\(id))")
            let modelType = secondString(m.properties) ?? ""
            let (t, rDeg, s) = parseLclTRS(m, modelId: id, modelName: name, diagnostics: &diagnostics)
            modelById[id] = ModelNode(
                id: id,
                name: name,
                modelType: modelType,
                parentId: nil,
                local: makeLocalMatrixRest(t: t, rDeg: rDeg, s: s)
            )
        }

        // Parse connections:
        // - Model->Model parent chain
        // - Geometry->Model binding
        var modelIdByGeometryId: [Int64: Int64] = [:]
        modelIdByGeometryId.reserveCapacity(geometryIds.count)

        for c in conns.children {
            guard c.name == "C" else { continue }
            guard let conn = parseConnection(c), conn.kind == "OO" else { continue }

            let child = conn.fromId
            let parent = conn.toId

            if modelById[child] != nil, modelById[parent] != nil {
                // Model parent chain: only accept parent if it is also a Model.
                if var n = modelById[child], n.parentId == nil {
                    n.parentId = parent
                    modelById[child] = n
                }
            } else if geometryIds.contains(child), modelById[parent] != nil {
                // Geometry bound to Model.
                if modelIdByGeometryId[child] == nil {
                    modelIdByGeometryId[child] = parent
                }
            }
        }

        // Compute global matrices (memoized recursion).
        var globalCache: [Int64: simd_float4x4] = [:]
        globalCache.reserveCapacity(modelById.count)
        var visiting: Set<Int64> = []
        visiting.reserveCapacity(64)

        func global(_ id: Int64) -> simd_float4x4 {
            if let g = globalCache[id] { return g }
            guard let n = modelById[id] else { return matrix_identity_float4x4 }
            if visiting.contains(id) {
                // Cycle guard: return local as best-effort.
                return n.local
            }
            visiting.insert(id)
            let out: simd_float4x4
            if let p = n.parentId, modelById[p] != nil {
                out = global(p) * n.local
            } else {
                out = n.local
            }
            visiting.remove(id)
            globalCache[id] = out
            return out
        }

        var modelGlobalById: [Int64: simd_float4x4] = [:]
        modelGlobalById.reserveCapacity(modelById.count)
        var modelNameById: [Int64: String] = [:]
        modelNameById.reserveCapacity(modelById.count)
        for (id, n) in modelById {
            modelGlobalById[id] = global(id)
            modelNameById[id] = "\(n.name)" + (n.modelType.isEmpty ? "" : ":\(n.modelType)")
        }

        return Placement(
            modelGlobalById: modelGlobalById,
            modelNameById: modelNameById,
            modelIdByGeometryId: modelIdByGeometryId,
            diagnostics: diagnostics
        )
    }

    // MARK: - Parsing helpers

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

    private static func parseLclTRS(
        _ model: FBXNode,
        modelId: Int64,
        modelName: String,
        diagnostics: inout [String]
    ) -> (t: SIMD3<Float>, rDeg: SIMD3<Float>, s: SIMD3<Float>) {
        var t = SIMD3<Float>(0, 0, 0)
        var r = SIMD3<Float>(0, 0, 0)
        var s = SIMD3<Float>(1, 1, 1)

        guard let props70 = model.firstChild(named: "Properties70") else {
            return (t, r, s)
        }

        @inline(__always)
        func isFinite3D(_ v: SIMD3<Double>) -> Bool {
            v.x.isFinite && v.y.isFinite && v.z.isFinite
        }

        @inline(__always)
        func isConvertibleToFloat3D(_ v: SIMD3<Double>) -> Bool {
            let fMax = Double(Float.greatestFiniteMagnitude)
            if abs(v.x) > fMax || abs(v.y) > fMax || abs(v.z) > fMax { return false }
            let fx = Float(v.x), fy = Float(v.y), fz = Float(v.z)
            return fx.isFinite && fy.isFinite && fz.isFinite
        }

        @inline(__always)
        func safeVec3(
            _ values: [Double],
            propName: String,
            defaultValue: SIMD3<Float>,
            maxAbsReasonable: Double
        ) -> SIMD3<Float> {
            if values.count < 3 { return defaultValue }
            let d = SIMD3<Double>(values[0], values[1], values[2])
            if !isFinite3D(d) {
                if diagnostics.count < 128 {
                    diagnostics.append("[FBXPlacement] bad \(propName) nonFinite model=\(modelName)(\(modelId)) v=\(d)")
                }
                return defaultValue
            }
            if !isConvertibleToFloat3D(d) {
                if diagnostics.count < 128 {
                    diagnostics.append("[FBXPlacement] bad \(propName) overflowFloat model=\(modelName)(\(modelId)) v=\(d)")
                }
                return defaultValue
            }
            // Reject astronomically large values even if Float can represent them:
            // these typically indicate parse bugs or unrelated numeric fields being read as TRS.
            if abs(d.x) > maxAbsReasonable || abs(d.y) > maxAbsReasonable || abs(d.z) > maxAbsReasonable {
                if diagnostics.count < 128 {
                    diagnostics.append("[FBXPlacement] bad \(propName) unreasonableAbs model=\(modelName)(\(modelId)) v=\(d) maxAbs=\(maxAbsReasonable)")
                }
                return defaultValue
            }
            return SIMD3<Float>(Float(d.x), Float(d.y), Float(d.z))
        }

        for p in props70.children where p.name == "P" {
            guard let propName = firstString(p.properties) else { continue }
            let values = numericTail(p.properties)
            if values.count < 3 { continue }
            switch propName {
            case "Lcl Translation":
                t = safeVec3(values, propName: propName, defaultValue: SIMD3<Float>(0, 0, 0), maxAbsReasonable: 1.0e9)
            case "Lcl Rotation":
                r = safeVec3(values, propName: propName, defaultValue: SIMD3<Float>(0, 0, 0), maxAbsReasonable: 1.0e6)
            case "Lcl Scaling":
                s = safeVec3(values, propName: propName, defaultValue: SIMD3<Float>(1, 1, 1), maxAbsReasonable: 1.0e6)
            default:
                break
            }
        }
        return (t, r, s)
    }

    private static func numericTail(_ props: [FBXProperty]) -> [Double] {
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

    // MARK: - Math

    private static func makeLocalMatrixRest(t: SIMD3<Float>, rDeg: SIMD3<Float>, s: SIMD3<Float>) -> simd_float4x4 {
        let rRad = rDeg * (Float.pi / 180.0)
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

