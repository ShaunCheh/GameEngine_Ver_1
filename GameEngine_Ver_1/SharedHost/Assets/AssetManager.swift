import Foundation
import Metal
import simd

enum MeshGPUVariant: Hashable {
    case rigid
    case skinned
}

struct MeshGPUKey: Hashable {
    var resource: RenderMeshResource
    var variant: MeshGPUVariant
}

struct AssetBlobKey: Hashable {
    var name: String
    var ext: String
}

struct CollisionProxyKey: Hashable {
    var resourceName: String
    var namePrefix: String
}

/// Centralized asset manager (Scheme C, Phase 1):
/// - Owns MeshGPU caching (replaces Renderer.meshCache / meshCacheSkinned).
/// - Bundle-only source for now, but IO/Locator are injected to reserve FS/remote extensions.
final class AssetManager {
    private let device: MTLDevice
    private let locator: AssetLocator
    private let io: AssetIO

    private var meshGpuCache: [MeshGPUKey: MeshGPU] = [:]
    private var meshGpuFailed: Set<MeshGPUKey> = []

    // In-memory meshes for import previews (e.g. FBX Phase 1).
    private var fbxMeshes: [String: FBXMeshExtractor.MeshData] = [:]
    // In-memory skinned meshes for import previews (FBX Phase 3).
    private var fbxSkinnedMeshes: [String: FBXSkinningExtractor.SkinnedMeshData] = [:]
    // Phase 1 (imported skeletal assets):
    // - Stores the minimal imported mesh+skeleton+skinning facts for MotionEditor.
    // - Phase 1 keeps GPU mesh identity unchanged (`.fbx(name:)`) and only centralizes facts lookup.
    private var importedSkeletonAssets: [ImportedSkeletonAssetHandle: ImportedSkeletonAssetFacts] = [:]
    private var importedSkeletonAssetHandleByMeshResource: [RenderMeshResource: ImportedSkeletonAssetHandle] = [:]
    // Phase 2 (runtime skeletal assets):
    // - Unifies imported FBX and GLB under one MotionEditor-facing skeletal asset model.
    // - Imported assets are mirrored into this cache on registration.
    // - GLB assets are built lazily from existing glTF loaders and cached by a synthetic handle.
    private var runtimeSkeletalAssets: [RuntimeSkeletalAssetHandle: RuntimeSkeletalAssetFacts] = [:]
    private var runtimeSkeletalAssetHandleByMeshResource: [RenderMeshResource: RuntimeSkeletalAssetHandle] = [:]

    // GLB blob + chunk caches (Scheme C Phase B).
    private var blobCache: [AssetBlobKey: Data] = [:]
    private var blobFailed: Set<AssetBlobKey> = []

    private var glbChunksCache: [String: GlbParser.Glb] = [:]
    private var glbChunksFailed: Set<String> = []

    // Derived resources (Scheme C Phase C).
    private var skeletonLinesCache: [String: GltfSkeletonLoader.SkeletonLines] = [:]
    private var skeletonLinesFailed: Set<String> = []

    private var skinningDataCache: [String: GltfSkinningLoader.SkinningData] = [:]
    private var skinningDataFailed: Set<String> = []

    private var skeletonDebugCache: [String: GltfSkeletonDebugLoader.SkeletonDebugData] = [:]
    private var skeletonDebugFailed: Set<String> = []

    private var animationClipsCache: [String: [GltfAnimationLoader.Clip]] = [:]
    private var animationClipsFailed: Set<String> = []

    private var nodeGraphCache: [String: GltfAnimationLoader.NodeGraph] = [:]
    private var nodeGraphFailed: Set<String> = []

    private var collisionProxyCache: [CollisionProxyKey: [GltfCollisionProxyLoader.BoxProxy]] = [:]
    private var collisionProxyFailed: Set<CollisionProxyKey> = []

    struct StatsSnapshot: Equatable {
        struct CacheStats: Equatable {
            var hits: Int
            var misses: Int
            var failures: Int
            var entries: Int
            var failedKeys: Int
            var estimatedBytes: Int
        }
        var meshGpu: CacheStats
        var blob: CacheStats
        var glbChunks: CacheStats
        var skeletonLines: CacheStats
        var skinningData: CacheStats
        var skeletonDebug: CacheStats
        var animationClips: CacheStats
        var nodeGraph: CacheStats
        var collisionProxies: CacheStats
    }

    private struct CacheCounters {
        var hits: Int = 0
        var misses: Int = 0
        var failures: Int = 0
    }

    private var meshGpuCounters = CacheCounters()
    private var blobCounters = CacheCounters()
    private var glbChunksCounters = CacheCounters()
    private var skeletonLinesCounters = CacheCounters()
    private var skinningDataCounters = CacheCounters()
    private var skeletonDebugCounters = CacheCounters()
    private var animationClipsCounters = CacheCounters()
    private var nodeGraphCounters = CacheCounters()
    private var collisionProxyCounters = CacheCounters()

    init(device: MTLDevice, locator: AssetLocator = BundleAssetLocator(), io: AssetIO = DefaultAssetIO()) {
        self.device = device
        self.locator = locator
        self.io = io
    }

