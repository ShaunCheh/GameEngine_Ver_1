import Foundation
import simd

/// Phase 1: Extract a static triangle mesh from FBX DOM.
///
/// Scope (Phase 1):
/// - Geometry/Vertices + PolygonVertexIndex
/// - Optional normals/uvs for common FBX layer element modes
/// - Triangulate polygons using a triangle fan
enum FBXMeshExtractor {
    struct MeshData: Equatable {
        var positions: [SIMD3<Float>]
        var normals: [SIMD3<Float>]
        var uvs: [SIMD2<Float>]?
        var indices: [UInt32]
    }

    struct MeshSummary: Equatable {
        var geometryId: Int64
        var geometryName: String
        var triangleCount: Int
        var vertexCount: Int
        var hasNormals: Bool
        var hasUVs: Bool
        var boundsMin: SIMD3<Float>
        var boundsMax: SIMD3<Float>
        /// Number of control points (from the raw `Vertices` array) that contain non-finite values (NaN/Inf).
        ///
        /// Notes:
        /// - Some assets may contain stray non-finite control points. We should not drop the entire mesh.
        /// - Phase 1 fix: we drop any triangles that reference non-finite control points.
        var nonFiniteControlPointCount: Int
        /// Count of triangles dropped because any of its vertices referenced a non-finite control point.
        var droppedTrianglesNonFinitePos: Int
        /// A small sample of offending control point indices (for logging/debugging).
        var nonFiniteControlPointSample: [Int]

        /// Number of control points that are finite in Double but overflow to non-finite when converted to Float.
        ///
        /// This can happen when FBX stores extremely large coordinates; `Double` can represent them, but `Float` cannot.
        var overflowControlPointCount: Int
        /// Count of triangles dropped because any of its vertices overflowed during Double->Float conversion.
        var droppedTrianglesOverflowPos: Int
        /// A small sample of overflow control point indices (for logging/debugging).
        var overflowControlPointSample: [Int]
    }

    enum ExtractError: Error, CustomStringConvertible {
        case objectsMissing
        case noGeometry
        case geometryNotMesh(name: String)
        case missingVertices(geoName: String)
        case missingPolygonVertexIndex(geoName: String)
        case malformedVertices(geoName: String, count: Int)
        case oobControlPointIndex(geoName: String, index: Int, controlPointCount: Int)

        var description: String {
            switch self {
            case .objectsMissing:
                return "FBXMeshExtractor: Objects node missing"
            case .noGeometry:
                return "FBXMeshExtractor: no Geometry nodes found"
            case .geometryNotMesh(let n):
                return "FBXMeshExtractor: geometry is not a Mesh: \(n)"
            case .missingVertices(let n):
                return "FBXMeshExtractor: missing Vertices for geometry \(n)"
            case .missingPolygonVertexIndex(let n):
                return "FBXMeshExtractor: missing PolygonVertexIndex for geometry \(n)"
            case .malformedVertices(let n, let c):
                return "FBXMeshExtractor: malformed Vertices for geometry \(n) (count=\(c))"
            case .oobControlPointIndex(let n, let i, let k):
                return "FBXMeshExtractor: oob control point index \(i) (count=\(k)) for geometry \(n)"
            }
        }
    }

    // MARK: - Public API

    /// Extract the "best" (largest) mesh Geometry from FBX `Objects`.
    static func extractBestMesh(doc: FBXDocument) throws -> (mesh: MeshData, summary: MeshSummary) {
        guard let objects = doc.findFirst(path: ["Objects"]) else { throw ExtractError.objectsMissing }
        let geos = objects.children(named: "Geometry")
        guard !geos.isEmpty else { throw ExtractError.noGeometry }

        var best: (mesh: MeshData, summary: MeshSummary)? = nil
        for g in geos {
            guard isMeshGeometry(g) else { continue }
            if let (mesh, sum) = try? extractMeshFromGeometryNode(g) {
                if best == nil || sum.triangleCount > (best?.summary.triangleCount ?? 0) {
                    best = (mesh, sum)
                }
            }
        }
        if let best { return best }

        // If none extracted, attempt first and surface the real error.
        let first = geos[0]
        if !isMeshGeometry(first) { throw ExtractError.geometryNotMesh(name: geometryDisplayName(first)) }
        return try extractMeshFromGeometryNode(first)
    }

