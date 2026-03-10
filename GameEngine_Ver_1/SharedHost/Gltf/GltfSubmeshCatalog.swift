import Foundation
import simd

struct GltfRigidPrimitiveData: Equatable {
    var positions: [SIMD3<Float>]
    var normals: [SIMD3<Float>]
    var indices: [UInt32]
}

struct GltfSkinnedPrimitiveData: Equatable {
    var positions: [SIMD3<Float>]
    var normals: [SIMD3<Float>]
    var joints0: [SIMD4<UInt8>]
    var weights0: [SIMD4<Float>]
    var indices: [UInt32]
}

/// Shared glTF scene/mesh catalog used by GLB rigid/skinned mesh extractors.
///
/// Phase 1 goals:
/// - centralize default-scene traversal
/// - freeze stable submesh identity (`RenderGlbSubmeshKey`)
/// - decode one primitive at a time instead of forcing all callers through merged loaders
struct GltfSubmeshCatalog {
    struct Entry: Equatable {
        var key: RenderGlbSubmeshKey
        var nodeName: String
        var meshName: String
        var displayName: String
        var nodeIndex: Int
        var meshIndex: Int
        var primitiveIndex: Int
        var modelGlobal: simd_float4x4
        var positionAccessorIndex: Int
        var normalAccessorIndex: Int?
        var joints0AccessorIndex: Int?
        var weights0AccessorIndex: Int?
        var indicesAccessorIndex: Int?
        var vertexCount: Int
        var indexCount: Int

        var triangleCount: Int { indexCount / 3 }
        var meshResource: RenderMeshResource { .glbSubmesh(key) }
    }

    let assetName: String
    let debugName: String
    let rootCount: Int
    let visitedNodeCount: Int
    let entries: [Entry]

    private let bin: Data
    private let accessors: [GltfAccessor]
    private let bufferViews: [GltfBufferView]

    static func load(resourceName: String) -> GltfSubmeshCatalog? {
        let url = Bundle.main.url(forResource: resourceName, withExtension: "glb")
            ?? Bundle.main.url(forResource: resourceName, withExtension: "glb", subdirectory: "GameEngine_Ver_1")

        guard let url else {
#if DEBUG
            print("[GltfSubmeshCatalog] GLB resource not found in bundle: \(resourceName).glb")
#endif
            return nil
        }

        do {
            let data = try Data(contentsOf: url)
            let glb = try GlbParser.parse(data)
            return load(glb: glb, assetName: resourceName, debugName: "\(resourceName).glb")
        } catch {
#if DEBUG
            print("[GltfSubmeshCatalog] Failed to load catalog from \(resourceName).glb: \(error)")
#endif
            return nil
        }
    }

