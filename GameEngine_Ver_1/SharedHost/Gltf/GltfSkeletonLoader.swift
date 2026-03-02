import Foundation
import simd

/// Minimal glTF skeleton loader (Scheme B).
/// Reads only what is needed for drawing static skeleton lines:
/// - `nodes` local transforms (matrix or TRS)
/// - node children (to build parent links)
/// - `skins[0].joints` (joint node indices)
struct GltfSkeletonLoader {
    struct SkeletonLines: Equatable {
        /// Per-joint parent index in the JOINT array (not node array). -1 means root.
        var jointParents: [Int]
        /// Joint positions in MODEL space (glTF node global transforms, before applying item.modelMatrix).
        var jointPositionsModel: [SIMD3<Float>]
    }

    /// Load skeleton lines from a `.glb` resource in the main bundle.
    /// Uses the same bundle lookup strategy as `Renderer` (root + `GameEngine_Ver_1/` subdir fallback).
    static func loadSkeletonLinesFromGlb(resourceName: String) -> SkeletonLines? {
        let url = Bundle.main.url(forResource: resourceName, withExtension: "glb")
            ?? Bundle.main.url(forResource: resourceName, withExtension: "glb", subdirectory: "GameEngine_Ver_1")

        guard let url else {
#if DEBUG
            print("[GltfSkeletonLoader] GLB resource not found in bundle: \(resourceName).glb")
#endif
            return nil
        }

        do {
            let data = try Data(contentsOf: url)
            return loadSkeletonLinesFromGlb(data: data, debugName: "\(resourceName).glb")
        } catch {
#if DEBUG
            print("[GltfSkeletonLoader] Failed to load skeleton from \(resourceName).glb: \(error)")
#endif
            return nil
        }
    }

    /// Load skeleton lines from a `.glb` binary blob.
    /// `debugName` is used only for concise debug logging.
    static func loadSkeletonLinesFromGlb(data: Data, debugName: String) -> SkeletonLines? {
        do {
            let glb = try GlbParser.parse(data)
            return loadSkeletonLinesFromGlb(glb: glb, debugName: debugName)
        } catch {
#if DEBUG
            print("[GltfSkeletonLoader] Failed to load skeleton from \(debugName): \(error)")
#endif
            return nil
        }
    }

    /// Load skeleton lines from already-parsed GLB chunks.
    static func loadSkeletonLinesFromGlb(glb: GlbParser.Glb, debugName: String) -> SkeletonLines? {
        do {
            let root = try JSONDecoder().decode(GltfRoot.self, from: glb.json)

            guard let nodes = root.nodes, !nodes.isEmpty else { return nil }
            guard let skins = root.skins, let skin0 = skins.first, !skin0.joints.isEmpty else { return nil }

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
            let jointNodes = skin0.joints
            var nodeToJoint: [Int: Int] = [:]
            nodeToJoint.reserveCapacity(jointNodes.count)
            for (j, nodeIdx) in jointNodes.enumerated() {
                nodeToJoint[nodeIdx] = j
            }

            // Parent in joint-space: climb to nearest ancestor that is also a joint.
            var jointParents = Array(repeating: -1, count: jointNodes.count)
            for (j, nodeIdx) in jointNodes.enumerated() {
                var p = nodeParent[nodeIdx]
                while p >= 0 {
                    if let pj = nodeToJoint[p] {
                        jointParents[j] = pj
                        break
                    }
                    p = nodeParent[p]
                }
            }

            // Joint positions in model space (global transform translation).
            var jointPositions: [SIMD3<Float>] = []
            jointPositions.reserveCapacity(jointNodes.count)
            for nodeIdx in jointNodes {
                let m = global[nodeIdx]
                let t = SIMD3<Float>(m.columns.3.x, m.columns.3.y, m.columns.3.z)
                jointPositions.append(t)
            }

            return SkeletonLines(jointParents: jointParents, jointPositionsModel: jointPositions)
        } catch {
#if DEBUG
            print("[GltfSkeletonLoader] Failed to load skeleton from \(debugName): \(error)")
#endif
            return nil
        }
    }
}

// MARK: - Minimal glTF JSON (Codable)

private struct GltfRoot: Decodable {
    var nodes: [GltfNode]?
    var skins: [GltfSkin]?
}

private struct GltfSkin: Decodable {
    var joints: [Int]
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

