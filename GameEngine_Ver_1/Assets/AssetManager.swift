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

/// Centralized asset manager (Scheme C, Phase 1):
/// - Owns MeshGPU caching (replaces Renderer.meshCache / meshCacheSkinned).
/// - Bundle-only source for now, but IO/Locator are injected to reserve FS/remote extensions.
final class AssetManager {
    private let device: MTLDevice
    private let locator: AssetLocator
    private let io: AssetIO

    private var meshGpuCache: [MeshGPUKey: MeshGPU] = [:]
    private var meshGpuFailed: Set<MeshGPUKey> = []

    // GLB blob + chunk caches (Scheme C Phase B).
    private var blobCache: [AssetBlobKey: Data] = [:]
    private var blobFailed: Set<AssetBlobKey> = []

    private var glbChunksCache: [String: GlbParser.Glb] = [:]
    private var glbChunksFailed: Set<String> = []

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
    }

    private struct CacheCounters {
        var hits: Int = 0
        var misses: Int = 0
        var failures: Int = 0
    }

    private var meshGpuCounters = CacheCounters()
    private var blobCounters = CacheCounters()
    private var glbChunksCounters = CacheCounters()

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

    func statsSnapshot() -> StatsSnapshot {
        let meshBytes = meshGpuCache.values.reduce(0) { partial, m in
            partial + m.vertexBuffer.length + m.indexBuffer.length
        }
        let blobBytes = blobCache.values.reduce(0) { $0 + $1.count }
        let glbBytes = glbChunksCache.values.reduce(0) { partial, g in
            partial + g.json.count + (g.bin?.count ?? 0)
        }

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
                             estimatedBytes: glbBytes)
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
            guard let data = getOrLoadBlob(name: name, ext: "glb") else { return nil }

            switch variant {
            case .rigid:
                guard let parsed = GltfMeshLoader.loadMergedTriangleMeshFromGlb(data: data, debugName: "\(name).glb") else { return nil }
                let albedo = SIMD3<Float>(0.78, 0.78, 0.82) // neutral gray
                var vertices: [VertexPCN] = []
                vertices.reserveCapacity(parsed.positions.count)
                for i in 0..<parsed.positions.count {
                    vertices.append(VertexPCN(position: parsed.positions[i], color: albedo, normal: parsed.normals[i]))
                }
                return makeMeshBuffers(vertices: vertices, indices: parsed.indices,
                                       vertexLabel: "Mesh.GLB.Vertices", indexLabel: "Mesh.GLB.Indices")

            case .skinned:
                guard let parsed = GltfSkinnedMeshLoader.loadMergedSkinnedTriangleMeshFromGlb(data: data, debugName: "\(name).glb") else { return nil }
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
                                              vertexLabel: "Mesh.GLB.Skinned.Vertices", indexLabel: "Mesh.GLB.Skinned.Indices")
            }
        }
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

