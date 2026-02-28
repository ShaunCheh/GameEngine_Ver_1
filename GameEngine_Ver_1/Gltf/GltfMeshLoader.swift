import Foundation
import simd

/// Minimal glTF mesh loader for `.glb` (glTF binary).
///
/// Scope (current):
/// - Reads the default scene's node graph.
/// - Collects all `mesh.primitives` with `mode == TRIANGLES` (or missing mode).
/// - Merges them into a single triangle mesh.
/// - Applies each node's GLOBAL transform to vertex positions and normals.
/// - Ignores materials/textures/skin/morph targets/animations.
///
/// Output is engine-agnostic arrays (positions/normals/indices). `Renderer` converts them to its `VertexPCN`.
struct GltfMeshLoader {
    struct MeshData: Equatable {
        var positions: [SIMD3<Float>]
        var normals: [SIMD3<Float>]
        var indices: [UInt32]
    }

    /// Loads and merges all triangle primitives from a `.glb` resource in the main bundle.
    /// Uses the same bundle lookup strategy as `Renderer` (root + `GameEngine_Ver_1/` subdir fallback).
    static func loadMergedTriangleMeshFromGlb(resourceName: String) -> MeshData? {
        let url = Bundle.main.url(forResource: resourceName, withExtension: "glb")
            ?? Bundle.main.url(forResource: resourceName, withExtension: "glb", subdirectory: "GameEngine_Ver_1")

        guard let url else {
#if DEBUG
            print("[GltfMeshLoader] GLB resource not found in bundle: \(resourceName).glb")
#endif
            return nil
        }

        do {
            let data = try Data(contentsOf: url)
            return loadMergedTriangleMeshFromGlb(data: data, debugName: "\(resourceName).glb")
        } catch {
#if DEBUG
            print("[GltfMeshLoader] Failed to load mesh from \(resourceName).glb: \(error)")
#endif
            return nil
        }
    }

