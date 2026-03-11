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

/// Phase 0: target runtime identity for a skeletal asset.
///
/// For now this is only a naming freeze for MotionEditor-side unification work.
/// The current imported path continues to use `ImportedSkeletonAssetHandle` directly.
typealias RuntimeSkeletalAssetHandle = ImportedSkeletonAssetHandle

/// Asset-level skeleton facts shared by all meshes of one skeletal asset.
///
/// Space contract:
/// - `jointBindPositionsModel` / `jointBindGlobalsModel` live in the ASSET bind/model space.
/// - This is the common skeleton truth before any per-mesh bind-space adaptation is applied.
/// - Per-mesh GPU skinning must not consume these facts directly when the mesh lives in a
///   different bind/model space; it must first go through `RuntimeMeshSkinningFacts`.
struct RuntimeSkeletonFacts: Equatable {
    var jointNodes: [Int]
    var jointParents: [Int]
    var jointBindPositionsModel: [SIMD3<Float>]
    var jointBindGlobalsModel: [simd_float4x4]
}

/// Per-mesh skinning facts that adapt one asset-level skeleton into the mesh MODEL space.
///
/// Space contract:
/// - `assetToMeshBindTransform` converts an asset-level bind/global joint transform into the
///   current mesh MODEL bind space.
/// - For current FBX extraction this is exactly `meshInvBindGlobal`.
/// - For legacy merged GLB assets the expected value is identity because skeleton and mesh
///   already share the same MODEL space.
/// - For exact `.glbSubmesh(...)` assets this may be `inverse(modelGlobal)` so the same
///   asset-level skeleton can be adapted into one submesh-local MODEL space.
/// - `jointBindGlobalsModel`, `inverseBindMatrices`, and `jointMatricesRestPose` are all in
///   the mesh MODEL space that the GPU skinning path consumes.
struct RuntimeMeshSkinningFacts: Equatable {
    var jointParents: [Int]
    var assetToMeshBindTransform: simd_float4x4
    var jointBindGlobalsModel: [simd_float4x4]
    var inverseBindMatrices: [simd_float4x4]
    var jointMatricesRestPose: [simd_float4x4]
}

/// Runtime mesh entry inside a skeletal asset.
///
/// Main runtime contract:
/// - `meshName`
/// - `meshResource`
/// - `modelGlobal`
///
/// Source-specific ids/names should stay outside this struct or be attached as optional
/// diagnostics only; they are not part of the runtime consumption contract.
struct RuntimeSkeletalAssetMeshEntry: Equatable {
    var meshName: String
    var meshResource: RenderMeshResource
    var modelGlobal: simd_float4x4
}

/// Target runtime skeletal asset contract for MotionEditor-side unification.
///
/// Phase 0 intentionally keeps this model small:
/// - one asset-level skeleton
/// - many mesh entries
/// - one per-mesh skinning payload
///
/// Explicitly excluded from this contract for now:
/// - animation clips
/// - node graphs
/// - collision proxies / trigger volumes
/// - ragdoll / gameplay-facing data
struct RuntimeSkeletalAssetFacts: Equatable {
    var handle: RuntimeSkeletalAssetHandle
    var skeleton: RuntimeSkeletonFacts
    var meshEntries: [RuntimeSkeletalAssetMeshEntry]
    var skinningByMeshResource: [RenderMeshResource: RuntimeMeshSkinningFacts]

    func meshEntry(for resource: RenderMeshResource) -> RuntimeSkeletalAssetMeshEntry? {
        meshEntries.first { $0.meshResource == resource }
    }

