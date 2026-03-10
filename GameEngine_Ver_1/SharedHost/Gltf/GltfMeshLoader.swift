import Foundation
import simd

/// glTF rigid mesh loader for `.glb` (glTF binary).
///
/// Phase 1:
/// - exposes true per-submesh extraction on top of `GltfSubmeshCatalog`
/// - keeps the old merged API as a compatibility wrapper
struct GltfMeshLoader {
    struct MeshData: Equatable {
        var positions: [SIMD3<Float>]
        var normals: [SIMD3<Float>]
        var indices: [UInt32]
    }

    struct TriangleMeshEntry: Equatable {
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
        var meshData: MeshData

        var meshResource: RenderMeshResource { .glbSubmesh(key) }
        var vertexCount: Int { meshData.positions.count }
        var indexCount: Int { meshData.indices.count }
        var triangleCount: Int { meshData.indices.count / 3 }
    }

    static func loadTriangleMeshEntriesFromGlb(resourceName: String) -> [TriangleMeshEntry]? {
        guard let catalog = GltfSubmeshCatalog.load(resourceName: resourceName) else { return nil }
        return loadTriangleMeshEntries(from: catalog)
    }

    static func loadTriangleMeshEntriesFromGlb(
        glb: GlbParser.Glb,
        assetName: String,
        debugName: String
    ) -> [TriangleMeshEntry]? {
        guard let catalog = GltfSubmeshCatalog.load(glb: glb, assetName: assetName, debugName: debugName) else {
            return nil
        }
        return loadTriangleMeshEntries(from: catalog)
    }

    static func loadTriangleMeshEntryFromGlb(
        resourceName: String,
        key: RenderGlbSubmeshKey
    ) -> TriangleMeshEntry? {
        guard let catalog = GltfSubmeshCatalog.load(resourceName: resourceName) else { return nil }
        return loadTriangleMeshEntry(from: catalog, key: key)
    }

    static func loadTriangleMeshEntryFromGlb(
        glb: GlbParser.Glb,
        assetName: String,
        key: RenderGlbSubmeshKey,
        debugName: String
    ) -> TriangleMeshEntry? {
        guard let catalog = GltfSubmeshCatalog.load(glb: glb, assetName: assetName, debugName: debugName) else {
            return nil
        }
        return loadTriangleMeshEntry(from: catalog, key: key)
    }

    static func loadMergedTriangleMeshFromGlb(resourceName: String) -> MeshData? {
        guard let entries = loadTriangleMeshEntriesFromGlb(resourceName: resourceName) else { return nil }
        return mergeTriangleMeshEntries(entries, debugName: "\(resourceName).glb")
    }

    static func loadMergedTriangleMeshFromGlb(data: Data, debugName: String) -> MeshData? {
        do {
            let glb = try GlbParser.parse(data)
            return loadMergedTriangleMeshFromGlb(
                glb: glb,
                assetName: inferAssetName(from: debugName),
                debugName: debugName
            )
        } catch {
#if DEBUG
            print("[GltfMeshLoader] Failed to load mesh from \(debugName): \(error)")
#endif
            return nil
        }
    }

    static func loadMergedTriangleMeshFromGlb(
        glb: GlbParser.Glb,
        assetName: String,
        debugName: String
    ) -> MeshData? {
        guard let entries = loadTriangleMeshEntriesFromGlb(glb: glb, assetName: assetName, debugName: debugName) else {
            return nil
        }
        return mergeTriangleMeshEntries(entries, debugName: debugName)
    }

    private static func loadTriangleMeshEntries(from catalog: GltfSubmeshCatalog) -> [TriangleMeshEntry]? {
        var out: [TriangleMeshEntry] = []
        out.reserveCapacity(catalog.entries.count)
        for entry in catalog.entries {
            guard let meshData = catalog.rigidPrimitiveData(for: entry) else { continue }
            out.append(makeTriangleMeshEntry(from: entry, meshData: meshData))
        }

#if DEBUG
        print("[GltfMeshLoader] \(catalog.debugName) extractedRigidEntries=\(out.count)")
#endif
        return out.isEmpty ? nil : out
    }

    private static func loadTriangleMeshEntry(
        from catalog: GltfSubmeshCatalog,
        key: RenderGlbSubmeshKey
    ) -> TriangleMeshEntry? {
        guard let entry = catalog.entry(for: key),
              let meshData = catalog.rigidPrimitiveData(for: entry) else {
            return nil
        }
        return makeTriangleMeshEntry(from: entry, meshData: meshData)
    }

    private static func makeTriangleMeshEntry(
        from entry: GltfSubmeshCatalog.Entry,
        meshData: GltfRigidPrimitiveData
    ) -> TriangleMeshEntry {
        TriangleMeshEntry(
            key: entry.key,
            displayName: entry.displayName,
            nodeName: entry.nodeName,
            meshName: entry.meshName,
            nodeIndex: entry.nodeIndex,
            meshIndex: entry.meshIndex,
            primitiveIndex: entry.primitiveIndex,
            modelGlobal: entry.modelGlobal,
            meshData: MeshData(
                positions: meshData.positions,
                normals: meshData.normals,
                indices: meshData.indices
            )
        )
    }

    private static func mergeTriangleMeshEntries(
        _ entries: [TriangleMeshEntry],
        debugName: String
    ) -> MeshData? {
        var outPositions: [SIMD3<Float>] = []
        var outNormals: [SIMD3<Float>] = []
        var outIndices: [UInt32] = []

        for entry in entries {
            let baked = GltfSubmeshCatalog.bakeRigidDataToModelSpace(
                GltfRigidPrimitiveData(
                    positions: entry.meshData.positions,
                    normals: entry.meshData.normals,
                    indices: entry.meshData.indices
                ),
                modelGlobal: entry.modelGlobal
            )
            let base = UInt32(outPositions.count)
            outPositions.append(contentsOf: baked.positions)
            outNormals.append(contentsOf: baked.normals)
            outIndices.append(contentsOf: baked.indices.map { $0 + base })
        }

#if DEBUG
        print("[GltfMeshLoader] \(debugName) mergedRigidEntries=\(entries.count) verts=\(outPositions.count) idx=\(outIndices.count)")
#endif
        guard outPositions.count == outNormals.count,
              !outPositions.isEmpty,
              outIndices.count >= 3 else {
            return nil
        }
        return MeshData(positions: outPositions, normals: outNormals, indices: outIndices)
    }

    private static func inferAssetName(from debugName: String) -> String {
        debugName.hasSuffix(".glb")
            ? String(debugName.dropLast(4))
            : debugName
    }
}