    func getOrLoadMeshGPU(resource: RenderMeshResource, variant: MeshGPUVariant) -> MeshGPU? {
        let key = MeshGPUKey(resource: resource, variant: variant)
        if let cached = meshGpuCache[key] { meshGpuCounters.hits += 1; return cached }
        if meshGpuFailed.contains(key) { meshGpuCounters.failures += 1; return nil }
        meshGpuCounters.misses += 1

        let loaded: MeshGPU? = loadMeshGPU(resource: resource, variant: variant)
        if let loaded {
            meshGpuCache[key] = loaded
            return loaded
        } else {
            meshGpuFailed.insert(key)
            meshGpuCounters.failures += 1
            return nil
        }
    }

    /// Register (or replace) an in-memory mesh for `RenderMeshResource.fbx(name:)`.
    /// This invalidates any cached GPU buffers for that key.
    func setFbxMesh(name: String, mesh: FBXMeshExtractor.MeshData) {
        fbxMeshes[name] = mesh
        let key = MeshGPUKey(resource: .fbx(name: name), variant: .rigid)
        meshGpuCache[key] = nil
        meshGpuFailed.remove(key)
    }

    /// Register (or replace) an in-memory SKINNED mesh for `RenderMeshResource.fbx(name:)`.
    /// This invalidates any cached GPU buffers for the `.skinned` variant.
    func setFbxSkinnedMesh(name: String, mesh: FBXSkinningExtractor.SkinnedMeshData) {
        fbxSkinnedMeshes[name] = mesh
        let key = MeshGPUKey(resource: .fbx(name: name), variant: .skinned)
        meshGpuCache[key] = nil
        meshGpuFailed.remove(key)
    }

    /// Register (or replace) a minimal imported skeletal asset.
    ///
    /// Phase 1 scope:
    /// - centralize imported skeleton + per-mesh skinning facts for MotionEditor
    /// - keep existing `.fbx(name:)` GPU mesh identity unchanged
    func setImportedSkeletonAsset(_ asset: ImportedSkeletonAssetFacts) {
        if let previous = importedSkeletonAssets[asset.handle] {
            for entry in previous.meshEntries {
                if importedSkeletonAssetHandleByMeshResource[entry.meshResource] == asset.handle {
                    importedSkeletonAssetHandleByMeshResource.removeValue(forKey: entry.meshResource)
                }
            }
            for resource in previous.skinningByMeshResource.keys {
                if importedSkeletonAssetHandleByMeshResource[resource] == asset.handle {
                    importedSkeletonAssetHandleByMeshResource.removeValue(forKey: resource)
                }
            }
        }
        if let previousRuntime = runtimeSkeletalAssets[asset.handle] {
            for entry in previousRuntime.meshEntries {
                if runtimeSkeletalAssetHandleByMeshResource[entry.meshResource] == asset.handle {
                    runtimeSkeletalAssetHandleByMeshResource.removeValue(forKey: entry.meshResource)
                }
            }
            for resource in previousRuntime.skinningByMeshResource.keys {
                if runtimeSkeletalAssetHandleByMeshResource[resource] == asset.handle {
                    runtimeSkeletalAssetHandleByMeshResource.removeValue(forKey: resource)
                }
            }
        }

        importedSkeletonAssets[asset.handle] = asset
        runtimeSkeletalAssets[asset.handle] = RuntimeSkeletalAssetFacts(imported: asset)
        for entry in asset.meshEntries {
            importedSkeletonAssetHandleByMeshResource[entry.meshResource] = asset.handle
            runtimeSkeletalAssetHandleByMeshResource[entry.meshResource] = asset.handle
        }
        for resource in asset.skinningByMeshResource.keys {
            importedSkeletonAssetHandleByMeshResource[resource] = asset.handle
            runtimeSkeletalAssetHandleByMeshResource[resource] = asset.handle
        }
    }

    func removeImportedSkeletonAsset(handle: ImportedSkeletonAssetHandle) {
        guard let previous = importedSkeletonAssets.removeValue(forKey: handle) else { return }
        for entry in previous.meshEntries {
            if importedSkeletonAssetHandleByMeshResource[entry.meshResource] == handle {
                importedSkeletonAssetHandleByMeshResource.removeValue(forKey: entry.meshResource)
            }
        }
        for resource in previous.skinningByMeshResource.keys {
            if importedSkeletonAssetHandleByMeshResource[resource] == handle {
                importedSkeletonAssetHandleByMeshResource.removeValue(forKey: resource)
            }
        }
        if let previousRuntime = runtimeSkeletalAssets.removeValue(forKey: handle) {
            for entry in previousRuntime.meshEntries {
                if runtimeSkeletalAssetHandleByMeshResource[entry.meshResource] == handle {
                    runtimeSkeletalAssetHandleByMeshResource.removeValue(forKey: entry.meshResource)
                }
            }
            for resource in previousRuntime.skinningByMeshResource.keys {
                if runtimeSkeletalAssetHandleByMeshResource[resource] == handle {
                    runtimeSkeletalAssetHandleByMeshResource.removeValue(forKey: resource)
                }
            }
        }
    }