    static func load(glb: GlbParser.Glb, assetName: String, debugName: String) -> GltfSubmeshCatalog? {
        do {
            guard let bin = glb.bin else {
#if DEBUG
                print("[GltfSubmeshCatalog] GLB missing BIN chunk: \(debugName)")
#endif
                return nil
            }

            let root = try JSONDecoder().decode(GltfRoot.self, from: glb.json)
            guard let nodes = root.nodes, !nodes.isEmpty else { return nil }
            guard let meshes = root.meshes, !meshes.isEmpty else { return nil }
            guard let accessors = root.accessors, !accessors.isEmpty else { return nil }
            guard let bufferViews = root.bufferViews, !bufferViews.isEmpty else { return nil }

            var nodeParent = Array(repeating: -1, count: nodes.count)
            for (i, n) in nodes.enumerated() {
                if let children = n.children {
                    for c in children where c >= 0 && c < nodes.count {
                        nodeParent[c] = i
                    }
                }
            }

            var local = Array(repeating: matrix_identity_float4x4, count: nodes.count)
            for (i, n) in nodes.enumerated() {
                local[i] = n.localMatrix
            }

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

            let sceneIndex = root.scene ?? 0
            let sceneRoots: [Int] = {
                if let scenes = root.scenes,
                   sceneIndex >= 0,
                   sceneIndex < scenes.count {
                    return scenes[sceneIndex].nodes ?? []
                }
                return []
            }()
            let parentlessRoots = nodes.indices.filter { nodeParent[$0] < 0 }
            let roots = sceneRoots.isEmpty
                ? (parentlessRoots.isEmpty ? [0] : parentlessRoots)
                : sceneRoots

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

            var entries: [Entry] = []
            entries.reserveCapacity(orderedNodes.count)

            for nodeIdx in orderedNodes {
                guard let meshIndex = nodes[nodeIdx].mesh,
                      meshIndex >= 0,
                      meshIndex < meshes.count else { continue }
                let mesh = meshes[meshIndex]
                let nodeName = nodes[nodeIdx].name ?? "node\(nodeIdx)"
                let meshName = mesh.name ?? "mesh\(meshIndex)"

                for primitiveIndex in mesh.primitives.indices {
                    let primitive = mesh.primitives[primitiveIndex]
                    let mode = primitive.mode ?? 4
                    guard mode == 4 else { continue }
                    guard let positionAccessorIndex = primitive.attributes["POSITION"],
                          positionAccessorIndex >= 0,
                          positionAccessorIndex < accessors.count else { continue }
                    let vertexCount = accessors[positionAccessorIndex].count
                    guard vertexCount > 0 else { continue }

                    let indexCount: Int = {
                        if let indexAccessorIndex = primitive.indices,
                           indexAccessorIndex >= 0,
                           indexAccessorIndex < accessors.count {
                            return accessors[indexAccessorIndex].count
                        }
                        return vertexCount
                    }()
                    guard indexCount >= 3 else { continue }

                    let displayName = (nodeName == meshName)
                        ? "\(meshName) / prim\(primitiveIndex)"
                        : "\(nodeName) / \(meshName) / prim\(primitiveIndex)"

                    entries.append(Entry(
                        key: RenderGlbSubmeshKey(
                            assetName: assetName,
                            nodeIndex: nodeIdx,
                            meshIndex: meshIndex,
                            primitiveIndex: primitiveIndex
                        ),
                        nodeName: nodeName,
                        meshName: meshName,
                        displayName: displayName,
                        nodeIndex: nodeIdx,
                        meshIndex: meshIndex,
                        primitiveIndex: primitiveIndex,
                        modelGlobal: global[nodeIdx],
                        positionAccessorIndex: positionAccessorIndex,
                        normalAccessorIndex: primitive.attributes["NORMAL"],
                        joints0AccessorIndex: primitive.attributes["JOINTS_0"],
                        weights0AccessorIndex: primitive.attributes["WEIGHTS_0"],
                        indicesAccessorIndex: primitive.indices,
                        vertexCount: vertexCount,
                        indexCount: indexCount
                    ))
                }
            }

#if DEBUG
            print("[GltfSubmeshCatalog] \(debugName) roots=\(roots.count) nodesVisited=\(orderedNodes.count) triangleEntries=\(entries.count)")
#endif

            return GltfSubmeshCatalog(
                assetName: assetName,
                debugName: debugName,
                rootCount: roots.count,
                visitedNodeCount: orderedNodes.count,
                entries: entries,
                bin: bin,
                accessors: accessors,
                bufferViews: bufferViews
            )
        } catch {
#if DEBUG
            print("[GltfSubmeshCatalog] Failed to decode catalog from \(debugName): \(error)")
#endif
            return nil
        }
    }

    func entry(for key: RenderGlbSubmeshKey) -> Entry? {
        entries.first { $0.key == key }
    }

    func rigidPrimitiveData(for key: RenderGlbSubmeshKey) -> GltfRigidPrimitiveData? {
        guard let entry = entry(for: key) else { return nil }
        return rigidPrimitiveData(for: entry)
    }