    /// Extract all mesh Geometry nodes as rigid triangle meshes (Phase 1).
    ///
    /// Notes:
    /// - This returns **one MeshData per Geometry node** (no Model transform application yet).
    /// - Some Geometry nodes may fail extraction; the caller can decide whether to be strict.
    static func extractAllMeshes(doc: FBXDocument) throws -> [(mesh: MeshData, summary: MeshSummary)] {
        guard let objects = doc.findFirst(path: ["Objects"]) else { throw ExtractError.objectsMissing }
        let geos = objects.children(named: "Geometry")
        guard !geos.isEmpty else { throw ExtractError.noGeometry }

        var out: [(mesh: MeshData, summary: MeshSummary)] = []
        out.reserveCapacity(geos.count)
        for g in geos {
            guard isMeshGeometry(g) else { continue }
            let one = try extractMeshFromGeometryNode(g)
            out.append(one)
        }
        return out
    }

    // MARK: - Geometry extraction

    private struct LayerNormals {
        var mapping: String
        var reference: String
        var direct: [SIMD3<Float>]
        var indices: [Int32]?
    }

    private struct LayerUVs {
        var mapping: String
        var reference: String
        var direct: [SIMD2<Float>]
        var indices: [Int32]?
    }

    private static func extractMeshFromGeometryNode(_ geo: FBXNode) throws -> (mesh: MeshData, summary: MeshSummary) {
        let geoId = geometryId(geo)
        let geoName = geometryDisplayName(geo)

        guard let vertsRaw = geo.firstChild(named: "Vertices").flatMap(firstArrayDoubleOrFloat) else {
            throw ExtractError.missingVertices(geoName: geoName)
        }
        guard vertsRaw.count % 3 == 0 else {
            throw ExtractError.malformedVertices(geoName: geoName, count: vertsRaw.count)
        }
        let controlPointCount = vertsRaw.count / 3

        guard let polyIdx = geo.firstChild(named: "PolygonVertexIndex").flatMap(firstArrayInt32) else {
            throw ExtractError.missingPolygonVertexIndex(geoName: geoName)
        }

        let normalsLayer = parseLayerNormals(geo)
        let uvsLayer = parseLayerUVs(geo)

        var outPos: [SIMD3<Float>] = []
        var outNrm: [SIMD3<Float>] = []
        var outUv: [SIMD2<Float>] = []
        var outIdx: [UInt32] = []
        outIdx.reserveCapacity(max(0, polyIdx.count))

        var boundsMin = SIMD3<Float>(repeating: Float.greatestFiniteMagnitude)
        var boundsMax = SIMD3<Float>(repeating: -Float.greatestFiniteMagnitude)

        // Diagnostics: non-finite / overflow raw positions (control points) and dropped triangles.
        var nonFiniteCPs: Set<Int> = []
        var nonFiniteCPSample: [Int] = []
        nonFiniteCPSample.reserveCapacity(8)
        var overflowCPs: Set<Int> = []
        var overflowCPSample: [Int] = []
        overflowCPSample.reserveCapacity(8)
        var droppedTrisNonFinitePos: Int = 0
        var droppedTrisOverflowPos: Int = 0

        // Build triangles by walking polygons.
        var poly: [(cp: Int, pv: Int)] = []
        poly.reserveCapacity(8)

        @inline(__always)
        func recordNonFiniteControlPoint(_ cpIndex: Int) {
            if nonFiniteCPs.contains(cpIndex) { return }
            nonFiniteCPs.insert(cpIndex)
            if nonFiniteCPSample.count < 8 {
                nonFiniteCPSample.append(cpIndex)
            }
        }

        @inline(__always)
        func recordOverflowControlPoint(_ cpIndex: Int) {
            if overflowCPs.contains(cpIndex) { return }
            overflowCPs.insert(cpIndex)
            if overflowCPSample.count < 8 {
                overflowCPSample.append(cpIndex)
            }
        }

        @inline(__always)
        func readControlPointD(cpIndex: Int) throws -> SIMD3<Double> {
            if cpIndex < 0 || cpIndex >= controlPointCount {
                throw ExtractError.oobControlPointIndex(geoName: geoName, index: cpIndex, controlPointCount: controlPointCount)
            }
            let base = cpIndex * 3
            return SIMD3<Double>(vertsRaw[base + 0], vertsRaw[base + 1], vertsRaw[base + 2])
        }

        @inline(__always)
        func isFinite3D(_ p: SIMD3<Double>) -> Bool {
            p.x.isFinite && p.y.isFinite && p.z.isFinite
        }

        @inline(__always)
        func isConvertibleToFloat3D(_ p: SIMD3<Double>) -> Bool {
            // Guard against Double->Float overflow turning into +/-inf.
            let fMax = Double(Float.greatestFiniteMagnitude)
            if abs(p.x) > fMax || abs(p.y) > fMax || abs(p.z) > fMax { return false }
            // Also ensure actual conversion stays finite (handles NaN/Inf too, but we check those separately).
            let fx = Float(p.x)
            let fy = Float(p.y)
            let fz = Float(p.z)
            return fx.isFinite && fy.isFinite && fz.isFinite
        }

        func emitVertex(cpIndex: Int, pvIndex: Int, pos: SIMD3<Float>) -> UInt32 {
            let p = pos
            outPos.append(p)

            boundsMin = simd_min(boundsMin, p)
            boundsMax = simd_max(boundsMax, p)

            if let layer = normalsLayer, let n = sampleNormal(layer: layer, cpIndex: cpIndex, pvIndex: pvIndex, controlPointCount: controlPointCount) {
                outNrm.append(n)
            } else {
                outNrm.append(.zero) // placeholder; computed later if needed
            }

            if let layer = uvsLayer, let uv = sampleUV(layer: layer, cpIndex: cpIndex, pvIndex: pvIndex, controlPointCount: controlPointCount) {
                outUv.append(uv)
            }

            return UInt32(outPos.count - 1)
        }

        // FBX: negative value indicates polygon end, and index = -v - 1.
        for pv in 0..<polyIdx.count {
            let raw = polyIdx[pv]
            let cp: Int = {
                if raw < 0 { return Int(-raw - 1) }
                return Int(raw)
            }()
            poly.append((cp: cp, pv: pv))

            let isEnd = (raw < 0)
            if isEnd {
                if poly.count >= 3 {
                    // Triangle fan: (0, i, i+1)
                    let v0 = poly[0]
                    for i in 1..<(poly.count - 1) {
                        let v1 = poly[i]
                        let v2 = poly[i + 1]

                        let p0d = try readControlPointD(cpIndex: v0.cp)
                        let p1d = try readControlPointD(cpIndex: v1.cp)
                        let p2d = try readControlPointD(cpIndex: v2.cp)
                        let f0 = isFinite3D(p0d)
                        let f1 = isFinite3D(p1d)
                        let f2 = isFinite3D(p2d)
                        if !f0 { recordNonFiniteControlPoint(v0.cp) }
                        if !f1 { recordNonFiniteControlPoint(v1.cp) }
                        if !f2 { recordNonFiniteControlPoint(v2.cp) }

                        let c0 = f0 && isConvertibleToFloat3D(p0d)
                        let c1 = f1 && isConvertibleToFloat3D(p1d)
                        let c2 = f2 && isConvertibleToFloat3D(p2d)
                        if f0 && !c0 { recordOverflowControlPoint(v0.cp) }
                        if f1 && !c1 { recordOverflowControlPoint(v1.cp) }
                        if f2 && !c2 { recordOverflowControlPoint(v2.cp) }

                        if !(c0 && c1 && c2) {
                            if !(f0 && f1 && f2) {
                                droppedTrisNonFinitePos += 1
                            } else {
                                droppedTrisOverflowPos += 1
                            }
                            continue
                        }

                        let i0 = emitVertex(cpIndex: v0.cp, pvIndex: v0.pv, pos: SIMD3<Float>(Float(p0d.x), Float(p0d.y), Float(p0d.z)))
                        let i1 = emitVertex(cpIndex: v1.cp, pvIndex: v1.pv, pos: SIMD3<Float>(Float(p1d.x), Float(p1d.y), Float(p1d.z)))
                        let i2 = emitVertex(cpIndex: v2.cp, pvIndex: v2.pv, pos: SIMD3<Float>(Float(p2d.x), Float(p2d.y), Float(p2d.z)))
                        outIdx.append(i0); outIdx.append(i1); outIdx.append(i2)
                    }
                }
                poly.removeAll(keepingCapacity: true)
            }
        }

        // If normals were missing, compute flat normals per triangle.
        var hasNormals = false
        if let layer = normalsLayer {
            hasNormals = !layer.direct.isEmpty
        }
        if !hasNormals {
            computeFlatNormals(positions: outPos, normalsOut: &outNrm, indices: outIdx)
        } else {
            // Normalize any provided normals (some exporters store unnormalized values).
            for i in 0..<outNrm.count {
                let n = outNrm[i]
                if !(n.x.isFinite && n.y.isFinite && n.z.isFinite) {
                    outNrm[i] = SIMD3<Float>(0, 1, 0)
                    continue
                }
                let len2 = simd_length_squared(n)
                if len2 > 1e-12 {
                    outNrm[i] = n / sqrt(len2)
                } else {
                    outNrm[i] = SIMD3<Float>(0, 1, 0)
                }
            }
        }

        let mesh = MeshData(
            positions: outPos,
            normals: outNrm,
            uvs: outUv.count == outPos.count ? outUv : nil,
            indices: outIdx
        )

        let triCount = outIdx.count / 3
        if outPos.isEmpty || triCount == 0 {
            // Avoid propagating +/-greatestFiniteMagnitude when no triangles survived filtering.
            boundsMin = .zero
            boundsMax = .zero
        }
        let summary = MeshSummary(
            geometryId: geoId,
            geometryName: geoName,
            triangleCount: triCount,
            vertexCount: outPos.count,
            hasNormals: hasNormals,
            hasUVs: (outUv.count == outPos.count),
            boundsMin: boundsMin,
            boundsMax: boundsMax,
            nonFiniteControlPointCount: nonFiniteCPs.count,
            droppedTrianglesNonFinitePos: droppedTrisNonFinitePos,
            nonFiniteControlPointSample: nonFiniteCPSample,
            overflowControlPointCount: overflowCPs.count,
            droppedTrianglesOverflowPos: droppedTrisOverflowPos,
            overflowControlPointSample: overflowCPSample
        )

        return (mesh, summary)
    }