    func getImportedSkeletonAsset(handle: ImportedSkeletonAssetHandle) -> ImportedSkeletonAssetFacts? {
        importedSkeletonAssets[handle]
    }

    func getImportedSkeletonAssetHandle(for meshResource: RenderMeshResource) -> ImportedSkeletonAssetHandle? {
        importedSkeletonAssetHandleByMeshResource[meshResource]
    }

    func getImportedSkeletonDebugFacts(handle: ImportedSkeletonAssetHandle) -> ImportedSkeletonDebugFacts? {
        importedSkeletonAssets[handle]?.skeletonDebug
    }

    func getImportedSkeletonDebugFacts(for meshResource: RenderMeshResource) -> ImportedSkeletonDebugFacts? {
        guard let handle = importedSkeletonAssetHandleByMeshResource[meshResource] else { return nil }
        return importedSkeletonAssets[handle]?.skeletonDebug
    }

    private func makeRuntimeSkeletonDebugFactsAdaptedToMesh(
        skeleton: RuntimeSkeletonFacts,
        skin: RuntimeMeshSkinningFacts
    ) -> ImportedSkeletonDebugFacts? {
        let jointCount = skeleton.jointParents.count
        guard jointCount > 0,
              skeleton.jointBindGlobalsModel.count == jointCount,
              skeleton.jointBindPositionsModel.count == jointCount,
              skin.jointParents.count == jointCount,
              skin.inverseBindMatrices.count == jointCount,
              skin.jointMatricesRestPose.count == jointCount else {
            return nil
        }

        let jointBindGlobalsModel: [simd_float4x4] = skeleton.jointBindGlobalsModel.map { bindGlobal in
            skin.assetToMeshBindTransform * bindGlobal
        }
        let jointBindPositionsModel: [SIMD3<Float>] = jointBindGlobalsModel.map { m in
            SIMD3<Float>(m.columns.3.x, m.columns.3.y, m.columns.3.z)
        }
        let jointNodes: [Int] = (skeleton.jointNodes.count == jointCount)
            ? skeleton.jointNodes
            : Array(0..<jointCount)

        return GltfSkeletonDebugLoader.SkeletonDebugData(
            jointNodes: jointNodes,
            jointParents: skeleton.jointParents,
            jointBindPositionsModel: jointBindPositionsModel,
            jointBindGlobalsModel: jointBindGlobalsModel,
            inverseBindMatrices: skin.inverseBindMatrices,
            jointMatricesRestPose: skin.jointMatricesRestPose
        )
    }

    func getImportedSkeletonDebugFactsAdaptedToMesh(for meshResource: RenderMeshResource) -> ImportedSkeletonDebugFacts? {
        guard let handle = importedSkeletonAssetHandleByMeshResource[meshResource],
              let asset = importedSkeletonAssets[handle],
              let skinFacts = asset.skinningFacts(for: meshResource) else { return nil }
        return makeRuntimeSkeletonDebugFactsAdaptedToMesh(
            skeleton: RuntimeSkeletonFacts(debugFacts: asset.skeletonDebug),
            skin: RuntimeMeshSkinningFacts(importedSkinning: skinFacts.skinning)
        )
    }

    func getImportedMeshEntries(handle: ImportedSkeletonAssetHandle) -> [ImportedSkeletonAssetMeshEntry] {
        importedSkeletonAssets[handle]?.meshEntries ?? []
    }

    func getImportedMeshSkinningFacts(
        handle: ImportedSkeletonAssetHandle,
        meshResource: RenderMeshResource
    ) -> ImportedMeshSkinningFacts? {
        importedSkeletonAssets[handle]?.skinningFacts(for: meshResource)
    }

    func getImportedMeshSkinningFacts(for meshResource: RenderMeshResource) -> ImportedMeshSkinningFacts? {
        guard let handle = importedSkeletonAssetHandleByMeshResource[meshResource] else { return nil }
        return importedSkeletonAssets[handle]?.skinningFacts(for: meshResource)
    }

    private func runtimeSkeletalAssetHandleForGlb(name: String) -> RuntimeSkeletalAssetHandle {
        RuntimeSkeletalAssetHandle(rawValue: "glb:\(name)")
    }