    func rigidPrimitiveData(for entry: Entry) -> GltfRigidPrimitiveData? {
        guard let positions = readVec3FloatAccessor(entry.positionAccessorIndex) else { return nil }
        let indices: [UInt32] = {
            if let indexAccessorIndex = entry.indicesAccessorIndex,
               let loaded = readIndexAccessor(indexAccessorIndex) {
                return loaded
            }
            return Array(0..<UInt32(positions.count))
        }()
        guard indices.count >= 3 else { return nil }

        let normals: [SIMD3<Float>] = {
            if let normalAccessorIndex = entry.normalAccessorIndex,
               let loaded = readVec3FloatAccessor(normalAccessorIndex),
               loaded.count == positions.count {
                return loaded
            }
            return computeSmoothNormals(positions: positions, indices: indices)
        }()
        guard positions.count == normals.count else { return nil }

        return GltfRigidPrimitiveData(
            positions: positions,
            normals: normals,
            indices: indices
        )
    }

    func skinnedPrimitiveData(for key: RenderGlbSubmeshKey) -> GltfSkinnedPrimitiveData? {
        guard let entry = entry(for: key) else { return nil }
        return skinnedPrimitiveData(for: entry)
    }

    func skinnedPrimitiveData(for entry: Entry) -> GltfSkinnedPrimitiveData? {
        guard let positions = readVec3FloatAccessor(entry.positionAccessorIndex) else { return nil }
        guard let jointsAccessorIndex = entry.joints0AccessorIndex,
              let weightsAccessorIndex = entry.weights0AccessorIndex else { return nil }
        guard let joints0 = readVec4JointAccessorToU8(jointsAccessorIndex),
              let weights0 = readVec4WeightAccessorToFloat(weightsAccessorIndex) else { return nil }
        guard joints0.count == positions.count,
              weights0.count == positions.count else { return nil }

        let indices: [UInt32] = {
            if let indexAccessorIndex = entry.indicesAccessorIndex,
               let loaded = readIndexAccessor(indexAccessorIndex) {
                return loaded
            }
            return Array(0..<UInt32(positions.count))
        }()
        guard indices.count >= 3 else { return nil }

        let normals: [SIMD3<Float>] = {
            if let normalAccessorIndex = entry.normalAccessorIndex,
               let loaded = readVec3FloatAccessor(normalAccessorIndex),
               loaded.count == positions.count {
                return loaded
            }
            return computeSmoothNormals(positions: positions, indices: indices)
        }()
        guard positions.count == normals.count else { return nil }

        return GltfSkinnedPrimitiveData(
            positions: positions,
            normals: normals,
            joints0: joints0,
            weights0: weights0,
            indices: indices
        )
    }

    static func bakeRigidDataToModelSpace(
        _ data: GltfRigidPrimitiveData,
        modelGlobal: simd_float4x4
    ) -> GltfRigidPrimitiveData {
        let normalMatrix = modelNormalMatrix(modelGlobal)
        let positions = data.positions.map { p -> SIMD3<Float> in
            let hp = simd_mul(modelGlobal, SIMD4<Float>(p.x, p.y, p.z, 1))
            return SIMD3<Float>(hp.x, hp.y, hp.z)
        }
        let normals = data.normals.map { normalizeNormal(simd_mul(normalMatrix, $0)) }
        return GltfRigidPrimitiveData(
            positions: positions,
            normals: normals,
            indices: data.indices
        )
    }

    static func bakeSkinnedDataToModelSpace(
        _ data: GltfSkinnedPrimitiveData,
        modelGlobal: simd_float4x4
    ) -> GltfSkinnedPrimitiveData {
        let normalMatrix = modelNormalMatrix(modelGlobal)
        let positions = data.positions.map { p -> SIMD3<Float> in
            let hp = simd_mul(modelGlobal, SIMD4<Float>(p.x, p.y, p.z, 1))
            return SIMD3<Float>(hp.x, hp.y, hp.z)
        }
        let normals = data.normals.map { normalizeNormal(simd_mul(normalMatrix, $0)) }
        return GltfSkinnedPrimitiveData(
            positions: positions,
            normals: normals,
            joints0: data.joints0,
            weights0: data.weights0,
            indices: data.indices
        )
    }

