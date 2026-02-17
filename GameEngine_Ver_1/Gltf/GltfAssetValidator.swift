import Foundation

/// glTF/GLB asset validator (debug-only).
///
/// Purpose:
/// - Print a concise summary of whether a `.glb` is suitable for:
///   - skeleton/joint extraction
///   - GPU skinning (JOINTS_0/WEIGHTS_0 + inverseBindMatrices)
///
/// Notes:
/// - This does not modify runtime behavior; it only logs in DEBUG builds.
/// - It inspects glTF JSON + accessor metadata; it does not decode full vertex buffers.
enum GltfAssetValidator {
    /// Keep logs one-time per resource to avoid console spam.
    private static var didLog: Set<String> = []

    /// Validate and log a summary for `resourceName.glb` if not already logged.
    ///
    /// Default:
    /// - 256 joints, matching the common shader-side joint palette limit for U8 joint indices.
    static func logGlbSummaryOnce(resourceName: String, maxJointsSupported: Int = 256) {
#if DEBUG
        if didLog.contains(resourceName) { return }
        didLog.insert(resourceName)
        logGlbSummary(resourceName: resourceName, maxJointsSupported: maxJointsSupported)
#else
        _ = resourceName
        _ = maxJointsSupported
#endif
    }

#if DEBUG
    private static func logGlbSummary(resourceName: String, maxJointsSupported: Int) {
        let url = Bundle.main.url(forResource: resourceName, withExtension: "glb")
            ?? Bundle.main.url(forResource: resourceName, withExtension: "glb", subdirectory: "GameEngine_Ver_1")

        guard let url else {
            print("[GltfAssetValidator] NOT_FOUND \(resourceName).glb in bundle")
            return
        }

        do {
            let data = try Data(contentsOf: url)
            let glb = try GlbParser.parse(data)
            let root = try JSONDecoder().decode(GltfRoot.self, from: glb.json)

            let nodes = root.nodes ?? []
            let meshes = root.meshes ?? []
            let skins = root.skins ?? []
            let accessors = root.accessors ?? []

            // Parent links from children.
            var nodeParent = Array(repeating: -1, count: nodes.count)
            for (i, n) in nodes.enumerated() {
                if let children = n.children {
                    for c in children where c >= 0 && c < nodes.count {
                        nodeParent[c] = i
                    }
                }
            }

            // Basic top-level summary.
            print("[GltfAssetValidator] \(resourceName).glb jsonBytes=\(glb.json.count) binBytes=\(glb.bin?.count ?? 0)"
                  + " nodes=\(nodes.count) meshes=\(meshes.count) skins=\(skins.count) accessors=\(accessors.count)")

            // Skin summary.
            if let skin0 = skins.first {
                let joints = skin0.joints
                let jointCount = joints.count
                let hasIBM = (skin0.inverseBindMatrices != nil)
                let ibmAcc = skin0.inverseBindMatrices.flatMap { idx in accessorSafe(accessors, idx) }
                let ibmCount = ibmAcc?.count ?? -1
                let ibmType = ibmAcc.map { "\($0.type)/ct=\($0.componentType)" } ?? "nil"

                let skinOkJoints = (jointCount > 0)
                let skinOkMax = (jointCount <= maxJointsSupported)
                let skinOkIBM = hasIBM && ibmAcc?.type == "MAT4" && ibmAcc?.componentType == 5126 && ibmCount == jointCount

                print("[GltfAssetValidator] skin0 joints=\(jointCount)"
                      + " inverseBindMatrices=\(hasIBM ? "yes" : "no")"
                      + " ibmAcc=\(skin0.inverseBindMatrices ?? -1) ibmCount=\(ibmCount) ibmType=\(ibmType)"
                      + " okJoints=\(skinOkJoints) okMaxJoints=\(skinOkMax) okIBM=\(skinOkIBM)")

                // Print a small joint listing (first 12) with parent info and node name.
                if !joints.isEmpty, !nodes.isEmpty {
                    let n = min(12, joints.count)
                    var s = "[GltfAssetValidator] skin0 jointsPreview(count=\(n))"
                    for j in 0..<n {
                        let nodeIdx = joints[j]
                        let name = (nodeIdx >= 0 && nodeIdx < nodes.count) ? (nodes[nodeIdx].name ?? "") : "<oob>"
                        let pNode = (nodeIdx >= 0 && nodeIdx < nodes.count) ? nodeParent[nodeIdx] : -1
                        s += " [j\(j):node=\(nodeIdx) pNode=\(pNode) name=\(name)]"
                    }
                    print(s)
                }

                // Nodes that reference this skin.
                let skinnedNodes = nodes.enumerated().compactMap { (i, n) -> Int? in
                    guard n.skin == 0 else { return nil }
                    return i
                }
                if !skinnedNodes.isEmpty {
                    print("[GltfAssetValidator] nodesUsingSkin0 count=\(skinnedNodes.count) example=\(skinnedNodes.prefix(8))")
                } else {
                    print("[GltfAssetValidator] nodesUsingSkin0 count=0 (no node.skin==0 found)")
                }
            } else {
                print("[GltfAssetValidator] skin0 missing (skins[] empty) -> cannot skin")
            }

            // Mesh primitive attribute checks.
            var primTotal = 0
            var primSkinned = 0
            var primMissingPOS = 0
            var primMissingNORM = 0
            var primMissingJ = 0
            var primMissingW = 0

            for (mi, m) in meshes.enumerated() {
                for (pi, p) in m.primitives.enumerated() {
                    primTotal += 1
                    let a = p.attributes
                    let hasPos = (a["POSITION"] != nil)
                    let hasNorm = (a["NORMAL"] != nil)
                    let hasJ = (a["JOINTS_0"] != nil)
                    let hasW = (a["WEIGHTS_0"] != nil)
                    if !hasPos { primMissingPOS += 1 }
                    if !hasNorm { primMissingNORM += 1 }
                    if !hasJ { primMissingJ += 1 }
                    if !hasW { primMissingW += 1 }
                    if hasJ && hasW { primSkinned += 1 }

                    // Print concise per-primitive line if it looks like the primary character mesh:
                    // - has POSITION and either has JOINTS/WEIGHTS or any skin exists.
                    if hasPos && ((hasJ && hasW) || !(skins.isEmpty)) {
                        let posAcc = a["POSITION"].flatMap { accessorSafe(accessors, $0) }
                        let normAcc = a["NORMAL"].flatMap { accessorSafe(accessors, $0) }
                        let jAcc = a["JOINTS_0"].flatMap { accessorSafe(accessors, $0) }
                        let wAcc = a["WEIGHTS_0"].flatMap { accessorSafe(accessors, $0) }
                        let idxAcc = p.indices.flatMap { accessorSafe(accessors, $0) }
                        print("[GltfAssetValidator] mesh[\(mi)] prim[\(pi)]"
                              + " POS=\(fmtAcc(posAcc))"
                              + " NORM=\(fmtAcc(normAcc))"
                              + " JOINTS_0=\(fmtAcc(jAcc))"
                              + " WEIGHTS_0=\(fmtAcc(wAcc))"
                              + " indices=\(fmtAcc(idxAcc))"
                              + " mode=\(p.mode ?? 4)")
                    }
                }
            }

            let anySkinnedPrim = primSkinned > 0
            let hasAnySkin = !skins.isEmpty
            let okForSkinning = anySkinnedPrim && hasAnySkin

            print("[GltfAssetValidator] primTotal=\(primTotal)"
                  + " primSkinned=\(primSkinned)"
                  + " missingPOS=\(primMissingPOS) missingNORM=\(primMissingNORM)"
                  + " missingJOINTS_0=\(primMissingJ) missingWEIGHTS_0=\(primMissingW)"
                  + " okForSkinning=\(okForSkinning)")

            // Final checklist summary (what our XPBD ragdoll + skinned mesh plan needs).
            let needSkin0 = hasAnySkin
            let needIBM = skins.first?.inverseBindMatrices != nil
            print("[GltfAssetValidator] REQUIREMENTS"
                  + " needSkin=\(needSkin0)"
                  + " needIBM=\(needIBM)"
                  + " needJOINTS_WEIGHTS=\(anySkinnedPrim)"
                  + " (If any=false: asset is likely unskinned/static mesh or exported without skinning data.)")
        } catch {
            print("[GltfAssetValidator] FAIL \(resourceName).glb error=\(error)")
        }
    }

    private static func accessorSafe(_ accessors: [GltfAccessor], _ idx: Int) -> GltfAccessor? {
        guard idx >= 0 && idx < accessors.count else { return nil }
        return accessors[idx]
    }

    private static func fmtAcc(_ a: GltfAccessor?) -> String {
        guard let a else { return "nil" }
        return "\(a.type)/ct=\(a.componentType)/count=\(a.count)"
    }

    // MARK: - Minimal glTF JSON (validator-only)

    private struct GltfRoot: Decodable {
        var nodes: [GltfNode]?
        var skins: [GltfSkin]?
        var meshes: [GltfMesh]?
        var accessors: [GltfAccessor]?
    }

    private struct GltfNode: Decodable {
        var name: String?
        var children: [Int]?
        var mesh: Int?
        var skin: Int?
    }

    private struct GltfSkin: Decodable {
        var joints: [Int]
        var inverseBindMatrices: Int?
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
    }
#endif
}

