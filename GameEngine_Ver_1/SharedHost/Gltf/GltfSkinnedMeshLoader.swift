import Foundation
import simd

/// glTF skinned mesh loader for `.glb`.
///
/// Phase 1:
/// - exposes true per-submesh extraction on top of `GltfSubmeshCatalog`
/// - keeps the old merged API as a compatibility wrapper
struct GltfSkinnedMeshLoader {
    struct SkinnedMeshData: Equatable {
        var positions: [SIMD3<Float>]
        var normals: [SIMD3<Float>]
        var joints0: [SIMD4<UInt8>]
        var weights0: [SIMD4<Float>]
        var indices: [UInt32]
    }

    struct SkinnedTriangleMeshEntry: Equatable {
        var key: RenderGlbSubmeshKey
        var displayName: String
        var nodeName: String
        var meshName: String
        var nodeIndex: Int
        var meshIndex: Int
        var primitiveIndex: Int
        var modelGlobal: simd_float4x4
        /// Mesh data stays in the submesh's local/model space.
        /// Callers that still want legacy merged behavior must explicitly bake `modelGlobal`.
        var meshData: SkinnedMeshData

        var meshResource: RenderMeshResource { .glbSubmesh(key) }
        var vertexCount: Int { meshData.positions.count }
        var indexCount: Int { meshData.indices.count }
        var triangleCount: Int { meshData.indices.count / 3 }
    }

    static func loadSkinnedTriangleMeshEntriesFromGlb(resourceName: String) -> [SkinnedTriangleMeshEntry]? {
        guard let catalog = GltfSubmeshCatalog.load(resourceName: resourceName) else { return nil }
        return loadSkinnedTriangleMeshEntries(from: catalog)
    }

    static func loadSkinnedTriangleMeshEntriesFromGlb(
        glb: GlbParser.Glb,
        assetName: String,
        debugName: String
    ) -> [SkinnedTriangleMeshEntry]? {
        guard let catalog = GltfSubmeshCatalog.load(glb: glb, assetName: assetName, debugName: debugName) else {
            return nil
        }
        return loadSkinnedTriangleMeshEntries(from: catalog)
    }

    static func loadSkinnedTriangleMeshEntryFromGlb(
        resourceName: String,
        key: RenderGlbSubmeshKey
    ) -> SkinnedTriangleMeshEntry? {
        guard let catalog = GltfSubmeshCatalog.load(resourceName: resourceName) else { return nil }
        return loadSkinnedTriangleMeshEntry(from: catalog, key: key)
    }

    static func loadSkinnedTriangleMeshEntryFromGlb(
        glb: GlbParser.Glb,
        assetName: String,
        key: RenderGlbSubmeshKey,
        debugName: String
    ) -> SkinnedTriangleMeshEntry? {
        guard let catalog = GltfSubmeshCatalog.load(glb: glb, assetName: assetName, debugName: debugName) else {
            return nil
        }
        return loadSkinnedTriangleMeshEntry(from: catalog, key: key)
    }

    static func loadMergedSkinnedTriangleMeshFromGlb(resourceName: String) -> SkinnedMeshData? {
        guard let entries = loadSkinnedTriangleMeshEntriesFromGlb(resourceName: resourceName) else { return nil }
        return mergeSkinnedTriangleMeshEntries(entries, debugName: "\(resourceName).glb")
    }

    static func loadMergedSkinnedTriangleMeshFromGlb(data: Data, debugName: String) -> SkinnedMeshData? {
        do {
            let glb = try GlbParser.parse(data)
            return loadMergedSkinnedTriangleMeshFromGlb(
                glb: glb,
                assetName: inferAssetName(from: debugName),
                debugName: debugName
            )
        } catch {
#if DEBUG
            print("[GltfSkinnedMeshLoader] Failed to load skinned mesh from \(debugName): \(error)")
#endif
            return nil
        }
    }

    static func loadMergedSkinnedTriangleMeshFromGlb(
        glb: GlbParser.Glb,
        assetName: String,
        debugName: String
    ) -> SkinnedMeshData? {
        guard let entries = loadSkinnedTriangleMeshEntriesFromGlb(glb: glb, assetName: assetName, debugName: debugName) else {
            return nil
        }
        return mergeSkinnedTriangleMeshEntries(entries, debugName: debugName)
    }