    private func readVec3FloatAccessor(_ accessorIndex: Int) -> [SIMD3<Float>]? {
        guard accessorIndex >= 0, accessorIndex < accessors.count else { return nil }
        let accessor = accessors[accessorIndex]
        guard accessor.componentType == 5126,
              accessor.type == "VEC3",
              accessor.count > 0 else { return nil }
        guard let bufferViewIndex = accessor.bufferView,
              bufferViewIndex >= 0,
              bufferViewIndex < bufferViews.count else { return nil }
        let bufferView = bufferViews[bufferViewIndex]
        guard bufferView.buffer == 0 else { return nil }

        let baseOffset = (bufferView.byteOffset ?? 0) + (accessor.byteOffset ?? 0)
        let stride = bufferView.byteStride ?? 12
        let needed = baseOffset + stride * (accessor.count - 1) + 12
        guard baseOffset >= 0, needed <= bin.count else { return nil }

        var out: [SIMD3<Float>] = []
        out.reserveCapacity(accessor.count)
        for i in 0..<accessor.count {
            let o = baseOffset + i * stride
            out.append(SIMD3<Float>(
                readF32LE(bin, o + 0),
                readF32LE(bin, o + 4),
                readF32LE(bin, o + 8)
            ))
        }
        return out
    }

    private func readVec4JointAccessorToU8(_ accessorIndex: Int) -> [SIMD4<UInt8>]? {
        guard accessorIndex >= 0, accessorIndex < accessors.count else { return nil }
        let accessor = accessors[accessorIndex]
        guard accessor.type == "VEC4", accessor.count > 0 else { return nil }
        guard let bufferViewIndex = accessor.bufferView,
              bufferViewIndex >= 0,
              bufferViewIndex < bufferViews.count else { return nil }
        let bufferView = bufferViews[bufferViewIndex]
        guard bufferView.buffer == 0 else { return nil }

        let baseOffset = (bufferView.byteOffset ?? 0) + (accessor.byteOffset ?? 0)
        let stride: Int
        let elementBytes: Int
        switch accessor.componentType {
        case 5121:
            elementBytes = 4
            stride = bufferView.byteStride ?? elementBytes
        case 5123:
            elementBytes = 8
            stride = bufferView.byteStride ?? elementBytes
        default:
            return nil
        }
        let needed = baseOffset + stride * (accessor.count - 1) + elementBytes
        guard baseOffset >= 0, needed <= bin.count else { return nil }

        var out: [SIMD4<UInt8>] = []
        out.reserveCapacity(accessor.count)
        for i in 0..<accessor.count {
            let o = baseOffset + i * stride
            if accessor.componentType == 5121 {
                out.append(SIMD4<UInt8>(
                    bin[o + 0],
                    bin[o + 1],
                    bin[o + 2],
                    bin[o + 3]
                ))
            } else {
                out.append(SIMD4<UInt8>(
                    UInt8(min(255, Int(readU16LE(bin, o + 0)))),
                    UInt8(min(255, Int(readU16LE(bin, o + 2)))),
                    UInt8(min(255, Int(readU16LE(bin, o + 4)))),
                    UInt8(min(255, Int(readU16LE(bin, o + 6))))
                ))
            }
        }
        return out
    }

