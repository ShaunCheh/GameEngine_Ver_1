import Foundation
import simd

/// Minimal glTF skinned mesh loader for `.glb` (Phase 0 skinning pipeline).
///
/// Scope:
/// - Reads merged triangle primitives similar to `GltfMeshLoader`, but ALSO reads:
///   - `JOINTS_0` (U8/U16)
///   - `WEIGHTS_0` (FLOAT or normalized U8/U16)
/// - Applies each node's GLOBAL transform to vertex positions and normals (baked to model space),
///   matching the current renderer's non-skinned `.glb` mesh path.
///
/// Notes:
/// - Materials/textures are ignored.
/// - Animations are ignored.
struct GltfSkinnedMeshLoader {
    struct SkinnedMeshData: Equatable {
        var positions: [SIMD3<Float>]
        var normals: [SIMD3<Float>]
        var joints0: [SIMD4<UInt8>]
        var weights0: [SIMD4<Float>]
        var indices: [UInt32]
    }

    static func loadMergedSkinnedTriangleMeshFromGlb(resourceName: String) -> SkinnedMeshData? {
        let url = Bundle.main.url(forResource: resourceName, withExtension: "glb")
            ?? Bundle.main.url(forResource: resourceName, withExtension: "glb", subdirectory: "GameEngine_Ver_1")

        guard let url else {
#if DEBUG
            print("[GltfSkinnedMeshLoader] GLB resource not found in bundle: \(resourceName).glb")
#endif
            return nil
        }

        do {
            let data = try Data(contentsOf: url)
            return loadMergedSkinnedTriangleMeshFromGlb(data: data, debugName: "\(resourceName).glb")
        } catch {
#if DEBUG
            print("[GltfSkinnedMeshLoader] Failed to load skinned mesh from \(resourceName).glb: \(error)")
#endif
            return nil
        }
    }

    /// Loads and merges all skinned triangle primitives from a `.glb` binary blob.
    /// `debugName` is used only for concise debug logging.
    static func loadMergedSkinnedTriangleMeshFromGlb(data: Data, debugName: String) -> SkinnedMeshData? {
        do {
            let glb = try GlbParser.parse(data)
            guard let bin = glb.bin else {
#if DEBUG
                print("[GltfSkinnedMeshLoader] GLB missing BIN chunk: \(debugName)")
#endif
                return nil
            }

            let root = try JSONDecoder().decode(GltfRoot.self, from: glb.json)
            guard let nodes = root.nodes, !nodes.isEmpty else { return nil }
            guard let meshes = root.meshes, !meshes.isEmpty else { return nil }
            guard let accessors = root.accessors, !accessors.isEmpty else { return nil }
            guard let bufferViews = root.bufferViews, !bufferViews.isEmpty else { return nil }

            // Parent links from children lists.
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
                    for c in children { dfs(c) }
                }
            }
            for r in roots { dfs(r) }

            // Merge skinned triangle primitives into a single mesh.
            var outPositions: [SIMD3<Float>] = []
            var outNormals: [SIMD3<Float>] = []
            var outJoints0: [SIMD4<UInt8>] = []
            var outWeights0: [SIMD4<Float>] = []
            var outIndices: [UInt32] = []