    private func buildRuntimeSkeletalAssetFactsForGlb(name: String) -> RuntimeSkeletalAssetFacts? {
        guard let skeletonDebug = getOrLoadSkeletonDebugData(resourceName: name),
              let skinning = getOrLoadSkinningData(resourceName: name),
              let glb = getOrLoadGlbChunks(resourceName: name),
              let catalog = GltfSubmeshCatalog.load(
                glb: glb,
                assetName: name,
                debugName: "\(name).glb"
              ) else {
            return nil
        }
        let jointCount = skeletonDebug.jointParents.count
        guard jointCount > 0,
              skeletonDebug.jointBindGlobalsModel.count == jointCount,
              skinning.inverseBindMatrices.count == jointCount,
              skinning.jointMatricesRestPose.count == jointCount,
              !catalog.entries.isEmpty else {
            return nil
        }

        let legacyMergedResource: RenderMeshResource = .glb(name: name)
        let handle = runtimeSkeletalAssetHandleForGlb(name: name)
        let meshEntries: [RuntimeSkeletalAssetMeshEntry] = catalog.entries.map { entry in
            RuntimeSkeletalAssetMeshEntry(
                meshName: entry.displayName,
                meshResource: entry.meshResource,
                modelGlobal: entry.modelGlobal
            )
        }
        var skinningByMeshResource: [RenderMeshResource: RuntimeMeshSkinningFacts] = [:]
        skinningByMeshResource.reserveCapacity(catalog.entries.count + 1)

        // Freeze the legacy merged GLB alias as a compatibility entry for older renderer/game-scene
        // callers that still address the asset as `.glb(name:)`. MotionEditor Phase 5 should stay on
        // the explicit `.glbSubmesh(...)` character->meshEntries[] path instead of relying on this alias.
        skinningByMeshResource[legacyMergedResource] = RuntimeMeshSkinningFacts(
            gltfSkinning: skinning,
            skeletonDebug: skeletonDebug
        )
        for entry in catalog.entries {
            skinningByMeshResource[entry.meshResource] = RuntimeMeshSkinningFacts(
                gltfSkinning: skinning,
                skeletonDebug: skeletonDebug,
                meshModelGlobal: entry.modelGlobal
            )
        }

        return RuntimeSkeletalAssetFacts(
            handle: handle,
            skeleton: RuntimeSkeletonFacts(debugFacts: skeletonDebug),
            // Phase 2:
            // - asset-level skeleton truth stays singular
            // - each GLB submesh gets its own runtime mesh entry + mesh-space skinning facts
            // - the old `.glb(name:)` identity remains only as a compatibility alias in `skinningByMeshResource`
            meshEntries: meshEntries,
            skinningByMeshResource: skinningByMeshResource
        )
    }

    private func runtimeGlbSkinningFacts(
        in asset: RuntimeSkeletalAssetFacts,
        for meshResource: RenderMeshResource
    ) -> RuntimeMeshSkinningFacts? {
        if let exact = asset.skinningFacts(for: meshResource) {
            return exact
        }
        guard let legacy = meshResource.legacyMergedGlbResource,
              legacy != meshResource else {
            return nil
        }
        return asset.skinningFacts(for: legacy)
    }

    func getRuntimeSkeletalAssetHandle(for meshResource: RenderMeshResource) -> RuntimeSkeletalAssetHandle? {
        if let handle = runtimeSkeletalAssetHandleByMeshResource[meshResource] {
            return handle
        }
        guard let name = meshResource.glbAssetName else { return nil }
        let handle = runtimeSkeletalAssetHandleForGlb(name: name)
        runtimeSkeletalAssetHandleByMeshResource[meshResource] = handle
        if let legacy = meshResource.legacyMergedGlbResource {
            runtimeSkeletalAssetHandleByMeshResource[legacy] = handle
        }
        return handle
    }

    func getOrLoadRuntimeSkeletalAsset(handle: RuntimeSkeletalAssetHandle) -> RuntimeSkeletalAssetFacts? {
        if let cached = runtimeSkeletalAssets[handle] {
            return cached
        }
        let prefix = "glb:"
        guard handle.rawValue.hasPrefix(prefix) else {
            return nil
        }
        let name = String(handle.rawValue.dropFirst(prefix.count))
        guard !name.isEmpty,
              let built = buildRuntimeSkeletalAssetFactsForGlb(name: name) else {
            return nil
        }
        runtimeSkeletalAssets[handle] = built
        for entry in built.meshEntries {
            runtimeSkeletalAssetHandleByMeshResource[entry.meshResource] = handle
        }
        for resource in built.skinningByMeshResource.keys {
            runtimeSkeletalAssetHandleByMeshResource[resource] = handle
        }
        return built
    }

    func getOrLoadRuntimeSkeletalAsset(for meshResource: RenderMeshResource) -> RuntimeSkeletalAssetFacts? {
        guard let handle = getRuntimeSkeletalAssetHandle(for: meshResource) else { return nil }
        return getOrLoadRuntimeSkeletalAsset(handle: handle)
    }

    func getOrLoadRuntimeSkeletonDebugFactsAdaptedToMesh(for meshResource: RenderMeshResource) -> ImportedSkeletonDebugFacts? {
        guard let asset = getOrLoadRuntimeSkeletalAsset(for: meshResource),
              let skin = runtimeGlbSkinningFacts(in: asset, for: meshResource) else {
            return nil
        }
        return makeRuntimeSkeletonDebugFactsAdaptedToMesh(
            skeleton: asset.skeleton,
            skin: skin
        )
    }

    func getOrLoadRuntimeMeshSkinningFacts(for meshResource: RenderMeshResource) -> RuntimeMeshSkinningFacts? {
        guard let asset = getOrLoadRuntimeSkeletalAsset(for: meshResource) else { return nil }
        return runtimeGlbSkinningFacts(in: asset, for: meshResource)
    }