    private func readVec4WeightAccessorToFloat(_ accessorIndex: Int) -> [SIMD4<Float>]? {
        guard accessorIndex >= 0, accessorIndex < accessors.count else { return nil }
        let accessor = accessors[accessorIndex]
        guard accessor.type == "VEC4", accessor.count > 0 else { return nil }
        guard let bufferViewIndex = accessor.bufferView,
              bufferViewIndex >= 0,
              bufferViewIndex < bufferViews.count else { return nil }
        let bufferView = bufferViews[bufferViewIndex]
        guard bufferView.buffer == 0 else { return nil }

        let baseOffset = (bufferView.byteOffset ?? 0) + (accessor.byteOffset ?? 0)
        let stride: Int
        let elementBytes: Int
        switch accessor.componentType {
        case 5126:
            elementBytes = 16
            stride = bufferView.byteStride ?? elementBytes
        case 5121:
            elementBytes = 4
            stride = bufferView.byteStride ?? elementBytes
        case 5123:
            elementBytes = 8
            stride = bufferView.byteStride ?? elementBytes
        default:
            return nil
        }
        let needed = baseOffset + stride * (accessor.count - 1) + elementBytes
        guard baseOffset >= 0, needed <= bin.count else { return nil }

        var out: [SIMD4<Float>] = []
        out.reserveCapacity(accessor.count)
        for i in 0..<accessor.count {
            let o = baseOffset + i * stride
            switch accessor.componentType {
            case 5126:
                out.append(SIMD4<Float>(
                    readF32LE(bin, o + 0),
                    readF32LE(bin, o + 4),
                    readF32LE(bin, o + 8),
                    readF32LE(bin, o + 12)
                ))
            case 5121:
                let factor: Float = 1.0 / 255.0
                out.append(SIMD4<Float>(
                    Float(bin[o + 0]) * factor,
                    Float(bin[o + 1]) * factor,
                    Float(bin[o + 2]) * factor,
                    Float(bin[o + 3]) * factor
                ))
            case 5123:
                let factor: Float = 1.0 / 65535.0
                out.append(SIMD4<Float>(
                    Float(readU16LE(bin, o + 0)) * factor,
                    Float(readU16LE(bin, o + 2)) * factor,
                    Float(readU16LE(bin, o + 4)) * factor,
                    Float(readU16LE(bin, o + 6)) * factor
                ))
            default:
                return nil
            }
        }
        return out
    }