    func skinningFacts(for resource: RenderMeshResource) -> RuntimeMeshSkinningFacts? {
        skinningByMeshResource[resource]
    }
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
    /// Existing GPU mesh identity. Phase 0 keeps using `.fbx(name:)`.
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

extension RuntimeSkeletonFacts {
    init(debugFacts: ImportedSkeletonDebugFacts) {
        self.jointNodes = debugFacts.jointNodes
        self.jointParents = debugFacts.jointParents
        self.jointBindPositionsModel = debugFacts.jointBindPositionsModel
        self.jointBindGlobalsModel = debugFacts.jointBindGlobalsModel
    }
}

extension GltfSkeletonDebugLoader.SkeletonDebugData {
    init(runtimeSkeleton: RuntimeSkeletonFacts) {
        let jointCount = runtimeSkeleton.jointParents.count
        let jointNodes: [Int] = (runtimeSkeleton.jointNodes.count == jointCount)
            ? runtimeSkeleton.jointNodes
            : Array(0..<jointCount)
        let jointBindPositionsModel: [SIMD3<Float>] = (runtimeSkeleton.jointBindPositionsModel.count == jointCount)
            ? runtimeSkeleton.jointBindPositionsModel
            : runtimeSkeleton.jointBindGlobalsModel.map { m in
                SIMD3<Float>(m.columns.3.x, m.columns.3.y, m.columns.3.z)
            }
        let inverseBindMatrices: [simd_float4x4] = runtimeSkeleton.jointBindGlobalsModel.map { simd_inverse($0) }
        let jointMatricesRestPose: [simd_float4x4] = zip(
            runtimeSkeleton.jointBindGlobalsModel,
            inverseBindMatrices
        ).map { bindGlobal, inverseBind in
            bindGlobal * inverseBind
        }

        self = GltfSkeletonDebugLoader.SkeletonDebugData(
            jointNodes: jointNodes,
            jointParents: runtimeSkeleton.jointParents,
            jointBindPositionsModel: jointBindPositionsModel,
            jointBindGlobalsModel: runtimeSkeleton.jointBindGlobalsModel,
            inverseBindMatrices: inverseBindMatrices,
            jointMatricesRestPose: jointMatricesRestPose
        )
    }
}

extension RuntimeMeshSkinningFacts {
    init(importedSkinning: ImportedMeshSkinningCore) {
        self.jointParents = importedSkinning.jointParents
        self.assetToMeshBindTransform = importedSkinning.meshInvBindGlobal
        self.jointBindGlobalsModel = importedSkinning.jointBindGlobalsModel
        self.inverseBindMatrices = importedSkinning.inverseBindMatrices
        self.jointMatricesRestPose = importedSkinning.jointMatricesRestPose
    }

    init(
        gltfSkinning: GltfSkinningLoader.SkinningData,
        skeletonDebug: GltfSkeletonDebugLoader.SkeletonDebugData
    ) {
        self.jointParents = skeletonDebug.jointParents
        self.assetToMeshBindTransform = matrix_identity_float4x4
        self.jointBindGlobalsModel = skeletonDebug.jointBindGlobalsModel
        self.inverseBindMatrices = gltfSkinning.inverseBindMatrices
        self.jointMatricesRestPose = gltfSkinning.jointMatricesRestPose
    }

    init(
        gltfSkinning: GltfSkinningLoader.SkinningData,
        skeletonDebug: GltfSkeletonDebugLoader.SkeletonDebugData,
        meshModelGlobal: simd_float4x4
    ) {
        self.jointParents = skeletonDebug.jointParents

        let assetToMeshBindTransform: simd_float4x4 = {
            let inv = simd_inverse(meshModelGlobal)
            let values = [
                inv.columns.0.x, inv.columns.0.y, inv.columns.0.z, inv.columns.0.w,
                inv.columns.1.x, inv.columns.1.y, inv.columns.1.z, inv.columns.1.w,
                inv.columns.2.x, inv.columns.2.y, inv.columns.2.z, inv.columns.2.w,
                inv.columns.3.x, inv.columns.3.y, inv.columns.3.z, inv.columns.3.w,
            ]
            return values.allSatisfy(\.isFinite) ? inv : matrix_identity_float4x4
        }()

        self.assetToMeshBindTransform = assetToMeshBindTransform
        self.jointBindGlobalsModel = skeletonDebug.jointBindGlobalsModel.map { bindGlobal in
            assetToMeshBindTransform * bindGlobal
        }
        self.inverseBindMatrices = gltfSkinning.inverseBindMatrices.map { inverseBind in
            inverseBind * meshModelGlobal
        }
        self.jointMatricesRestPose = zip(
            self.jointBindGlobalsModel,
            self.inverseBindMatrices
        ).map { bindGlobalMesh, inverseBindMesh in
            bindGlobalMesh * inverseBindMesh
        }
    }
}

extension RuntimeSkeletalAssetMeshEntry {
    init(importedEntry: ImportedSkeletonAssetMeshEntry) {
        self.meshName = importedEntry.meshName
        self.meshResource = importedEntry.meshResource
        self.modelGlobal = importedEntry.modelGlobal
    }
}

extension RuntimeSkeletalAssetFacts {
    init(imported: ImportedSkeletonAssetFacts) {
        self.handle = imported.handle
        self.skeleton = RuntimeSkeletonFacts(debugFacts: imported.skeletonDebug)
        self.meshEntries = imported.meshEntries.map { RuntimeSkeletalAssetMeshEntry(importedEntry: $0) }
        self.skinningByMeshResource = imported.skinningByMeshResource.mapValues {
            RuntimeMeshSkinningFacts(importedSkinning: $0.skinning)
        }
    }
}
