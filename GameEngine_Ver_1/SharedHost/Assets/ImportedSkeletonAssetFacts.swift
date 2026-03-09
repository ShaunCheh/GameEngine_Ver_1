import simd

/// Phase 0 scope fence for imported skeletal assets used by MotionEditor.
///
/// Intentionally excluded for now:
/// - animation clips
/// - node graphs
/// - collision proxies / trigger volumes
/// - ragdoll / gameplay-facing data
struct ImportedSkeletonAssetHandle: Hashable, Equatable, CustomStringConvertible {
    var rawValue: String

    var description: String { rawValue }
}

/// Neutral skeleton facts name for imported assets.
///
/// Phase 0 deliberately reuses the existing, validated glTF debug shape instead of
/// introducing a second matrix/parent/index convention.
typealias ImportedSkeletonDebugFacts = GltfSkeletonDebugLoader.SkeletonDebugData

/// Core per-mesh skinning payload for imported assets.
///
/// Phase 0 deliberately reuses the existing FBX Phase 3 output shape because it is already
/// expressed in mesh MODEL space and matches the current GPU skinning expectations.
typealias ImportedMeshSkinningCore = FBXSkinningExtractor.SkinningData

struct ImportedSkeletonAssetMeshEntry: Equatable {
    /// Stable display/debug name for the mesh entry.
    var meshName: String
    /// Existing GPU mesh identity. Phase 0 keeps using `.fbxTemp(name:)`.
    var meshResource: RenderMeshResource
    /// Source FBX Geometry id.
    var geometryId: Int64
    /// Bound FBX Model id, if any.
    var modelId: Int64?
    /// Optional bound model display/debug name.
    var modelName: String?
    /// Mesh placement in FBX Model-graph global space.
    var modelGlobal: simd_float4x4
}

struct ImportedMeshSkinningFacts: Equatable {
    /// Mesh identity this skinning payload belongs to.
    var meshResource: RenderMeshResource
    /// Source FBX Geometry id. Kept so runtime can correlate extraction diagnostics.
    var geometryId: Int64
    /// Skinning facts in mesh MODEL space.
    var skinning: ImportedMeshSkinningCore
}

/// Minimal imported skeletal asset facts for the Phase 0/1 MotionEditor path.
///
/// The model is intentionally small:
/// - one asset-level skeleton
/// - many mesh entries
/// - one skinning payload per mesh
struct ImportedSkeletonAssetFacts {
    var handle: ImportedSkeletonAssetHandle
    var skeletonDebug: ImportedSkeletonDebugFacts
    var meshEntries: [ImportedSkeletonAssetMeshEntry]
    var skinningByMeshResource: [RenderMeshResource: ImportedMeshSkinningFacts]

    func meshEntry(for resource: RenderMeshResource) -> ImportedSkeletonAssetMeshEntry? {
        meshEntries.first { $0.meshResource == resource }
    }

    func skinningFacts(for resource: RenderMeshResource) -> ImportedMeshSkinningFacts? {
        skinningByMeshResource[resource]
    }
}
