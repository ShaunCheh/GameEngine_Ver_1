import Foundation
import simd

/// Unified glTF skeleton debug loader for `.glb` (Scheme C).
///
/// Goal:
/// - Parse `.glb` ONCE per resource to obtain all debug + skinning facts needed by `Renderer`:
///   - Joint graph (jointParents)
///   - Bind pose joint positions (model space)
///   - Bind pose joint global matrices (model space, for basis/roll)
///   - inverseBindMatrices + rest-pose joint matrices (jointGlobalBind * inverseBind)
///
/// Notes:
/// - This intentionally overlaps with `GltfSkeletonLoader` and `GltfSkinningLoader`, but removes
///   duplicate `.glb` parses in the render path.
/// - All matrices/positions are in MODEL space (before applying `RenderItem.modelMatrix`).
struct GltfSkeletonDebugLoader {
    struct SkeletonDebugData {
        /// Joint node indices in the glTF node array (`skins[0].joints`).
        var jointNodes: [Int]
        /// Per-joint parent index in the JOINT array (not node array). -1 means root.
        var jointParents: [Int]
        /// Joint positions in MODEL space (bind pose, glTF node global transforms translation).
        var jointBindPositionsModel: [SIMD3<Float>]
        /// Joint global transforms in MODEL space (bind pose).
        var jointBindGlobalsModel: [simd_float4x4]
        /// Per-joint inverse bind matrices (MODEL->JOINT bind space).
        var inverseBindMatrices: [simd_float4x4]
        /// Rest-pose joint matrices for skinning palette: `jointMatrix[j] = jointGlobalBind[j] * inverseBind[j]`.
        var jointMatricesRestPose: [simd_float4x4]
    }

    /// Load skeleton debug data from a `.glb` resource in the main bundle.
    /// Uses the same bundle lookup strategy as other loaders (root + `GameEngine_Ver_1/` subdir fallback).
    static func loadSkeletonDebugDataFromGlb(resourceName: String) -> SkeletonDebugData? {
        let url = Bundle.main.url(forResource: resourceName, withExtension: "glb")
            ?? Bundle.main.url(forResource: resourceName, withExtension: "glb", subdirectory: "GameEngine_Ver_1")

        guard let url else {
#if DEBUG
            print("[GltfSkeletonDebugLoader] GLB resource not found in bundle: \(resourceName).glb")
#endif
            return nil
        }

        do {
            let data = try Data(contentsOf: url)
            return loadSkeletonDebugDataFromGlb(data: data, debugName: "\(resourceName).glb")
        } catch {
#if DEBUG
            print("[GltfSkeletonDebugLoader] Failed to load skeleton debug from \(resourceName).glb: \(error)")
#endif
            return nil
        }
    }

    /// Load skeleton debug data from a `.glb` binary blob.
    /// `debugName` is used only for concise debug logging.
    static func loadSkeletonDebugDataFromGlb(data: Data, debugName: String) -> SkeletonDebugData? {
        do {
            let glb = try GlbParser.parse(data)
            return loadSkeletonDebugDataFromGlb(glb: glb, debugName: debugName)
        } catch {
#if DEBUG
            print("[GltfSkeletonDebugLoader] Failed to load skeleton debug from \(debugName): \(error)")
#endif
            return nil
        }
    }