    private static func computeFlatNormals(positions: [SIMD3<Float>], normalsOut: inout [SIMD3<Float>], indices: [UInt32]) {
        if normalsOut.count != positions.count {
            normalsOut = Array(repeating: .zero, count: positions.count)
        }
        if indices.count % 3 != 0 { return }
        for t in stride(from: 0, to: indices.count, by: 3) {
            let i0 = Int(indices[t + 0])
            let i1 = Int(indices[t + 1])
            let i2 = Int(indices[t + 2])
            if i0 < 0 || i1 < 0 || i2 < 0 || i0 >= positions.count || i1 >= positions.count || i2 >= positions.count { continue }
            let p0 = positions[i0]
            let p1 = positions[i1]
            let p2 = positions[i2]
            let e1 = p1 - p0
            let e2 = p2 - p0
            let n = simd_cross(e1, e2)
            let len2 = simd_length_squared(n)
            let nn: SIMD3<Float> = (len2 > 1e-12) ? (n / sqrt(len2)) : SIMD3<Float>(0, 1, 0)
            normalsOut[i0] = nn
            normalsOut[i1] = nn
            normalsOut[i2] = nn
        }
    }

    // MARK: - Layer parsing

    private static func parseLayerNormals(_ geo: FBXNode) -> LayerNormals? {
        guard let node = geo.children(named: "LayerElementNormal").first else { return nil }
        let mapping = node.firstChild(named: "MappingInformationType").flatMap(firstString) ?? ""
        let reference = node.firstChild(named: "ReferenceInformationType").flatMap(firstString) ?? ""
        guard let raw = node.firstChild(named: "Normals").flatMap(firstArrayDoubleOrFloat) else { return nil }
        if raw.count % 3 != 0 { return nil }
        var direct: [SIMD3<Float>] = []
        direct.reserveCapacity(raw.count / 3)
        for i in stride(from: 0, to: raw.count, by: 3) {
            direct.append(SIMD3<Float>(Float(raw[i + 0]), Float(raw[i + 1]), Float(raw[i + 2])))
        }
        let idx = node.firstChild(named: "NormalsIndex").flatMap(firstArrayInt32)
        return LayerNormals(mapping: mapping, reference: reference, direct: direct, indices: idx)
    }