    /// Loads and merges all triangle primitives from a `.glb` binary blob.
    /// `debugName` is used only for concise debug logging.
    static func loadMergedTriangleMeshFromGlb(data: Data, debugName: String) -> MeshData? {
        do {
            let glb = try GlbParser.parse(data)
            guard let bin = glb.bin else {
#if DEBUG
                print("[GltfMeshLoader] GLB missing BIN chunk: \(debugName)")
#endif
                return nil
            }

            let root = try JSONDecoder().decode(GltfRoot.self, from: glb.json)
            guard let nodes = root.nodes, !nodes.isEmpty else { return nil }
            guard let meshes = root.meshes, !meshes.isEmpty else { return nil }
            guard let accessors = root.accessors, !accessors.isEmpty else { return nil }
            guard let bufferViews = root.bufferViews, !bufferViews.isEmpty else { return nil }

            // Build parent links from children lists (same technique as skeleton loader).
            var nodeParent = Array(repeating: -1, count: nodes.count)
            for (i, n) in nodes.enumerated() {
                if let children = n.children {
                    for c in children where c >= 0 && c < nodes.count {
                        nodeParent[c] = i
                    }
                }
            }

            // Local transforms.
            var local = Array(repeating: matrix_identity_float4x4, count: nodes.count)
            for (i, n) in nodes.enumerated() {
                local[i] = n.localMatrix
            }

            // Global transforms (memoized).
            var global = Array(repeating: matrix_identity_float4x4, count: nodes.count)
            var did = Array(repeating: false, count: nodes.count)

            func computeGlobal(_ idx: Int) -> simd_float4x4 {
                if did[idx] { return global[idx] }
                let p = nodeParent[idx]
                if p >= 0 {
                    global[idx] = computeGlobal(p) * local[idx]
                } else {
                    global[idx] = local[idx]
                }
                did[idx] = true
                return global[idx]
            }
            for i in 0..<nodes.count { _ = computeGlobal(i) }

            // Determine default scene roots.
            let sceneIndex = root.scene ?? 0
            let sceneRoots: [Int] = {
                if let scenes = root.scenes, sceneIndex >= 0, sceneIndex < scenes.count {
                    return scenes[sceneIndex].nodes ?? []
                }
                return []
            }()
            let roots = sceneRoots.isEmpty ? [0] : sceneRoots

            // Traverse default scene nodes (DFS), preserving order but avoiding duplicates.
            var visited = Array(repeating: false, count: nodes.count)
            var orderedNodes: [Int] = []
            orderedNodes.reserveCapacity(nodes.count)

            func dfs(_ idx: Int) {
                guard idx >= 0, idx < nodes.count else { return }
                if visited[idx] { return }
                visited[idx] = true
                orderedNodes.append(idx)
                if let children = nodes[idx].children {
                    for c in children {
                        dfs(c)
                    }
                }
            }
            for r in roots { dfs(r) }

            // Merge triangle primitives into a single mesh.
            var outPositions: [SIMD3<Float>] = []
            var outNormals: [SIMD3<Float>] = []
            var outIndices: [UInt32] = []

            outPositions.reserveCapacity(50_000)
            outNormals.reserveCapacity(50_000)
            outIndices.reserveCapacity(150_000)

            var mergedPrimitiveCount = 0
            var skippedPrimitiveCount = 0
            var missingPositionCount = 0
            var readPosFailCount = 0
            var readIndexFailCount = 0
            var nonTriangleModeCount = 0

            for nodeIdx in orderedNodes {
                guard let meshIndex = nodes[nodeIdx].mesh, meshIndex >= 0, meshIndex < meshes.count else { continue }
                let mesh = meshes[meshIndex]

                let g = global[nodeIdx]
                let m3 = simd_float3x3(columns: (
                    SIMD3<Float>(g.columns.0.x, g.columns.0.y, g.columns.0.z),
                    SIMD3<Float>(g.columns.1.x, g.columns.1.y, g.columns.1.z),
                    SIMD3<Float>(g.columns.2.x, g.columns.2.y, g.columns.2.z)
                ))
                let normalMatrix: simd_float3x3 = {
                    let inv = simd_inverse(m3)
                    // Guard against non-invertible transforms (rare but possible).
                    let ok = inv.columns.0.x.isFinite && inv.columns.1.y.isFinite && inv.columns.2.z.isFinite
                    return ok ? simd_transpose(inv) : matrix_identity_float3x3
                }()

                for prim in mesh.primitives {
                    let mode = prim.mode ?? 4 // TRIANGLES by default
                    guard mode == 4 else { nonTriangleModeCount += 1; skippedPrimitiveCount += 1; continue }
                    guard let posAccessorIndex = prim.attributes["POSITION"] else { missingPositionCount += 1; skippedPrimitiveCount += 1; continue }

                    guard let posLocal = readVec3FloatAccessor(posAccessorIndex,
                                                               accessors: accessors,
                                                               bufferViews: bufferViews,
                                                               bin: bin) else {
                        readPosFailCount += 1
                        skippedPrimitiveCount += 1
                        continue
                    }
                    let vcount = posLocal.count
                    if vcount == 0 { skippedPrimitiveCount += 1; continue }

                    let normalsLocal: [SIMD3<Float>]? = {
                        guard let nAcc = prim.attributes["NORMAL"] else { return nil }
                        return readVec3FloatAccessor(nAcc, accessors: accessors, bufferViews: bufferViews, bin: bin)
                    }()

                    let indicesLocal: [UInt32] = {
                        if let iAcc = prim.indices,
                           let idx = readIndexAccessor(iAcc, accessors: accessors, bufferViews: bufferViews, bin: bin) {
                            return idx
                        }
                        if prim.indices != nil { readIndexFailCount += 1 }
                        // No indices accessor: assume sequential triangles.
                        return Array(0..<UInt32(vcount))
                    }()

                    // Transform positions to model space.
                    var posModel: [SIMD3<Float>] = []
                    posModel.reserveCapacity(vcount)
                    for p in posLocal {
                        let hp = simd_mul(g, SIMD4<Float>(p.x, p.y, p.z, 1))
                        posModel.append(SIMD3<Float>(hp.x, hp.y, hp.z))
                    }

                    // Transform / generate normals in model space.
                    var nModel: [SIMD3<Float>] = []
                    if let normalsLocal, normalsLocal.count == vcount {
                        nModel.reserveCapacity(vcount)
                        for n in normalsLocal {
                            let nn = simd_mul(normalMatrix, n)
                            let len2 = simd_length_squared(nn)
                            nModel.append((len2 > 1e-12) ? (nn / sqrt(len2)) : SIMD3<Float>(0, 0, 1))
                        }
                    } else {
                        nModel = computeSmoothNormals(positions: posModel, indices: indicesLocal)
                    }

                    let base = UInt32(outPositions.count)
                    outPositions.append(contentsOf: posModel)
                    outNormals.append(contentsOf: nModel)
                    outIndices.append(contentsOf: indicesLocal.map { $0 + base })
                    mergedPrimitiveCount += 1
                }
            }

#if DEBUG
            // Print concise summary + key reasons for skipping when something goes wrong.
            // This is intentionally a single line so it's easy to copy/paste.
            var minV = SIMD3<Float>(repeating: .greatestFiniteMagnitude)
            var maxV = SIMD3<Float>(repeating: -.greatestFiniteMagnitude)
            if !outPositions.isEmpty {
                for p in outPositions {
                    minV = simd_min(minV, p)
                    maxV = simd_max(maxV, p)
                }
            }
            let ext = maxV - minV
            print("[GltfMeshLoader] \(debugName) roots=\(roots.count) nodesVisited=\(orderedNodes.count) mergedPrims=\(mergedPrimitiveCount) skippedPrims=\(skippedPrimitiveCount) nonTri=\(nonTriangleModeCount) missPOS=\(missingPositionCount) posFail=\(readPosFailCount) idxFail=\(readIndexFailCount) verts=\(outPositions.count) idx=\(outIndices.count) boundsMin=\(minV) boundsMax=\(maxV) extent=\(ext)")
#endif

            guard outPositions.count == outNormals.count, !outPositions.isEmpty, outIndices.count >= 3 else {
                return nil
            }
            return MeshData(positions: outPositions, normals: outNormals, indices: outIndices)
        } catch {
#if DEBUG
            print("[GltfMeshLoader] Failed to load mesh from \(debugName): \(error)")
#endif
            return nil
        }
    }

