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

/// Centralized asset manager (Scheme C, Phase 1):
/// - Owns MeshGPU caching (replaces Renderer.meshCache / meshCacheSkinned).
/// - Bundle-only source for now, but IO/Locator are injected to reserve FS/remote extensions.
final class AssetManager {
    private let device: MTLDevice
    private let locator: AssetLocator
    private let io: AssetIO

    private var meshGpuCache: [MeshGPUKey: MeshGPU] = [:]
    private var meshGpuFailed: Set<MeshGPUKey> = []

    init(device: MTLDevice, locator: AssetLocator = BundleAssetLocator(), io: AssetIO = DefaultAssetIO()) {
        self.device = device
        self.locator = locator
        self.io = io
    }

    func getOrLoadMeshGPU(resource: RenderMeshResource, variant: MeshGPUVariant) -> MeshGPU? {
        let key = MeshGPUKey(resource: resource, variant: variant)
        if let cached = meshGpuCache[key] { return cached }
        if meshGpuFailed.contains(key) { return nil }

        let loaded: MeshGPU? = loadMeshGPU(resource: resource, variant: variant)
        if let loaded {
            meshGpuCache[key] = loaded
            return loaded
        } else {
            meshGpuFailed.insert(key)
            return nil
        }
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
            guard let url = locator.urlForBundleResource(name: name, ext: "glb") else { return nil }
            guard let data = try? io.readData(url: url) else { return nil }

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