    private static func parseLayerUVs(_ geo: FBXNode) -> LayerUVs? {
        guard let node = geo.children(named: "LayerElementUV").first else { return nil }
        let mapping = node.firstChild(named: "MappingInformationType").flatMap(firstString) ?? ""
        let reference = node.firstChild(named: "ReferenceInformationType").flatMap(firstString) ?? ""
        guard let raw = node.firstChild(named: "UV").flatMap(firstArrayDoubleOrFloat) else { return nil }
        if raw.count % 2 != 0 { return nil }
        var direct: [SIMD2<Float>] = []
        direct.reserveCapacity(raw.count / 2)
        for i in stride(from: 0, to: raw.count, by: 2) {
            direct.append(SIMD2<Float>(Float(raw[i + 0]), Float(raw[i + 1])))
        }
        let idx = node.firstChild(named: "UVIndex").flatMap(firstArrayInt32)
        return LayerUVs(mapping: mapping, reference: reference, direct: direct, indices: idx)
    }

    private static func sampleNormal(layer: LayerNormals, cpIndex: Int, pvIndex: Int, controlPointCount: Int) -> SIMD3<Float>? {
        if layer.direct.isEmpty { return nil }
        let elementIndex: Int = {
            if layer.mapping == "ByPolygonVertex" { return pvIndex }
            // Common variants: "ByVertice" or "ByVertex"
            if layer.mapping.hasPrefix("ByVert") { return cpIndex }
            return pvIndex
        }()
        let directIndex: Int = {
            if layer.reference == "IndexToDirect", let idx = layer.indices {
                let k = clampIndex(elementIndex, max: idx.count)
                return Int(idx[k])
            }
            return elementIndex
        }()
        let k = clampIndex(directIndex, max: layer.direct.count)
        _ = controlPointCount
        return layer.direct[k]
    }