    // MARK: - Accessor reads

    private static func readVec3FloatAccessor(
        _ accessorIndex: Int,
        accessors: [GltfAccessor],
        bufferViews: [GltfBufferView],
        bin: Data
    ) -> [SIMD3<Float>]? {
        guard accessorIndex >= 0, accessorIndex < accessors.count else { return nil }
        let a = accessors[accessorIndex]
        guard a.componentType == 5126, a.type == "VEC3", a.count > 0 else { return nil } // FLOAT + VEC3
        guard let bvIndex = a.bufferView, bvIndex >= 0, bvIndex < bufferViews.count else { return nil }
        let bv = bufferViews[bvIndex]
        guard bv.buffer == 0 else { return nil } // GLB BIN is buffer 0

        let baseOff = (bv.byteOffset ?? 0) + (a.byteOffset ?? 0)
        let stride = bv.byteStride ?? 12
        let needed = baseOff + stride * (a.count - 1) + 12
        guard baseOff >= 0, needed <= bin.count else { return nil }

        var out: [SIMD3<Float>] = []
        out.reserveCapacity(a.count)
        for i in 0..<a.count {
            let o = baseOff + i * stride
            let x = readF32LE(bin, o + 0)
            let y = readF32LE(bin, o + 4)
            let z = readF32LE(bin, o + 8)
            out.append(SIMD3<Float>(x, y, z))
        }
        return out
    }

    private static func readIndexAccessor(
        _ accessorIndex: Int,
        accessors: [GltfAccessor],
        bufferViews: [GltfBufferView],
        bin: Data
    ) -> [UInt32]? {
        guard accessorIndex >= 0, accessorIndex < accessors.count else { return nil }
        let a = accessors[accessorIndex]
        guard a.type == "SCALAR", a.count > 0 else { return nil }
        guard let bvIndex = a.bufferView, bvIndex >= 0, bvIndex < bufferViews.count else { return nil }
        let bv = bufferViews[bvIndex]
        guard bv.buffer == 0 else { return nil }

        let elementSize: Int = {
            switch a.componentType {
            case 5121: return 1 // UNSIGNED_BYTE
            case 5123: return 2 // UNSIGNED_SHORT
            case 5125: return 4 // UNSIGNED_INT
            default: return 0
            }
        }()
        guard elementSize > 0 else { return nil }

        let baseOff = (bv.byteOffset ?? 0) + (a.byteOffset ?? 0)
        let stride = bv.byteStride ?? elementSize
        let needed = baseOff + stride * (a.count - 1) + elementSize
        guard baseOff >= 0, needed <= bin.count else { return nil }

        var out: [UInt32] = []
        out.reserveCapacity(a.count)

        for i in 0..<a.count {
            let o = baseOff + i * stride
            switch a.componentType {
            case 5121:
                out.append(UInt32(bin[o]))
            case 5123:
                let u = readU16LE(bin, o)
                out.append(UInt32(u))
            case 5125:
                let u = readU32LE(bin, o)
                out.append(u)
            default:
                return nil
            }
        }
        return out
    }

    // MARK: - Normal generation

    private static func computeSmoothNormals(positions: [SIMD3<Float>], indices: [UInt32]) -> [SIMD3<Float>] {
        var sums = Array(repeating: SIMD3<Float>(0, 0, 0), count: positions.count)
        let triCount = indices.count / 3
        if triCount == 0 {
            return Array(repeating: SIMD3<Float>(0, 0, 1), count: positions.count)
        }

        for t in 0..<triCount {
            let i0 = Int(indices[t * 3 + 0])
            let i1 = Int(indices[t * 3 + 1])
            let i2 = Int(indices[t * 3 + 2])
            if i0 < 0 || i0 >= positions.count || i1 < 0 || i1 >= positions.count || i2 < 0 || i2 >= positions.count {
                continue
            }
            let p0 = positions[i0]
            let p1 = positions[i1]
            let p2 = positions[i2]
            let fn = simd_cross(p1 - p0, p2 - p0) // area-weighted
            if simd_length_squared(fn) < 1e-16 { continue }
            sums[i0] += fn
            sums[i1] += fn
            sums[i2] += fn
        }

        for i in sums.indices {
            let n = sums[i]
            let len2 = simd_length_squared(n)
            sums[i] = (len2 > 1e-12) ? (n / sqrt(len2)) : SIMD3<Float>(0, 0, 1)
        }
        return sums
    }