    private func readIndexAccessor(_ accessorIndex: Int) -> [UInt32]? {
        guard accessorIndex >= 0, accessorIndex < accessors.count else { return nil }
        let accessor = accessors[accessorIndex]
        guard accessor.type == "SCALAR", accessor.count > 0 else { return nil }
        guard let bufferViewIndex = accessor.bufferView,
              bufferViewIndex >= 0,
              bufferViewIndex < bufferViews.count else { return nil }
        let bufferView = bufferViews[bufferViewIndex]
        guard bufferView.buffer == 0 else { return nil }

        let elementSize: Int = {
            switch accessor.componentType {
            case 5121: return 1
            case 5123: return 2
            case 5125: return 4
            default: return 0
            }
        }()
        guard elementSize > 0 else { return nil }

        let baseOffset = (bufferView.byteOffset ?? 0) + (accessor.byteOffset ?? 0)
        let stride = bufferView.byteStride ?? elementSize
        let needed = baseOffset + stride * (accessor.count - 1) + elementSize
        guard baseOffset >= 0, needed <= bin.count else { return nil }

        var out: [UInt32] = []
        out.reserveCapacity(accessor.count)
        for i in 0..<accessor.count {
            let o = baseOffset + i * stride
            switch accessor.componentType {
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

    private static func modelNormalMatrix(_ modelGlobal: simd_float4x4) -> simd_float3x3 {
        let m3 = simd_float3x3(columns: (
            SIMD3<Float>(modelGlobal.columns.0.x, modelGlobal.columns.0.y, modelGlobal.columns.0.z),
            SIMD3<Float>(modelGlobal.columns.1.x, modelGlobal.columns.1.y, modelGlobal.columns.1.z),
            SIMD3<Float>(modelGlobal.columns.2.x, modelGlobal.columns.2.y, modelGlobal.columns.2.z)
        ))
        let inv = simd_inverse(m3)
        let ok = inv.columns.0.x.isFinite && inv.columns.1.y.isFinite && inv.columns.2.z.isFinite
        return ok ? simd_transpose(inv) : matrix_identity_float3x3
    }

    private static func normalizeNormal(_ n: SIMD3<Float>) -> SIMD3<Float> {
        let len2 = simd_length_squared(n)
        return (len2 > 1e-12) ? (n / sqrt(len2)) : SIMD3<Float>(0, 0, 1)
    }

    private func computeSmoothNormals(positions: [SIMD3<Float>], indices: [UInt32]) -> [SIMD3<Float>] {
        var sums = Array(repeating: SIMD3<Float>(0, 0, 0), count: positions.count)
        let triCount = indices.count / 3
        if triCount == 0 {
            return Array(repeating: SIMD3<Float>(0, 0, 1), count: positions.count)
        }

        for t in 0..<triCount {
            let i0 = Int(indices[t * 3 + 0])
            let i1 = Int(indices[t * 3 + 1])
            let i2 = Int(indices[t * 3 + 2])
            guard i0 >= 0, i0 < positions.count,
                  i1 >= 0, i1 < positions.count,
                  i2 >= 0, i2 < positions.count else { continue }
            let p0 = positions[i0]
            let p1 = positions[i1]
            let p2 = positions[i2]
            let fn = simd_cross(p1 - p0, p2 - p0)
            if simd_length_squared(fn) < 1e-16 { continue }
            sums[i0] += fn
            sums[i1] += fn
            sums[i2] += fn
        }

        for i in sums.indices {
            sums[i] = Self.normalizeNormal(sums[i])
        }
        return sums
    }

    @inline(__always)
    private func readU16LE(_ data: Data, _ offset: Int) -> UInt16 {
        let b0 = UInt16(data[offset + 0])
        let b1 = UInt16(data[offset + 1]) << 8
        return b0 | b1
    }

    @inline(__always)
    private func readU32LE(_ data: Data, _ offset: Int) -> UInt32 {
        let b0 = UInt32(data[offset + 0])
        let b1 = UInt32(data[offset + 1]) << 8
        let b2 = UInt32(data[offset + 2]) << 16
        let b3 = UInt32(data[offset + 3]) << 24
        return b0 | b1 | b2 | b3
    }

    @inline(__always)
    private func readF32LE(_ data: Data, _ offset: Int) -> Float {
        Float(bitPattern: readU32LE(data, offset))
    }
}

// MARK: - Minimal glTF JSON (Codable) for submesh catalog extraction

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
    var name: String?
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

private struct GltfNode: Decodable {
    var name: String?
    var children: [Int]?
    var mesh: Int?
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
        let rArr = rotation ?? [0, 0, 0, 1]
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
            r: (rArr.count > 3) ? rArr[3] : 1
        ))
        let s = SIMD3<Float>(
            (sArr.count > 0) ? sArr[0] : 1,
            (sArr.count > 1) ? sArr[1] : 1,
            (sArr.count > 2) ? sArr[2] : 1
        )

        let r3 = simd_float3x3(q)
        var m = matrix_identity_float4x4
        m.columns.0 = SIMD4<Float>(r3.columns.0.x * s.x, r3.columns.0.y * s.x, r3.columns.0.z * s.x, 0)
        m.columns.1 = SIMD4<Float>(r3.columns.1.x * s.y, r3.columns.1.y * s.y, r3.columns.1.z * s.y, 0)
        m.columns.2 = SIMD4<Float>(r3.columns.2.x * s.z, r3.columns.2.y * s.z, r3.columns.2.z * s.z, 0)
        m.columns.3 = SIMD4<Float>(t.x, t.y, t.z, 1)
        return m
    }
}
