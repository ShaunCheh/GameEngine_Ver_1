import Metal
import simd

// Shared mesh GPU buffer container.
// Used by both Renderer and the centralized AssetManager (Scheme C, Phase 1).
struct MeshGPU {
    var vertexBuffer: MTLBuffer
    var indexBuffer: MTLBuffer
    var indexCount: Int
}

// Non-skinned vertex.
struct VertexPCN {
    var position: SIMD3<Float>
    /// Base color / albedo (used by both unlit + lit).
    var color: SIMD3<Float>
    /// Vertex normal in MODEL space.
    var normal: SIMD3<Float>
}

/// Skinned vertex (Phase 0 skinning pipeline).
struct VertexSkinned {
    var position: SIMD3<Float>
    /// Base color / albedo (used by both unlit + lit).
    var color: SIMD3<Float>
    /// Vertex normal in MODEL space.
    var normal: SIMD3<Float>
    /// JOINTS_0 indices (4 bones), typically U8 in glTF.
    var joints0: SIMD4<UInt8>
    /// WEIGHTS_0 (4 weights).
    var weights0: SIMD4<Float>
}