    private static func loadSkinnedTriangleMeshEntries(from catalog: GltfSubmeshCatalog) -> [SkinnedTriangleMeshEntry]? {
        var out: [SkinnedTriangleMeshEntry] = []
        out.reserveCapacity(catalog.entries.count)
        for entry in catalog.entries {
            guard let meshData = catalog.skinnedPrimitiveData(for: entry) else { continue }
            out.append(makeSkinnedTriangleMeshEntry(from: entry, meshData: meshData))
        }

#if DEBUG
        print("[GltfSkinnedMeshLoader] \(catalog.debugName) extractedSkinnedEntries=\(out.count)")
#endif
        return out.isEmpty ? nil : out
    }

    private static func loadSkinnedTriangleMeshEntry(
        from catalog: GltfSubmeshCatalog,
        key: RenderGlbSubmeshKey
    ) -> SkinnedTriangleMeshEntry? {
        guard let entry = catalog.entry(for: key),
              let meshData = catalog.skinnedPrimitiveData(for: entry) else {
            return nil
        }
        return makeSkinnedTriangleMeshEntry(from: entry, meshData: meshData)
    }

    private static func makeSkinnedTriangleMeshEntry(
        from entry: GltfSubmeshCatalog.Entry,
        meshData: GltfSkinnedPrimitiveData
    ) -> SkinnedTriangleMeshEntry {
        SkinnedTriangleMeshEntry(
            key: entry.key,
            displayName: entry.displayName,
            nodeName: entry.nodeName,
            meshName: entry.meshName,
            nodeIndex: entry.nodeIndex,
            meshIndex: entry.meshIndex,
            primitiveIndex: entry.primitiveIndex,
            modelGlobal: entry.modelGlobal,
            meshData: SkinnedMeshData(
                positions: meshData.positions,
                normals: meshData.normals,
                joints0: meshData.joints0,
                weights0: meshData.weights0,
                indices: meshData.indices
            )
        )
    }

    private static func mergeSkinnedTriangleMeshEntries(
        _ entries: [SkinnedTriangleMeshEntry],
        debugName: String
    ) -> SkinnedMeshData? {
        var outPositions: [SIMD3<Float>] = []
        var outNormals: [SIMD3<Float>] = []
        var outJoints0: [SIMD4<UInt8>] = []
        var outWeights0: [SIMD4<Float>] = []
        var outIndices: [UInt32] = []

        for entry in entries {
            let baked = GltfSubmeshCatalog.bakeSkinnedDataToModelSpace(
                GltfSkinnedPrimitiveData(
                    positions: entry.meshData.positions,
                    normals: entry.meshData.normals,
                    joints0: entry.meshData.joints0,
                    weights0: entry.meshData.weights0,
                    indices: entry.meshData.indices
                ),
                modelGlobal: entry.modelGlobal
            )
            let base = UInt32(outPositions.count)
            outPositions.append(contentsOf: baked.positions)
            outNormals.append(contentsOf: baked.normals)
            outJoints0.append(contentsOf: baked.joints0)
            outWeights0.append(contentsOf: baked.weights0)
            outIndices.append(contentsOf: baked.indices.map { $0 + base })
        }

#if DEBUG
        print("[GltfSkinnedMeshLoader] \(debugName) mergedSkinnedEntries=\(entries.count) verts=\(outPositions.count) idx=\(outIndices.count)")
#endif
        guard outPositions.count == outNormals.count,
              outPositions.count == outJoints0.count,
              outPositions.count == outWeights0.count,
              !outPositions.isEmpty,
              outIndices.count >= 3 else {
            return nil
        }

        return SkinnedMeshData(
            positions: outPositions,
            normals: outNormals,
            joints0: outJoints0,
            weights0: outWeights0,
            indices: outIndices
        )
    }

    private static func inferAssetName(from debugName: String) -> String {
        debugName.hasSuffix(".glb")
            ? String(debugName.dropLast(4))
            : debugName
    }
}