            outPositions.reserveCapacity(50_000)
            outNormals.reserveCapacity(50_000)
            outJoints0.reserveCapacity(50_000)
            outWeights0.reserveCapacity(50_000)
            outIndices.reserveCapacity(150_000)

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
                    let ok = inv.columns.0.x.isFinite && inv.columns.1.y.isFinite && inv.columns.2.z.isFinite
                    return ok ? simd_transpose(inv) : matrix_identity_float3x3
                }()

                for prim in mesh.primitives {
                    let mode = prim.mode ?? 4 // TRIANGLES by default
                    guard mode == 4 else { continue }
                    guard let posAccessorIndex = prim.attributes["POSITION"] else { continue }
                    guard let normAccessorIndex = prim.attributes["NORMAL"] else { continue }
                    guard let jAccessorIndex = prim.attributes["JOINTS_0"] else { continue }
                    guard let wAccessorIndex = prim.attributes["WEIGHTS_0"] else { continue }

                    guard let posLocal = readVec3FloatAccessor(posAccessorIndex,
                                                               accessors: accessors,
                                                               bufferViews: bufferViews,
                                                               bin: bin) else { continue }
                    guard let normLocal = readVec3FloatAccessor(normAccessorIndex,
                                                                accessors: accessors,
                                                                bufferViews: bufferViews,
                                                                bin: bin) else { continue }
                    guard posLocal.count == normLocal.count, !posLocal.isEmpty else { continue }

                    guard let joints0 = readVec4JointAccessorToU8(jAccessorIndex,
                                                                  accessors: accessors,
                                                                  bufferViews: bufferViews,
                                                                  bin: bin) else { continue }
                    guard let weights0 = readVec4WeightAccessorToFloat(wAccessorIndex,
                                                                       accessors: accessors,
                                                                       bufferViews: bufferViews,
                                                                       bin: bin) else { continue }
                    guard joints0.count == posLocal.count, weights0.count == posLocal.count else { continue }

                    let indicesLocal: [UInt32] = {
                        if let iAcc = prim.indices,
                           let idx = readIndexAccessor(iAcc, accessors: accessors, bufferViews: bufferViews, bin: bin) {
                            return idx
                        }
                        // No indices accessor: assume sequential triangles.
                        return Array(0..<UInt32(posLocal.count))
                    }()

                    let base = UInt32(outPositions.count)

                    // Transform positions + normals into model space.
                    for i in 0..<posLocal.count {
                        let p = posLocal[i]
                        let hp = simd_mul(g, SIMD4<Float>(p.x, p.y, p.z, 1))
                        outPositions.append(SIMD3<Float>(hp.x, hp.y, hp.z))

                        let n = simd_mul(normalMatrix, normLocal[i])
                        let len2 = simd_length_squared(n)
                        outNormals.append((len2 > 1e-12) ? (n / sqrt(len2)) : SIMD3<Float>(0, 0, 1))

                        outJoints0.append(joints0[i])
                        outWeights0.append(weights0[i])
                    }

                    outIndices.append(contentsOf: indicesLocal.map { $0 + base })
                }
            }

            guard outPositions.count == outNormals.count,
                  outPositions.count == outJoints0.count,
                  outPositions.count == outWeights0.count,
                  !outPositions.isEmpty,
                  outIndices.count >= 3 else { return nil }

            return SkinnedMeshData(positions: outPositions,
                                   normals: outNormals,
                                   joints0: outJoints0,
                                   weights0: outWeights0,
                                   indices: outIndices)
        } catch {
#if DEBUG
            print("[GltfSkinnedMeshLoader] Failed to load skinned mesh from \(debugName): \(error)")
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
        guard accessorIndex >= 0 && accessorIndex < accessors.count else { return nil }
        let a = accessors[accessorIndex]
        guard a.componentType == 5126, a.type == "VEC3", a.count > 0 else { return nil } // FLOAT + VEC3
        guard let bvIndex = a.bufferView, bvIndex >= 0, bvIndex < bufferViews.count else { return nil }
        let bv = bufferViews[bvIndex]
        guard bv.buffer == 0 else { return nil }

        let baseOff = (bv.byteOffset ?? 0) + (a.byteOffset ?? 0)
        let stride = bv.byteStride ?? 12
        let needed = baseOff + stride * (a.count - 1) + 12
        guard baseOff >= 0, needed <= bin.count else { return nil }

        var out: [SIMD3<Float>] = []
        out.reserveCapacity(a.count)
        for i in 0..<a.count {
            let o = baseOff + i * stride
            out.append(SIMD3<Float>(readF32LE(bin, o + 0),
                                    readF32LE(bin, o + 4),
                                    readF32LE(bin, o + 8)))
        }
        return out
    }

    private static func readVec4JointAccessorToU8(
        _ accessorIndex: Int,
        accessors: [GltfAccessor],
        bufferViews: [GltfBufferView],
        bin: Data
    ) -> [SIMD4<UInt8>]? {
        guard accessorIndex >= 0 && accessorIndex < accessors.count else { return nil }
        let a = accessors[accessorIndex]
        guard a.type == "VEC4", a.count > 0 else { return nil }
        guard let bvIndex = a.bufferView, bvIndex >= 0, bvIndex < bufferViews.count else { return nil }
        let bv = bufferViews[bvIndex]
        guard bv.buffer == 0 else { return nil }

        let baseOff = (bv.byteOffset ?? 0) + (a.byteOffset ?? 0)
        let stride: Int
        let elemBytes: Int
        switch a.componentType {
        case 5121: // UNSIGNED_BYTE
            elemBytes = 4
            stride = bv.byteStride ?? elemBytes
        case 5123: // UNSIGNED_SHORT
            elemBytes = 8
            stride = bv.byteStride ?? elemBytes
        default:
            return nil
        }
        let needed = baseOff + stride * (a.count - 1) + elemBytes
        guard baseOff >= 0, needed <= bin.count else { return nil }

        var out: [SIMD4<UInt8>] = []
        out.reserveCapacity(a.count)
        for i in 0..<a.count {
            let o = baseOff + i * stride
            if a.componentType == 5121 {
                let b0 = bin[o + 0]
                let b1 = bin[o + 1]
                let b2 = bin[o + 2]
                let b3 = bin[o + 3]
                out.append(SIMD4<UInt8>(b0, b1, b2, b3))
            } else {
                let j0 = readU16LE(bin, o + 0)
                let j1 = readU16LE(bin, o + 2)
                let j2 = readU16LE(bin, o + 4)
                let j3 = readU16LE(bin, o + 6)
                // Clamp to U8 range (Phase 0 joint palette is 256).
                out.append(SIMD4<UInt8>(UInt8(min(255, Int(j0))),
                                        UInt8(min(255, Int(j1))),
                                        UInt8(min(255, Int(j2))),
                                        UInt8(min(255, Int(j3)))))
            }
        }
        return out
    }

    private static func readVec4WeightAccessorToFloat(
        _ accessorIndex: Int,
        accessors: [GltfAccessor],
        bufferViews: [GltfBufferView],
        bin: Data
    ) -> [SIMD4<Float>]? {
        guard accessorIndex >= 0 && accessorIndex < accessors.count else { return nil }
        let a = accessors[accessorIndex]
        guard a.type == "VEC4", a.count > 0 else { return nil }
        guard let bvIndex = a.bufferView, bvIndex >= 0, bvIndex < bufferViews.count else { return nil }
        let bv = bufferViews[bvIndex]
        guard bv.buffer == 0 else { return nil }

        let baseOff = (bv.byteOffset ?? 0) + (a.byteOffset ?? 0)
        let stride: Int
        let elemBytes: Int
        switch a.componentType {
        case 5126: // FLOAT
            elemBytes = 16
            stride = bv.byteStride ?? elemBytes
        case 5121: // UNSIGNED_BYTE (normalized)
            elemBytes = 4
            stride = bv.byteStride ?? elemBytes
        case 5123: // UNSIGNED_SHORT (normalized)
            elemBytes = 8
            stride = bv.byteStride ?? elemBytes
        default:
            return nil
        }
        let needed = baseOff + stride * (a.count - 1) + elemBytes
        guard baseOff >= 0, needed <= bin.count else { return nil }

        var out: [SIMD4<Float>] = []
        out.reserveCapacity(a.count)
        for i in 0..<a.count {
            let o = baseOff + i * stride
            switch a.componentType {
            case 5126:
                out.append(SIMD4<Float>(readF32LE(bin, o + 0),
                                        readF32LE(bin, o + 4),
                                        readF32LE(bin, o + 8),
                                        readF32LE(bin, o + 12)))
            case 5121:
                let f = 1.0 / 255.0 as Float
                out.append(SIMD4<Float>(Float(bin[o + 0]) * f,
                                        Float(bin[o + 1]) * f,
                                        Float(bin[o + 2]) * f,
                                        Float(bin[o + 3]) * f))
            case 5123:
                let f = 1.0 / 65535.0 as Float
                out.append(SIMD4<Float>(Float(readU16LE(bin, o + 0)) * f,
                                        Float(readU16LE(bin, o + 2)) * f,
                                        Float(readU16LE(bin, o + 4)) * f,
                                        Float(readU16LE(bin, o + 6)) * f))
            default:
                return nil
            }
        }
        return out
    }

    private static func readIndexAccessor(
        _ accessorIndex: Int,
        accessors: [GltfAccessor],
        bufferViews: [GltfBufferView],
        bin: Data
    ) -> [UInt32]? {
        guard accessorIndex >= 0 && accessorIndex < accessors.count else { return nil }
        let a = accessors[accessorIndex]
        guard a.type == "SCALAR", a.count > 0 else { return nil }
        guard let bvIndex = a.bufferView, bvIndex >= 0, bvIndex < bufferViews.count else { return nil }
        let bv = bufferViews[bvIndex]
        guard bv.buffer == 0 else { return nil }

        let baseOff = (bv.byteOffset ?? 0) + (a.byteOffset ?? 0)
        let stride: Int
        switch a.componentType {
        case 5121: stride = bv.byteStride ?? 1  // U8
        case 5123: stride = bv.byteStride ?? 2  // U16
        case 5125: stride = bv.byteStride ?? 4  // U32
        default: return nil
        }
        let elemBytes = stride
        let needed = baseOff + stride * (a.count - 1) + elemBytes
        guard baseOff >= 0, needed <= bin.count else { return nil }

        var out: [UInt32] = []
        out.reserveCapacity(a.count)
        for i in 0..<a.count {
            let o = baseOff + i * stride
            switch a.componentType {
            case 5121:
                out.append(UInt32(bin[o]))
            case 5123:
                out.append(UInt32(readU16LE(bin, o)))
            case 5125:
                out.append(readU32LE(bin, o))
            default:
                return nil
            }
        }
        return out
    }

    @inline(__always)
    private static func readU16LE(_ data: Data, _ offset: Int) -> UInt16 {
        let v: UInt16 = data.withUnsafeBytes { raw in
            raw.load(fromByteOffset: offset, as: UInt16.self)
        }
        return UInt16(littleEndian: v)
    }

    @inline(__always)
    private static func readU32LE(_ data: Data, _ offset: Int) -> UInt32 {
        let v: UInt32 = data.withUnsafeBytes { raw in
            raw.load(fromByteOffset: offset, as: UInt32.self)
        }
        return UInt32(littleEndian: v)
    }

    @inline(__always)
    private static func readF32LE(_ data: Data, _ offset: Int) -> Float {
        let v: UInt32 = data.withUnsafeBytes { raw in
            raw.load(fromByteOffset: offset, as: UInt32.self)
        }
        return Float(bitPattern: UInt32(littleEndian: v))
    }
}

