import Foundation
import simd

/// Debug-only loader: extract simple collision proxy boxes from a GLB by name prefix.
///
/// Convention:
/// - Any glTF node whose `name` starts with `COL_` and references a mesh is treated as a box proxy.
/// - The proxy's box is computed from the mesh's POSITION bounds in the node's local space, then
///   transformed by the node's global transform (MODEL space).
///
/// Notes:
/// - glTF has no standard collision semantics; this is an engine convention.
/// - This is intentionally minimal and intended for debugging/authoring iteration.
struct GltfCollisionProxyLoader {
    struct BoxProxy: Equatable {
        var name: String
        /// 8 corners in MODEL space (before applying the owning RenderItem's modelMatrix).
        var cornersModel: [SIMD3<Float>]
        /// Whether this node was skinned (not recommended for rigid proxies).
        var isSkinnedNode: Bool
    }

    static func loadBoxProxiesFromGlb(resourceName: String, namePrefix: String = "COL_") -> [BoxProxy] {
        let url = Bundle.main.url(forResource: resourceName, withExtension: "glb")
            ?? Bundle.main.url(forResource: resourceName, withExtension: "glb", subdirectory: "GameEngine_Ver_1")
        guard let url else {
#if DEBUG
            print("[GltfCollisionProxyLoader] GLB resource not found: \(resourceName).glb")
#endif
            return []
        }

        do {
            let data = try Data(contentsOf: url)
            return loadBoxProxiesFromGlb(data: data, debugName: "\(resourceName).glb", namePrefix: namePrefix)
        } catch {
#if DEBUG
            print("[GltfCollisionProxyLoader] failed: \(error)")
#endif
            return []
        }
    }

    /// Load collision proxy boxes from a `.glb` binary blob.
    /// `debugName` is used only for concise debug logging.
    static func loadBoxProxiesFromGlb(data: Data, debugName: String, namePrefix: String = "COL_") -> [BoxProxy] {
        do {
            let glb = try GlbParser.parse(data)
            return loadBoxProxiesFromGlb(glb: glb, debugName: debugName, namePrefix: namePrefix)
        } catch {
#if DEBUG
            print("[GltfCollisionProxyLoader] failed: \(error)")
#endif
            return []
        }
    }