    /// Load skeleton debug data from already-parsed GLB chunks.
    static func loadSkeletonDebugDataFromGlb(glb: GlbParser.Glb, debugName: String) -> SkeletonDebugData? {
        do {
            guard let bin = glb.bin else {
#if DEBUG
                print("[GltfSkeletonDebugLoader] GLB missing BIN chunk: \(debugName)")
#endif
                return nil
            }

            let root = try JSONDecoder().decode(GltfRoot.self, from: glb.json)
            guard let nodes = root.nodes, !nodes.isEmpty else { return nil }
            guard let skins = root.skins, let skin0 = skins.first else { return nil }
            guard let accessors = root.accessors, !accessors.isEmpty else { return nil }
            guard let bufferViews = root.bufferViews, !bufferViews.isEmpty else { return nil }

            let jointNodes = skin0.joints
            guard !jointNodes.isEmpty else { return nil }

            // Load inverse bind matrices (FLOAT MAT4) count must match joints.
            guard let ibmAccIndex = skin0.inverseBindMatrices else { return nil }
            guard let ibm = readMat4FloatAccessor(ibmAccIndex,
                                                  accessors: accessors,
                                                  bufferViews: bufferViews,
                                                  bin: bin) else { return nil }
            guard ibm.count == jointNodes.count else { return nil }

            // Build parent links from children lists.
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

            // Joint mapping: nodeIndex -> jointIndex
            var nodeToJoint: [Int: Int] = [:]
            nodeToJoint.reserveCapacity(jointNodes.count)
            for (j, nodeIdx) in jointNodes.enumerated() {
                nodeToJoint[nodeIdx] = j
            }

            // Parent in joint-space: climb to nearest ancestor that is also a joint.
            var jointParents = Array(repeating: -1, count: jointNodes.count)
            for (j, nodeIdx) in jointNodes.enumerated() {
                var p = (nodeIdx >= 0 && nodeIdx < nodeParent.count) ? nodeParent[nodeIdx] : -1
                while p >= 0 {
                    if let pj = nodeToJoint[p] {
                        jointParents[j] = pj
                        break
                    }
                    p = nodeParent[p]
                }
            }

            // Bind globals + bind positions.
            var bindGlobals: [simd_float4x4] = []
            bindGlobals.reserveCapacity(jointNodes.count)
            var bindPositions: [SIMD3<Float>] = []
            bindPositions.reserveCapacity(jointNodes.count)
            for nodeIdx in jointNodes {
                if nodeIdx < 0 || nodeIdx >= global.count { return nil }
                let m = global[nodeIdx]
                bindGlobals.append(m)
                bindPositions.append(SIMD3<Float>(m.columns.3.x, m.columns.3.y, m.columns.3.z))
            }

            // Rest-pose joint matrices: jointGlobalBind * inverseBind.
            var jointMatsRest: [simd_float4x4] = []
            jointMatsRest.reserveCapacity(jointNodes.count)
            for j in 0..<jointNodes.count {
                jointMatsRest.append(bindGlobals[j] * ibm[j])
            }

            return SkeletonDebugData(
                jointNodes: jointNodes,
                jointParents: jointParents,
                jointBindPositionsModel: bindPositions,
                jointBindGlobalsModel: bindGlobals,
                inverseBindMatrices: ibm,
                jointMatricesRestPose: jointMatsRest
            )
        } catch {
#if DEBUG
            print("[GltfSkeletonDebugLoader] Failed to load skeleton debug from \(debugName): \(error)")
#endif
            return nil
        }
    }

    // MARK: - Accessor reads

    private static func readMat4FloatAccessor(
        _ accessorIndex: Int,
        accessors: [GltfAccessor],
        bufferViews: [GltfBufferView],
        bin: Data
    ) -> [simd_float4x4]? {
        guard accessorIndex >= 0 && accessorIndex < accessors.count else { return nil }
        let a = accessors[accessorIndex]
        guard a.componentType == 5126, a.type == "MAT4", a.count > 0 else { return nil } // FLOAT + MAT4
        guard let bvIndex = a.bufferView, bvIndex >= 0, bvIndex < bufferViews.count else { return nil }
        let bv = bufferViews[bvIndex]
        guard bv.buffer == 0 else { return nil } // GLB BIN is buffer 0

        let baseOff = (bv.byteOffset ?? 0) + (a.byteOffset ?? 0)
        let stride = bv.byteStride ?? 64
        let needed = baseOff + stride * (a.count - 1) + 64
        guard baseOff >= 0, needed <= bin.count else { return nil }

        var out: [simd_float4x4] = []
        out.reserveCapacity(a.count)
        for i in 0..<a.count {
            let o = baseOff + i * stride
            // glTF matrices are column-major.
            let c0 = SIMD4<Float>(readF32LE(bin, o + 0),
                                  readF32LE(bin, o + 4),
                                  readF32LE(bin, o + 8),
                                  readF32LE(bin, o + 12))
            let c1 = SIMD4<Float>(readF32LE(bin, o + 16),
                                  readF32LE(bin, o + 20),
                                  readF32LE(bin, o + 24),
                                  readF32LE(bin, o + 28))
            let c2 = SIMD4<Float>(readF32LE(bin, o + 32),
                                  readF32LE(bin, o + 36),
                                  readF32LE(bin, o + 40),
                                  readF32LE(bin, o + 44))
            let c3 = SIMD4<Float>(readF32LE(bin, o + 48),
                                  readF32LE(bin, o + 52),
                                  readF32LE(bin, o + 56),
                                  readF32LE(bin, o + 60))
            out.append(simd_float4x4(c0, c1, c2, c3))
        }
        return out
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
    var nodes: [GltfNode]?
    var skins: [GltfSkin]?
    var accessors: [GltfAccessor]?
    var bufferViews: [GltfBufferView]?
}

private struct GltfSkin: Decodable {
    var joints: [Int]
    var inverseBindMatrices: Int?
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