    /// Load a raw asset blob (Data) via locator + IO and cache it.
    /// Phase B: Bundle-only lookup; future phases may add local/remote sources under `AssetLocator/AssetIO`.
    func getOrLoadBlob(name: String, ext: String) -> Data? {
        let key = AssetBlobKey(name: name, ext: ext)
        if let cached = blobCache[key] { blobCounters.hits += 1; return cached }
        if blobFailed.contains(key) { blobCounters.failures += 1; return nil }
        blobCounters.misses += 1

        guard let url = locator.urlForBundleResource(name: name, ext: ext) else {
            blobFailed.insert(key)
            blobCounters.failures += 1
            return nil
        }
        do {
            let data = try io.readData(url: url)
            blobCache[key] = data
            return data
        } catch {
            blobFailed.insert(key)
            blobCounters.failures += 1
            return nil
        }
    }

    /// Parse and cache GLB chunks (JSON + optional BIN).
    /// This ensures `GlbParser.parse` runs at most once per resourceName for subsequent derived resources.
    func getOrLoadGlbChunks(resourceName: String) -> GlbParser.Glb? {
        if let cached = glbChunksCache[resourceName] { glbChunksCounters.hits += 1; return cached }
        if glbChunksFailed.contains(resourceName) { glbChunksCounters.failures += 1; return nil }
        glbChunksCounters.misses += 1

        guard let data = getOrLoadBlob(name: resourceName, ext: "glb") else {
            glbChunksFailed.insert(resourceName)
            glbChunksCounters.failures += 1
            return nil
        }
        do {
            let glb = try GlbParser.parse(data)
            glbChunksCache[resourceName] = glb
            return glb
        } catch {
            glbChunksFailed.insert(resourceName)
            glbChunksCounters.failures += 1
            return nil
        }
    }

    func getOrLoadSkeletonLines(resourceName: String) -> GltfSkeletonLoader.SkeletonLines? {
        if let cached = skeletonLinesCache[resourceName] { skeletonLinesCounters.hits += 1; return cached }
        if skeletonLinesFailed.contains(resourceName) { skeletonLinesCounters.failures += 1; return nil }
        skeletonLinesCounters.misses += 1
        guard let glb = getOrLoadGlbChunks(resourceName: resourceName) else {
            skeletonLinesFailed.insert(resourceName)
            skeletonLinesCounters.failures += 1
            return nil
        }
        guard let loaded = GltfSkeletonLoader.loadSkeletonLinesFromGlb(glb: glb, debugName: "\(resourceName).glb") else {
            skeletonLinesFailed.insert(resourceName)
            skeletonLinesCounters.failures += 1
            return nil
        }
        skeletonLinesCache[resourceName] = loaded
        return loaded
    }

    func getOrLoadSkinningData(resourceName: String) -> GltfSkinningLoader.SkinningData? {
        if let cached = skinningDataCache[resourceName] { skinningDataCounters.hits += 1; return cached }
        if skinningDataFailed.contains(resourceName) { skinningDataCounters.failures += 1; return nil }
        skinningDataCounters.misses += 1
        guard let glb = getOrLoadGlbChunks(resourceName: resourceName) else {
            skinningDataFailed.insert(resourceName)
            skinningDataCounters.failures += 1
            return nil
        }
        guard let loaded = GltfSkinningLoader.loadSkinningDataFromGlb(glb: glb, debugName: "\(resourceName).glb") else {
            skinningDataFailed.insert(resourceName)
            skinningDataCounters.failures += 1
            return nil
        }
        skinningDataCache[resourceName] = loaded
        return loaded
    }

    func getOrLoadSkeletonDebugData(resourceName: String) -> GltfSkeletonDebugLoader.SkeletonDebugData? {
        if let cached = skeletonDebugCache[resourceName] { skeletonDebugCounters.hits += 1; return cached }
        if skeletonDebugFailed.contains(resourceName) { skeletonDebugCounters.failures += 1; return nil }
        skeletonDebugCounters.misses += 1
        guard let glb = getOrLoadGlbChunks(resourceName: resourceName) else {
            skeletonDebugFailed.insert(resourceName)
            skeletonDebugCounters.failures += 1
            return nil
        }
        guard let loaded = GltfSkeletonDebugLoader.loadSkeletonDebugDataFromGlb(glb: glb, debugName: "\(resourceName).glb") else {
            skeletonDebugFailed.insert(resourceName)
            skeletonDebugCounters.failures += 1
            return nil
        }
        skeletonDebugCache[resourceName] = loaded
        return loaded
    }

    func getOrLoadAnimationClips(resourceName: String) -> [GltfAnimationLoader.Clip]? {
        if let cached = animationClipsCache[resourceName] { animationClipsCounters.hits += 1; return cached }
        if animationClipsFailed.contains(resourceName) { animationClipsCounters.failures += 1; return nil }
        animationClipsCounters.misses += 1
        guard let glb = getOrLoadGlbChunks(resourceName: resourceName) else {
            animationClipsFailed.insert(resourceName)
            animationClipsCounters.failures += 1
            return nil
        }
        let clips = GltfAnimationLoader.loadAnimations(glb: glb, debugName: "\(resourceName).glb")
        if clips.isEmpty {
            animationClipsFailed.insert(resourceName)
            animationClipsCounters.failures += 1
            return nil
        }
        animationClipsCache[resourceName] = clips
        return clips
    }