    // MARK: - Little-endian reads (unaligned-safe)

    @inline(__always)
    private static func readU16LE(_ data: Data, _ offset: Int) -> UInt16 {
        let b0 = UInt16(data[offset + 0])
        let b1 = UInt16(data[offset + 1]) << 8
        return b0 | b1
    }

    @inline(__always)
    private static func readU32LE(_ data: Data, _ offset: Int) -> UInt32 {
        let b0 = UInt32(data[offset + 0])
        let b1 = UInt32(data[offset + 1]) << 8
        let b2 = UInt32(data[offset + 2]) << 16
        let b3 = UInt32(data[offset + 3]) << 24
        return b0 | b1 | b2 | b3
    }

    @inline(__always)
    private static func readF32LE(_ data: Data, _ offset: Int) -> Float {
        let raw = readU32LE(data, offset)
        return Float(bitPattern: raw)
    }
}

// MARK: - Minimal glTF JSON (Codable) for mesh loading

private struct GltfRoot: Decodable {
    var scene: Int?
    var scenes: [GltfScene]?
    var nodes: [GltfNode]?
    var meshes: [GltfMesh]?
    var accessors: [GltfAccessor]?
    var bufferViews: [GltfBufferView]?
    var buffers: [GltfBuffer]?
}

private struct GltfScene: Decodable {
    var nodes: [Int]?
}

private struct GltfMesh: Decodable {
    var primitives: [GltfPrimitive]
}

private struct GltfPrimitive: Decodable {
    var attributes: [String: Int]
    var indices: Int?
    var mode: Int?
}

private struct GltfAccessor: Decodable {
    var bufferView: Int?
    var byteOffset: Int?
    var componentType: Int
    var count: Int
    var type: String
    var normalized: Bool?
}

private struct GltfBufferView: Decodable {
    var buffer: Int
    var byteOffset: Int?
    var byteLength: Int
    var byteStride: Int?
}

private struct GltfBuffer: Decodable {
    var byteLength: Int
    var uri: String?
}

private struct GltfNode: Decodable {
    var children: [Int]?
    var mesh: Int?

    // Either a full matrix or TRS.
    var matrix: [Float]?
    var translation: [Float]?
    var rotation: [Float]?
    var scale: [Float]?

    var localMatrix: simd_float4x4 {
        if let m = matrix, m.count == 16 {
            return simd_float4x4(
                SIMD4<Float>(m[0], m[1], m[2], m[3]),
                SIMD4<Float>(m[4], m[5], m[6], m[7]),
                SIMD4<Float>(m[8], m[9], m[10], m[11]),
                SIMD4<Float>(m[12], m[13], m[14], m[15])
            )
        }

        let tArr = translation ?? [0, 0, 0]
        let rArr = rotation ?? [0, 0, 0, 1] // x,y,z,w
        let sArr = scale ?? [1, 1, 1]

        let t = SIMD3<Float>(
            (tArr.count > 0) ? tArr[0] : 0,
            (tArr.count > 1) ? tArr[1] : 0,
            (tArr.count > 2) ? tArr[2] : 0
        )

        let q = simd_normalize(simd_quatf(
            ix: (rArr.count > 0) ? rArr[0] : 0,
            iy: (rArr.count > 1) ? rArr[1] : 0,
            iz: (rArr.count > 2) ? rArr[2] : 0,
            r:  (rArr.count > 3) ? rArr[3] : 1
        ))

        let s = SIMD3<Float>(
            (sArr.count > 0) ? sArr[0] : 1,
            (sArr.count > 1) ? sArr[1] : 1,
            (sArr.count > 2) ? sArr[2] : 1
        )

        // Build local = T * R * S.
        let r3 = simd_float3x3(q)
        var m = matrix_identity_float4x4
        m.columns.0 = SIMD4<Float>(r3.columns.0.x * s.x, r3.columns.0.y * s.x, r3.columns.0.z * s.x, 0)
        m.columns.1 = SIMD4<Float>(r3.columns.1.x * s.y, r3.columns.1.y * s.y, r3.columns.1.z * s.y, 0)
        m.columns.2 = SIMD4<Float>(r3.columns.2.x * s.z, r3.columns.2.y * s.z, r3.columns.2.z * s.z, 0)
        m.columns.3 = SIMD4<Float>(t.x, t.y, t.z, 1)
        return m
    }
}