    /// Load collision proxy boxes from already-parsed GLB chunks.
    static func loadBoxProxiesFromGlb(glb: GlbParser.Glb, debugName: String, namePrefix: String = "COL_") -> [BoxProxy] {
        do {
            guard let bin = glb.bin else { return [] }
            let root = try JSONDecoder().decode(GltfRoot.self, from: glb.json)
            guard let nodes = root.nodes, !nodes.isEmpty else { return [] }
            guard let meshes = root.meshes, !meshes.isEmpty else { return [] }
            guard let accessors = root.accessors, !accessors.isEmpty else { return [] }
            guard let bufferViews = root.bufferViews, !bufferViews.isEmpty else { return [] }

            // Build parent links.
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
            for (i, n) in nodes.enumerated() { local[i] = n.localMatrix }

            // Global transforms (memoized).
            var global = Array(repeating: matrix_identity_float4x4, count: nodes.count)
            var did = Array(repeating: false, count: nodes.count)
            func computeGlobal(_ idx: Int) -> simd_float4x4 {
                if did[idx] { return global[idx] }
                let p = nodeParent[idx]
                if p >= 0 { global[idx] = computeGlobal(p) * local[idx] }
                else { global[idx] = local[idx] }
                did[idx] = true
                return global[idx]
            }
            for i in 0..<nodes.count { _ = computeGlobal(i) }

            var out: [BoxProxy] = []
            out.reserveCapacity(16)

            for (ni, n) in nodes.enumerated() {
                guard let name = n.name, name.hasPrefix(namePrefix) else { continue }
                guard let meshIndex = n.mesh, meshIndex >= 0 && meshIndex < meshes.count else { continue }
                let mesh = meshes[meshIndex]

                // Compute local bounds by unioning primitive POSITION accessors.
                guard let prims = mesh.primitives, !prims.isEmpty else { continue }
                var hasAny = false
                var mn = SIMD3<Float>(repeating: Float.greatestFiniteMagnitude)
                var mx = SIMD3<Float>(repeating: -Float.greatestFiniteMagnitude)

                for p in prims {
                    guard let attrs = p.attributes else { continue }
                    guard let posAccIndex = attrs["POSITION"] else { continue }
                    if let b = readVec3FloatAccessorBounds(posAccIndex,
                                                          accessors: accessors,
                                                          bufferViews: bufferViews,
                                                          bin: bin) {
                        hasAny = true
                        mn = simd_min(mn, b.min)
                        mx = simd_max(mx, b.max)
                    }
                }
                guard hasAny else { continue }

                // 8 corners in LOCAL space.
                let c000 = SIMD3<Float>(mn.x, mn.y, mn.z)
                let c100 = SIMD3<Float>(mx.x, mn.y, mn.z)
                let c110 = SIMD3<Float>(mx.x, mx.y, mn.z)
                let c010 = SIMD3<Float>(mn.x, mx.y, mn.z)
                let c001 = SIMD3<Float>(mn.x, mn.y, mx.z)
                let c101 = SIMD3<Float>(mx.x, mn.y, mx.z)
                let c111 = SIMD3<Float>(mx.x, mx.y, mx.z)
                let c011 = SIMD3<Float>(mn.x, mx.y, mx.z)
                let localCorners = [c000, c100, c110, c010, c001, c101, c111, c011]

                // Transform into MODEL space using the node's global matrix.
                let g = global[ni]
                var cornersModel: [SIMD3<Float>] = []
                cornersModel.reserveCapacity(8)
                for c in localCorners {
                    let v = g * SIMD4<Float>(c.x, c.y, c.z, 1)
                    cornersModel.append(SIMD3<Float>(v.x, v.y, v.z))
                }

                let isSkinnedNode = (n.skin != nil)
#if DEBUG
                let meshName = mesh.name ?? "(unnamed)"
                print("[GltfCollisionProxyLoader] proxy node=\(ni) name=\(name) mesh=\(meshName) skinnedNode=\(isSkinnedNode)"
                      + " aabbLocalMin=(\(mn.x),\(mn.y),\(mn.z)) aabbLocalMax=(\(mx.x),\(mx.y),\(mx.z))")
#endif
                out.append(BoxProxy(name: name, cornersModel: cornersModel, isSkinnedNode: isSkinnedNode))
            }

#if DEBUG
            if out.isEmpty {
                print("[GltfCollisionProxyLoader] no proxies found with prefix '\(namePrefix)' in \(debugName)")
            } else {
                print("[GltfCollisionProxyLoader] proxies count=\(out.count) prefix='\(namePrefix)'")
            }
#endif

            return out
        } catch {
#if DEBUG
            print("[GltfCollisionProxyLoader] failed: \(debugName) \(error)")
#endif
            return []
        }
    }

    // MARK: - Accessor reads (bounds)

    private struct Bounds {
        var min: SIMD3<Float>
        var max: SIMD3<Float>
    }

    /// Scan a VEC3/FLOAT accessor and compute min/max.
    private static func readVec3FloatAccessorBounds(
        _ accessorIndex: Int,
        accessors: [GltfAccessor],
        bufferViews: [GltfBufferView],
        bin: Data
    ) -> Bounds? {
        guard accessorIndex >= 0 && accessorIndex < accessors.count else { return nil }
        let a = accessors[accessorIndex]
        guard a.componentType == 5126, a.type == "VEC3", a.count > 0 else { return nil } // FLOAT + VEC3
        guard let bvIndex = a.bufferView, bvIndex >= 0 && bvIndex < bufferViews.count else { return nil }
        let bv = bufferViews[bvIndex]
        guard bv.buffer == 0 else { return nil } // GLB BIN is buffer 0

        let baseOff = (bv.byteOffset ?? 0) + (a.byteOffset ?? 0)
        let stride = bv.byteStride ?? 12
        let needed = baseOff + stride * (a.count - 1) + 12
        guard baseOff >= 0, needed <= bin.count else { return nil }

        var mn = SIMD3<Float>(repeating: Float.greatestFiniteMagnitude)
        var mx = SIMD3<Float>(repeating: -Float.greatestFiniteMagnitude)
        for i in 0..<a.count {
            let o = baseOff + i * stride
            let x = readF32LE(bin, o + 0)
            let y = readF32LE(bin, o + 4)
            let z = readF32LE(bin, o + 8)
            let v = SIMD3<Float>(x, y, z)
            mn = simd_min(mn, v)
            mx = simd_max(mx, v)
        }
        return Bounds(min: mn, max: mx)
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
    var meshes: [GltfMesh]?
    var accessors: [GltfAccessor]?
    var bufferViews: [GltfBufferView]?
}

private struct GltfMesh: Decodable {
    var name: String?
    var primitives: [GltfPrimitive]?
}

private struct GltfPrimitive: Decodable {
    var attributes: [String: Int]?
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
    var name: String?
    var children: [Int]?
    var mesh: Int?
    var skin: Int?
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