    func getOrLoadNodeGraph(resourceName: String) -> GltfAnimationLoader.NodeGraph? {
        if let cached = nodeGraphCache[resourceName] { nodeGraphCounters.hits += 1; return cached }
        if nodeGraphFailed.contains(resourceName) { nodeGraphCounters.failures += 1; return nil }
        nodeGraphCounters.misses += 1
        guard let glb = getOrLoadGlbChunks(resourceName: resourceName) else {
            nodeGraphFailed.insert(resourceName)
            nodeGraphCounters.failures += 1
            return nil
        }
        guard let graph = GltfAnimationLoader.loadNodeGraph(glb: glb, debugName: "\(resourceName).glb") else {
            nodeGraphFailed.insert(resourceName)
            nodeGraphCounters.failures += 1
            return nil
        }
        nodeGraphCache[resourceName] = graph
        return graph
    }

    func getOrLoadCollisionProxies(resourceName: String, namePrefix: String = "COL_") -> [GltfCollisionProxyLoader.BoxProxy] {
        let key = CollisionProxyKey(resourceName: resourceName, namePrefix: namePrefix)
        if let cached = collisionProxyCache[key] { collisionProxyCounters.hits += 1; return cached }
        if collisionProxyFailed.contains(key) { collisionProxyCounters.failures += 1; return [] }
        collisionProxyCounters.misses += 1
        guard let glb = getOrLoadGlbChunks(resourceName: resourceName) else {
            collisionProxyFailed.insert(key)
            collisionProxyCounters.failures += 1
            return []
        }
        let proxies = GltfCollisionProxyLoader.loadBoxProxiesFromGlb(glb: glb, debugName: "\(resourceName).glb", namePrefix: namePrefix)
        if proxies.isEmpty {
            collisionProxyFailed.insert(key)
            collisionProxyCounters.failures += 1
            return []
        }
        collisionProxyCache[key] = proxies
        return proxies
    }

    func resetAllCaches() {
        meshGpuCache.removeAll(keepingCapacity: true)
        meshGpuFailed.removeAll(keepingCapacity: true)
        importedSkeletonAssets.removeAll(keepingCapacity: true)
        importedSkeletonAssetHandleByMeshResource.removeAll(keepingCapacity: true)
        runtimeSkeletalAssets.removeAll(keepingCapacity: true)
        runtimeSkeletalAssetHandleByMeshResource.removeAll(keepingCapacity: true)

        blobCache.removeAll(keepingCapacity: true)
        blobFailed.removeAll(keepingCapacity: true)

        glbChunksCache.removeAll(keepingCapacity: true)
        glbChunksFailed.removeAll(keepingCapacity: true)

        skeletonLinesCache.removeAll(keepingCapacity: true)
        skeletonLinesFailed.removeAll(keepingCapacity: true)

        skinningDataCache.removeAll(keepingCapacity: true)
        skinningDataFailed.removeAll(keepingCapacity: true)

        skeletonDebugCache.removeAll(keepingCapacity: true)
        skeletonDebugFailed.removeAll(keepingCapacity: true)

        animationClipsCache.removeAll(keepingCapacity: true)
        animationClipsFailed.removeAll(keepingCapacity: true)

        nodeGraphCache.removeAll(keepingCapacity: true)
        nodeGraphFailed.removeAll(keepingCapacity: true)

        collisionProxyCache.removeAll(keepingCapacity: true)
        collisionProxyFailed.removeAll(keepingCapacity: true)

        meshGpuCounters = CacheCounters()
        blobCounters = CacheCounters()
        glbChunksCounters = CacheCounters()
        skeletonLinesCounters = CacheCounters()
        skinningDataCounters = CacheCounters()
        skeletonDebugCounters = CacheCounters()
        animationClipsCounters = CacheCounters()
        nodeGraphCounters = CacheCounters()
        collisionProxyCounters = CacheCounters()
    }