// MARK: - Minimal glTF JSON (Codable)

private struct GltfRoot: Decodable {
    var scene: Int?
    var scenes: [GltfScene]?
    var nodes: [GltfNode]?
    var meshes: [GltfMesh]?
    var accessors: [GltfAccessor]?
    var bufferViews: [GltfBufferView]?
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

private struct GltfBufferView: Decodable {
    var buffer: Int
    var byteOffset: Int?
    var byteLength: Int
    var byteStride: Int?
}

private struct GltfAccessor: Decodable {
    var bufferView: Int?
    var byteOffset: Int?
    var componentType: Int
    var count: Int
    var type: String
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

        // local = T * R * S.
        let r3 = simd_float3x3(q)
        var m = matrix_identity_float4x4
        m.columns.0 = SIMD4<Float>(r3.columns.0.x * s.x, r3.columns.0.y * s.x, r3.columns.0.z * s.x, 0)
        m.columns.1 = SIMD4<Float>(r3.columns.1.x * s.y, r3.columns.1.y * s.y, r3.columns.1.z * s.y, 0)
        m.columns.2 = SIMD4<Float>(r3.columns.2.x * s.z, r3.columns.2.y * s.z, r3.columns.2.z * s.z, 0)
        m.columns.3 = SIMD4<Float>(t.x, t.y, t.z, 1)
        return m
    }
}