    private static func sampleUV(layer: LayerUVs, cpIndex: Int, pvIndex: Int, controlPointCount: Int) -> SIMD2<Float>? {
        if layer.direct.isEmpty { return nil }
        let elementIndex: Int = {
            if layer.mapping == "ByPolygonVertex" { return pvIndex }
            if layer.mapping.hasPrefix("ByVert") { return cpIndex }
            return pvIndex
        }()
        let directIndex: Int = {
            if layer.reference == "IndexToDirect", let idx = layer.indices {
                let k = clampIndex(elementIndex, max: idx.count)
                return Int(idx[k])
            }
            return elementIndex
        }()
        let k = clampIndex(directIndex, max: layer.direct.count)
        _ = controlPointCount
        return layer.direct[k]
    }

    // MARK: - Geometry helpers

    private static func isMeshGeometry(_ geo: FBXNode) -> Bool {
        // Common FBX: Geometry props = [id:int64, name:string, type:string("Mesh")]
        if geo.name != "Geometry" { return false }
        let props = geo.properties
        for p in props {
            if case .string(let s) = p, s == "Mesh" { return true }
        }
        return true // be permissive; some exporters omit the type string
    }

    private static func geometryId(_ geo: FBXNode) -> Int64 {
        for p in geo.properties {
            if case .int64(let v) = p { return v }
        }
        return 0
    }

    private static func geometryDisplayName(_ geo: FBXNode) -> String {
        // Prefer the first string property that is non-empty and not "Mesh".
        for p in geo.properties {
            if case .string(let s) = p, !s.isEmpty, s != "Mesh" { return sanitizeDisplayString(s) }
        }
        return "Geometry(\(geometryId(geo)))"
    }

    // MARK: - Property helpers

    private static func firstString(_ node: FBXNode) -> String? {
        for p in node.properties {
            if case .string(let s) = p { return s }
        }
        return nil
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

    private static func clampIndex(_ i: Int, max: Int) -> Int {
        if max <= 0 { return 0 }
        if i < 0 { return 0 }
        if i >= max { return max - 1 }
        return i
    }

    private static func sanitizeDisplayString(_ s: String) -> String {
        // FBX exporters may embed NUL/control bytes into the "name::type" string.
        // Keep this strictly for diagnostics/logging.
        let prefix = s.split(separator: "\0", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? s
        let filtered = prefix.unicodeScalars.filter { u in
            // Keep printable ASCII + common Unicode; drop C0 controls.
            if u.value < 0x20 { return u == "\n" || u == "\t" }
            return true
        }
        let cleaned = String(String.UnicodeScalarView(filtered))
        return cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