    func statsSnapshot() -> StatsSnapshot {
        let meshBytes = meshGpuCache.values.reduce(0) { partial, m in
            partial + m.vertexBuffer.length + m.indexBuffer.length
        }
        let blobBytes = blobCache.values.reduce(0) { $0 + $1.count }
        let glbBytes = glbChunksCache.values.reduce(0) { partial, g in
            partial + g.json.count + (g.bin?.count ?? 0)
        }
        let collisionProxyBytes: Int = 0
        let skeletonLinesBytes: Int = 0
        let skinningDataBytes: Int = 0
        let skeletonDebugBytes: Int = 0
        let animationClipsBytes: Int = 0
        let nodeGraphBytes: Int = 0

        return StatsSnapshot(
            meshGpu: .init(hits: meshGpuCounters.hits,
                           misses: meshGpuCounters.misses,
                           failures: meshGpuCounters.failures,
                           entries: meshGpuCache.count,
                           failedKeys: meshGpuFailed.count,
                           estimatedBytes: meshBytes),
            blob: .init(hits: blobCounters.hits,
                        misses: blobCounters.misses,
                        failures: blobCounters.failures,
                        entries: blobCache.count,
                        failedKeys: blobFailed.count,
                        estimatedBytes: blobBytes),
            glbChunks: .init(hits: glbChunksCounters.hits,
                             misses: glbChunksCounters.misses,
                             failures: glbChunksCounters.failures,
                             entries: glbChunksCache.count,
                             failedKeys: glbChunksFailed.count,
                             estimatedBytes: glbBytes),
            skeletonLines: .init(hits: skeletonLinesCounters.hits,
                                 misses: skeletonLinesCounters.misses,
                                 failures: skeletonLinesCounters.failures,
                                 entries: skeletonLinesCache.count,
                                 failedKeys: skeletonLinesFailed.count,
                                 estimatedBytes: skeletonLinesBytes),
            skinningData: .init(hits: skinningDataCounters.hits,
                                misses: skinningDataCounters.misses,
                                failures: skinningDataCounters.failures,
                                entries: skinningDataCache.count,
                                failedKeys: skinningDataFailed.count,
                                estimatedBytes: skinningDataBytes),
            skeletonDebug: .init(hits: skeletonDebugCounters.hits,
                                 misses: skeletonDebugCounters.misses,
                                 failures: skeletonDebugCounters.failures,
                                 entries: skeletonDebugCache.count,
                                 failedKeys: skeletonDebugFailed.count,
                                 estimatedBytes: skeletonDebugBytes),
            animationClips: .init(hits: animationClipsCounters.hits,
                                  misses: animationClipsCounters.misses,
                                  failures: animationClipsCounters.failures,
                                  entries: animationClipsCache.count,
                                  failedKeys: animationClipsFailed.count,
                                  estimatedBytes: animationClipsBytes),
            nodeGraph: .init(hits: nodeGraphCounters.hits,
                             misses: nodeGraphCounters.misses,
                             failures: nodeGraphCounters.failures,
                             entries: nodeGraphCache.count,
                             failedKeys: nodeGraphFailed.count,
                             estimatedBytes: nodeGraphBytes),
            collisionProxies: .init(hits: collisionProxyCounters.hits,
                                    misses: collisionProxyCounters.misses,
                                    failures: collisionProxyCounters.failures,
                                    entries: collisionProxyCache.count,
                                    failedKeys: collisionProxyFailed.count,
                                    estimatedBytes: collisionProxyBytes)
        )
    }

    private func loadMeshGPU(resource: RenderMeshResource, variant: MeshGPUVariant) -> MeshGPU? {
        switch resource {
        case .obj(let name):
            // Bundle-only for now (Scheme C Phase 1). Future: use locator/io + shared parser.
            return Renderer.makeObjMesh(device: device, resourceName: name, resourceExtension: "obj")

        case .stl(let name):
            // Bundle-only for now (Scheme C Phase 1). Future: use locator/io + shared parser.
            return Renderer.makeStlMesh(device: device, resourceName: name, resourceExtension: "stl")

        case .glb(let name):
            return loadMergedGlbMeshGPU(
                resourceName: name,
                variant: variant,
                debugName: "\(name).glb",
                labelStem: "Mesh.GLB"
            )

        case .glbSubmesh(let key):
            return loadExactGlbSubmeshGPU(
                key: key,
                variant: variant,
                debugName: "\(key.debugIdentityLabel).glb",
                labelStem: "Mesh.GLB.Submesh"
            )

        case .fbx(let name):
            switch variant {
            case .rigid:
                guard let mesh = fbxMeshes[name] else { return nil }
                guard mesh.positions.count == mesh.normals.count, !mesh.positions.isEmpty else { return nil }

                let albedo = SIMD3<Float>(0.78, 0.78, 0.82) // neutral gray
                var vertices: [VertexPCN] = []
                vertices.reserveCapacity(mesh.positions.count)
                for i in 0..<mesh.positions.count {
                    vertices.append(VertexPCN(position: mesh.positions[i], color: albedo, normal: mesh.normals[i]))
                }
                return makeMeshBuffers(vertices: vertices, indices: mesh.indices,
                                       vertexLabel: "Mesh.FBX.Vertices", indexLabel: "Mesh.FBX.Indices")

            case .skinned:
                guard let mesh = fbxSkinnedMeshes[name] else { return nil }
                guard mesh.positions.count == mesh.normals.count,
                      mesh.positions.count == mesh.joints0.count,
                      mesh.positions.count == mesh.weights0.count,
                      !mesh.positions.isEmpty else { return nil }

                let albedo = SIMD3<Float>(0.78, 0.78, 0.82) // neutral gray
                var vertices: [VertexSkinned] = []
                vertices.reserveCapacity(mesh.positions.count)
                for i in 0..<mesh.positions.count {
                    vertices.append(VertexSkinned(position: mesh.positions[i],
                                                  color: albedo,
                                                  normal: mesh.normals[i],
                                                  joints0: mesh.joints0[i],
                                                  weights0: mesh.weights0[i]))
                }
                return makeMeshBuffersSkinned(vertices: vertices, indices: mesh.indices,
                                              vertexLabel: "Mesh.FBX.Skinned.Vertices", indexLabel: "Mesh.FBX.Skinned.Indices")
            }
        }
    }

    private func loadMergedGlbMeshGPU(
        resourceName: String,
        variant: MeshGPUVariant,
        debugName: String,
        labelStem: String
    ) -> MeshGPU? {
        guard let glb = getOrLoadGlbChunks(resourceName: resourceName) else { return nil }

        switch variant {
        case .rigid:
            guard let parsed = GltfMeshLoader.loadMergedTriangleMeshFromGlb(
                glb: glb,
                assetName: resourceName,
                debugName: debugName
            ) else { return nil }
            return makeGlbRigidMeshGPU(
                parsed: parsed,
                vertexLabel: "\(labelStem).Vertices",
                indexLabel: "\(labelStem).Indices"
            )

        case .skinned:
            guard let parsed = GltfSkinnedMeshLoader.loadMergedSkinnedTriangleMeshFromGlb(
                glb: glb,
                assetName: resourceName,
                debugName: debugName
            ) else { return nil }
            return makeGlbSkinnedMeshGPU(
                parsed: parsed,
                vertexLabel: "\(labelStem).Skinned.Vertices",
                indexLabel: "\(labelStem).Skinned.Indices"
            )
        }
    }

    private func loadExactGlbSubmeshGPU(
        key: RenderGlbSubmeshKey,
        variant: MeshGPUVariant,
        debugName: String,
        labelStem: String
    ) -> MeshGPU? {
        guard let glb = getOrLoadGlbChunks(resourceName: key.assetName) else { return nil }

        switch variant {
        case .rigid:
            guard let entry = GltfMeshLoader.loadTriangleMeshEntryFromGlb(
                glb: glb,
                assetName: key.assetName,
                key: key,
                debugName: debugName
            ) else { return nil }
            return makeGlbRigidMeshGPU(
                parsed: entry.meshData,
                vertexLabel: "\(labelStem).Vertices",
                indexLabel: "\(labelStem).Indices"
            )

        case .skinned:
            guard let entry = GltfSkinnedMeshLoader.loadSkinnedTriangleMeshEntryFromGlb(
                glb: glb,
                assetName: key.assetName,
                key: key,
                debugName: debugName
            ) else { return nil }
            return makeGlbSkinnedMeshGPU(
                parsed: entry.meshData,
                vertexLabel: "\(labelStem).Skinned.Vertices",
                indexLabel: "\(labelStem).Skinned.Indices"
            )
        }
    }

    private func makeGlbRigidMeshGPU(
        parsed: GltfMeshLoader.MeshData,
        vertexLabel: String,
        indexLabel: String
    ) -> MeshGPU? {
        let albedo = SIMD3<Float>(0.78, 0.78, 0.82) // neutral gray
        var vertices: [VertexPCN] = []
        vertices.reserveCapacity(parsed.positions.count)
        for i in 0..<parsed.positions.count {
            vertices.append(VertexPCN(position: parsed.positions[i], color: albedo, normal: parsed.normals[i]))
        }
        return makeMeshBuffers(vertices: vertices, indices: parsed.indices,
                               vertexLabel: vertexLabel, indexLabel: indexLabel)
    }

    private func makeGlbSkinnedMeshGPU(
        parsed: GltfSkinnedMeshLoader.SkinnedMeshData,
        vertexLabel: String,
        indexLabel: String
    ) -> MeshGPU? {
        let albedo = SIMD3<Float>(0.78, 0.78, 0.82) // neutral gray
        var vertices: [VertexSkinned] = []
        vertices.reserveCapacity(parsed.positions.count)
        for i in 0..<parsed.positions.count {
            vertices.append(VertexSkinned(position: parsed.positions[i],
                                          color: albedo,
                                          normal: parsed.normals[i],
                                          joints0: parsed.joints0[i],
                                          weights0: parsed.weights0[i]))
        }
        return makeMeshBuffersSkinned(vertices: vertices, indices: parsed.indices,
                                      vertexLabel: vertexLabel, indexLabel: indexLabel)
    }

    private func makeMeshBuffers(
        vertices: [VertexPCN],
        indices: [UInt32],
        vertexLabel: String,
        indexLabel: String
    ) -> MeshGPU? {
        guard let vb = device.makeBuffer(bytes: vertices,
                                         length: MemoryLayout<VertexPCN>.stride * vertices.count,
                                         options: []) else {
            return nil
        }
        vb.label = vertexLabel

        guard let ib = device.makeBuffer(bytes: indices,
                                         length: MemoryLayout<UInt32>.stride * indices.count,
                                         options: []) else {
            return nil
        }
        ib.label = indexLabel

        return MeshGPU(vertexBuffer: vb, indexBuffer: ib, indexCount: indices.count)
    }

    private func makeMeshBuffersSkinned(
        vertices: [VertexSkinned],
        indices: [UInt32],
        vertexLabel: String,
        indexLabel: String
    ) -> MeshGPU? {
        guard let vb = device.makeBuffer(bytes: vertices,
                                         length: MemoryLayout<VertexSkinned>.stride * vertices.count,
                                         options: []) else {
            return nil
        }
        vb.label = vertexLabel

        guard let ib = device.makeBuffer(bytes: indices,
                                         length: MemoryLayout<UInt32>.stride * indices.count,
                                         options: []) else {
            return nil
        }
        ib.label = indexLabel

        return MeshGPU(vertexBuffer: vb, indexBuffer: ib, indexCount: indices.count)
    }
}

