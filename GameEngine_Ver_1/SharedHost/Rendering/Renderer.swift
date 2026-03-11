import Foundation
import CoreGraphics
import MetalKit
import simd

/// Stable mesh identity for one renderable mesh/primitive instance inside a GLB asset.
///
/// Notes:
/// - `assetName` identifies the bundle GLB resource (for example `fbx-nier`).
/// - `meshIndex` / `primitiveIndex` identify the glTF geometry payload.
/// - `nodeIndex` is part of the key because one glTF mesh can be instanced by multiple nodes
///   with different placements, and MotionEditor must be able to address those instances separately.
struct RenderGlbSubmeshKey: Hashable, Equatable, CustomStringConvertible {
    var assetName: String
    var nodeIndex: Int
    var meshIndex: Int
    var primitiveIndex: Int

    var debugIdentityLabel: String {
        "\(assetName)#node\(nodeIndex)-mesh\(meshIndex)-prim\(primitiveIndex)"
    }

    var description: String { debugIdentityLabel }
}

/// Which mesh resource `Renderer` should load and draw.
enum RenderMeshResource: Hashable {
    case obj(name: String)
    case stl(name: String)
    /// Legacy merged glTF binary container.
    /// Kept as a compatibility alias for the current single-mesh GLB path.
    case glb(name: String)
    /// Stable GLB submesh identity used by the upcoming multi-mesh MotionEditor path.
    case glbSubmesh(RenderGlbSubmeshKey)
    /// In-memory mesh uploaded via `AssetManager` (used for FBX Phase 1 preview).
    case fbx(name: String)

    var glbAssetName: String? {
        switch self {
        case .glb(let name):
            return name
        case .glbSubmesh(let key):
            return key.assetName
        default:
            return nil
        }
    }

    var glbSubmeshKey: RenderGlbSubmeshKey? {
        guard case .glbSubmesh(let key) = self else { return nil }
        return key
    }

    /// Returns the legacy merged `.glb(name:)` alias for this GLB resource.
    /// MotionEditor should prefer `.glbSubmesh(...)`; this exists for older compatibility callers.
    /// Non-GLB resources return `nil`.
    var legacyMergedGlbResource: RenderMeshResource? {
        guard let assetName = glbAssetName else { return nil }
        return .glb(name: assetName)
    }

    var debugIdentityLabel: String {
        switch self {
        case .obj(let name):
            return "obj:\(name)"
        case .stl(let name):
            return "stl:\(name)"
        case .glb(let name):
            return "glb:\(name)"
        case .glbSubmesh(let key):
            return "glbSubmesh:\(key.debugIdentityLabel)"
        case .fbx(let name):
            return "fbx:\(name)"
        }
    }
}

/// How the main mesh should be shaded.
enum MeshShadingMode: Equatable {
    /// Use the vertex albedo (debug / pure colors), no lighting.
    case unlitVertexColor
    /// Lambert diffuse + ambient, using vertex normals.
    case litLambert
    /// Lambert diffuse + ambient, using per-fragment face normals.
    case flatLambert
    /// Sample a view-space normal driven MatCap texture, ignoring scene lights.
    case matcap
    /// Visualize view-space normals directly as RGB.
    case normalDebug
}

/// Skinning mode for a render item.
///
/// Phase 0 (XPBD ragdoll plan) starts with `.restPose` to validate the GPU skinning pipeline.
enum RenderSkinningMode: Equatable {
    case none
    /// Use the asset's rest-pose joint matrices (bind pose). This should visually match the non-skinned mesh.
    case restPose
}

/// Which axis of a rotation gizmo is active/hot.
enum RenderGizmoAxis: String, Equatable {
    case x
    case y
    case z
}

/// How the rotation gizmo should be oriented.
///
/// - local: oriented by the joint's local axes (from current joint global).
/// - screen: oriented to face the camera (billboard), using camera basis in MODEL space.
enum RenderGizmoFacingMode: String, Equatable {
    case local
    case screen
}

/// Debug skeleton rendering style for a render item.
enum RenderDebugSkeletonStyle: Equatable {
    /// Classic parent->child line segments.
    case lines
    /// 3D bone rods (capped cylinder) built from triangles.
    ///
    /// Parameters are in MODEL space (same space as `GltfSkeletonLoader` joint positions).
    case rods3D(radiusModel: Float, sides: Int, capped: Bool)
    /// 3D bone rods with joint spheres (triangles).
    ///
    /// Parameters are in MODEL space.
    case rods3DJointSpheres(
        rodRadiusModel: Float,
        rodSides: Int,
        /// Joint sphere radius = rodRadiusModel * sphereRadiusScale.
        sphereRadiusScale: Float,
        sphereSlices: Int,
        sphereStacks: Int
    )
    /// 3D bone rods with joint spheres, but rod/sphere radius is specified in WORLD space.
    ///
    /// This is useful when skeleton thickness must remain visually constant even if the mesh
    /// itself is uniformly scaled by the item's model matrix.
    case rods3DJointSpheresFixedWorld(
        rodRadiusWorld: Float,
        rodSides: Int,
        /// Joint sphere radius = rodRadiusWorld * sphereRadiusScale.
        sphereRadiusScale: Float,
        sphereSlices: Int,
        sphereStacks: Int
    )
    /// Blender-like octahedral bones (two pyramids connected at the base), built from triangles.
    ///
    /// Parameter is in MODEL space (same space as glTF joint positions).
    case octahedral3D(radiusModel: Float)
}

/// A single draw item for `Renderer`.
///
/// Notes:
/// - Scene owns the draw list (what to render + per-item transforms).
/// - Renderer owns the mesh cache (how to load GPU buffers for a given `RenderMeshResource`).
struct RenderItem {
    var mesh: RenderMeshResource
    var shading: MeshShadingMode
    var modelMatrix: simd_float4x4
    /// When true, discard back-facing triangles for the main mesh draw.
    var backfaceCullingEnabled: Bool
    var skinningMode: RenderSkinningMode
    /// Optional explicit skinning palette (MODEL space): `jointMatrix[j] = jointGlobalModel[j] * inverseBind[j]`.
    ///
    /// Phase 4: used when ragdoll drives the skinned mesh.
    var jointMatricesModel: [simd_float4x4]?
    /// Draw debug XYZ axes + billboard labels at the item's local origin.
    var debugDrawAxes: Bool
    /// Draw debug skeleton lines (parent joint -> child joint), if available for this mesh.
    var debugDrawSkeleton: Bool
    /// Debug skeleton style (only used when `debugDrawSkeleton == true`).
    var debugSkeletonStyle: RenderDebugSkeletonStyle
    /// Debug skeleton depth behavior (only used when `debugDrawSkeleton == true`).
    var debugSkeletonDepthMode: RenderLineDepthMode
    /// When true, this item's debug skeleton geometry participates in GPU picking.
    var debugSkeletonPickable: Bool
    /// Selected bone index (joint index). Used for debug highlight + gizmo.
    var debugSelectedSkeletonBone: Int?
    /// Gizmo target joint index (may differ from `debugSelectedSkeletonBone`).
    var debugSkeletonGizmoJointIndex: Int?
    /// Gizmo facing mode (screen billboard vs joint-local axes).
    var debugSkeletonGizmoFacingMode: RenderGizmoFacingMode
    /// When true, gizmo ring diameter is fixed in SCREEN pixels (not bone-length based).
    var debugSkeletonGizmoFixedSizeEnabled: Bool
    /// Desired gizmo ring diameter in SCREEN pixels (top-left viewport space).
    var debugSkeletonGizmoFixedDiameterPx: Float
    /// When true, gizmo ring radius is fixed in WORLD space and does not shrink with model scale.
    var debugSkeletonGizmoFixedWorldRadiusEnabled: Bool
    /// Desired gizmo ring radius in WORLD units.
    var debugSkeletonGizmoFixedWorldRadius: Float
    /// Hovered bone index (child joint index for the parent->child segment), used for debug highlight.
    var debugHoveredSkeletonBone: Int?
    /// Base skeleton color (used when not hovered/selected).
    var debugSkeletonBaseColor: SIMD3<Float>
    /// Hover highlight skeleton color.
    var debugSkeletonHoverColor: SIMD3<Float>
    /// Selected highlight skeleton color.
    var debugSkeletonSelectedColor: SIMD3<Float>
    /// When true and `debugSelectedSkeletonBone != nil`, draw a rotation gizmo overlay for that bone.
    var debugShowSkeletonRotationGizmo: Bool
    /// Gizmo axis currently hovered by the pointer (for highlighting).
    var debugGizmoHotAxis: RenderGizmoAxis?
    /// Gizmo axis currently being dragged (for highlighting/locking).
    var debugGizmoActiveAxis: RenderGizmoAxis?

    init(
        mesh: RenderMeshResource,
        shading: MeshShadingMode,
        modelMatrix: simd_float4x4,
        backfaceCullingEnabled: Bool = true,
        skinningMode: RenderSkinningMode = .none,
        jointMatricesModel: [simd_float4x4]? = nil,
        debugDrawAxes: Bool = false,
        debugDrawSkeleton: Bool = false,
        debugSkeletonStyle: RenderDebugSkeletonStyle = .lines,
        debugSkeletonDepthMode: RenderLineDepthMode = .overlay,
        debugSkeletonPickable: Bool = false,
        debugSelectedSkeletonBone: Int? = nil,
        debugSkeletonGizmoJointIndex: Int? = nil,
        debugSkeletonGizmoFacingMode: RenderGizmoFacingMode = .local,
        debugSkeletonGizmoFixedSizeEnabled: Bool = false,
        debugSkeletonGizmoFixedDiameterPx: Float = 160.0,
        debugSkeletonGizmoFixedWorldRadiusEnabled: Bool = false,
        debugSkeletonGizmoFixedWorldRadius: Float = 0.12,
        debugHoveredSkeletonBone: Int? = nil,
        debugSkeletonBaseColor: SIMD3<Float> = SIMD3<Float>(0, 1, 0),
        debugSkeletonHoverColor: SIMD3<Float> = SIMD3<Float>(0.10, 0.80, 1.0),
        debugSkeletonSelectedColor: SIMD3<Float> = SIMD3<Float>(1.0, 0.92, 0.10),
        debugShowSkeletonRotationGizmo: Bool = false,
        debugGizmoHotAxis: RenderGizmoAxis? = nil,
        debugGizmoActiveAxis: RenderGizmoAxis? = nil
    ) {
        self.mesh = mesh
        self.shading = shading
        self.modelMatrix = modelMatrix
        self.backfaceCullingEnabled = backfaceCullingEnabled
        self.skinningMode = skinningMode
        self.jointMatricesModel = jointMatricesModel
        self.debugDrawAxes = debugDrawAxes
        self.debugDrawSkeleton = debugDrawSkeleton
        self.debugSkeletonStyle = debugSkeletonStyle
        self.debugSkeletonDepthMode = debugSkeletonDepthMode
        self.debugSkeletonPickable = debugSkeletonPickable
        self.debugSelectedSkeletonBone = debugSelectedSkeletonBone
        self.debugSkeletonGizmoJointIndex = debugSkeletonGizmoJointIndex
        self.debugSkeletonGizmoFacingMode = debugSkeletonGizmoFacingMode
        self.debugSkeletonGizmoFixedSizeEnabled = debugSkeletonGizmoFixedSizeEnabled
        self.debugSkeletonGizmoFixedDiameterPx = debugSkeletonGizmoFixedDiameterPx
        self.debugSkeletonGizmoFixedWorldRadiusEnabled = debugSkeletonGizmoFixedWorldRadiusEnabled
        self.debugSkeletonGizmoFixedWorldRadius = debugSkeletonGizmoFixedWorldRadius
        self.debugHoveredSkeletonBone = debugHoveredSkeletonBone
        self.debugSkeletonBaseColor = debugSkeletonBaseColor
        self.debugSkeletonHoverColor = debugSkeletonHoverColor
        self.debugSkeletonSelectedColor = debugSkeletonSelectedColor
        self.debugShowSkeletonRotationGizmo = debugShowSkeletonRotationGizmo
        self.debugGizmoHotAxis = debugGizmoHotAxis
        self.debugGizmoActiveAxis = debugGizmoActiveAxis
    }
}

/// A request to pick a renderer entity at a given window pixel position (top-left origin).
struct RenderPickRequest: Equatable {
    enum Kind: Equatable {
        case click
        case hover
    }
    var positionPxTopLeft: CGPoint
    /// Debug-only correlation id (typically `RawInputSnapshot.serial`).
    /// Used to diagnose async pick ordering / overwrite issues.
    var debugSerial: UInt64
    var kind: Kind
}

/// Result of a completed pick request.
struct RenderPickResult: Equatable {
    enum Kind: Equatable {
        case click
        case hover
    }
    var mesh: RenderMeshResource
    var jointIndex: Int
    /// Correlates back to the originating request.
    var debugSerial: UInt64
    var kind: Kind

    // Debug: raw packed RGB (24-bit) and alpha values for center pixel.
    // - `TopLeft`: read at yTop (no flip) which matches window top-left pixel coords.
    // - `MetalFlipped`: read at yMetal (H-1-yTop), for debugging only.
    // - `Chosen`: currently uses TopLeft convention.
    //
    // Miss/hit is encoded via ALPHA:
    // - miss: cleared to (0,0,0,0) => alpha=0
    // - hit: `fragment_main` outputs alpha=1 => alpha=255
    var packedTopLeft: UInt32
    var packedMetalFlipped: UInt32
    var packedChosen: UInt32
    var alphaTopLeft: UInt8
    var alphaMetalFlipped: UInt8
    var alphaChosen: UInt8
}

final class Renderer {
    // MARK: - Types

    /// Maximum number of joints supported by the skinning palette (planned).
    ///
    /// Note:
    /// - Current active `.glb` asset (`fbx-nier`) uses 198 joints and `JOINTS_0` is U8 (componentType=5121),
    ///   so 256 is a safe upper bound for the initial GPU skinning implementation.
    private static let maxSkinJoints: Int = 256

    private struct Uniforms {
        var mvp: simd_float4x4
    }

    private struct MeshUniformsLit {
        var mvp: simd_float4x4
        var modelView: simd_float4x4
        /// Transforms MODEL-space normals into VIEW space.
        var normalMatrix: simd_float3x3
    }

    private struct UIUniforms {
        var viewportSizePx: SIMD2<Float>
    }

    private struct OutlineUniforms {
        /// (1 / width, 1 / height) in pixels.
        var invTexSize: SIMD2<Float>
        var thicknessPx: UInt32
        var color: SIMD3<Float>
        var _pad: UInt32
    }

    // MARK: - Core

    private let device: MTLDevice
    private let queue: MTLCommandQueue
    private weak var view: MTKView?
    private let viewports: ViewportSystem
    private let assets: AssetManager

    // MARK: - GPU resources

    private let pipelineUnlit: MTLRenderPipelineState
    private let pipelineLit: MTLRenderPipelineState
    private let pipelineFlatLit: MTLRenderPipelineState
    private let pipelineMatcap: MTLRenderPipelineState
    private let pipelineNormalDebug: MTLRenderPipelineState
    private let pipelineUnlitSkinned: MTLRenderPipelineState
    private let pipelineLitSkinned: MTLRenderPipelineState
    private let pipelineFlatLitSkinned: MTLRenderPipelineState
    private let pipelineMatcapSkinned: MTLRenderPipelineState
    private let pipelineNormalDebugSkinned: MTLRenderPipelineState
    private let pipelineUI: MTLRenderPipelineState
    /// Single-sample overlay pipelines (draw directly into `drawable.texture`).
    ///
    /// Used for overlays that need their own depth buffer (e.g. 3D skeleton rods that must be
    /// visible through meshes yet self-occlude correctly).
    private let pipelineLit1x: MTLRenderPipelineState
    private let pipelineUnlit1x: MTLRenderPipelineState
    private let pipelineUI1x: MTLRenderPipelineState
    private let samplerUI: MTLSamplerState
    private let samplerMatcap: MTLSamplerState
    private let defaultMatcapTexture: MTLTexture
    private let depthStateMesh: MTLDepthStencilState
    private let depthStateLines: MTLDepthStencilState
    /// Debug line depth state: depth test enabled, no depth writes.
    /// This ensures debug lines are occluded by the mesh where appropriate.
    private let depthStateGrid: MTLDepthStencilState
    /// Debug overlay depth state: always draw on top, no depth writes.
    private let depthStateOverlayLines: MTLDepthStencilState
    /// Debug overlay solids depth state: depth test enabled, depth writes enabled.
    /// Used with a cleared overlay depth buffer so solids self-occlude.
    private let depthStateOverlaySolids: MTLDepthStencilState

    /// Single-sample depth texture for the overlay solids pass.
    private var overlayDepthTexture1x: MTLTexture? = nil
    private var overlayDepthTexture1xWidth: Int = 0
    private var overlayDepthTexture1xHeight: Int = 0

    // MARK: - GPU picking (skeleton)

    private let pipelinePickId: MTLRenderPipelineState
    private let depthStatePick: MTLDepthStencilState
    private var pickIdTexture: MTLTexture? = nil
    private var pickDepthTexture: MTLTexture? = nil
    private var pickTexWidth: Int = 0
    private var pickTexHeight: Int = 0
    private var pickReadbackBuffer: MTLBuffer? = nil
    // Pending pick requests. We process at most 1 request per frame to limit GPU/CPU overhead.
    // Hover requests are coalesced (latest wins). Click requests are kept (latest click wins).
    private var pendingPickRequests: [RenderPickRequest] = []
    private let pickResultLock = NSLock()
    private var latestPickResults: [RenderPickResult] = []

#if DEBUG
    private var pickDebugLogRemaining: Int = 40

    // MARK: - Screen-space outline (mesh selection)

    private let pipelineMask: MTLRenderPipelineState
    private let pipelineOutline: MTLRenderPipelineState
    private let pipelineOutline1x: MTLRenderPipelineState
    private let samplerOutline: MTLSamplerState

    private var outlineMaskTexture: MTLTexture? = nil
    private var outlineMaskTexWidth: Int = 0
    private var outlineMaskTexHeight: Int = 0
    private var gizmoDebugLogRemaining: Int = 40
#endif

    private let fallbackMesh: MeshGPU
    
    // Dynamic lighting uniforms (per pass).
    //
    // Why a ring buffer?
    // - We can render multiple passes per frame (main + menu preview sub-rects).
    // - Each pass can have a different camera, so lighting must be converted to VIEW space per pass.
    // - If we overwrite a single shared buffer region, earlier draw calls may read the *latest* data.
    // - Fix: triple-buffered ring + per-pass offsets, same pattern as dynamic line/UI streaming.
    private var dynamicLightingUniformBuffers: [MTLBuffer?] = [nil, nil, nil] // 3-frame ring
    private var dynamicLightingWriteHeadBytes: Int = 0
    
    // Dynamic line vertex streaming (grid / axes labels / skeleton debug).
    // NOTE: `setVertexBytes` has a hard 4KB limit; large line vertex arrays must use a buffer.
    //
    // IMPORTANT:
    // - We may emit multiple line draw calls per frame (grid + axes + skeleton).
    // - If we always upload into the SAME buffer region (offset=0), later uploads can overwrite earlier data
    //   before the GPU consumes it, causing "draw call executed but nothing visible".
    // - Fix: use a small ring buffer (triple-buffered) and allocate per-draw offsets within the buffer.
    private var dynamicLineVertexBuffers: [MTLBuffer?] = [nil, nil, nil] // 3-frame ring
    private var dynamicLineFrameIndex: Int = 0
    private var dynamicLineWriteHeadBytes: Int = 0

    // Dynamic skinning palette streaming (jointMatrices uploaded per draw).
    private var dynamicSkinPaletteBuffers: [MTLBuffer?] = [nil, nil, nil] // 3-frame ring
    private var dynamicSkinWriteHeadBytes: Int = 0

    // Dynamic UI streaming (triangle vertices + indices).
    private var dynamicUIVertexBuffers: [MTLBuffer?] = [nil, nil, nil] // 3-frame ring
    private var dynamicUIIndexBuffers: [MTLBuffer?] = [nil, nil, nil]  // 3-frame ring
    private var dynamicUIVertexWriteHeadBytes: Int = 0
    private var dynamicUIIndexWriteHeadBytes: Int = 0

#if DEBUG
    // Render debug logs are throttled to avoid console spam.
    private var renderDebugLogRemaining: Int = 40
    private var didLogFirstSuccessfulFrame: Bool = false
#endif

    init(
        mtkView: MTKView,
        viewports: ViewportSystem,
        assets: AssetManager
    ) {
        self.view = mtkView
        self.viewports = viewports
        self.assets = assets
        guard let device = mtkView.device else {
            fatalError("MTKView.device must be set before creating Renderer")
        }
        self.device = device
        guard let q = device.makeCommandQueue() else {
            fatalError("Failed to create MTLCommandQueue")
        }
        self.queue = q
        let fallback = Self.makeCubeMesh(device: device)
        self.fallbackMesh = MeshGPU(vertexBuffer: fallback.vertexBuffer, indexBuffer: fallback.indexBuffer, indexCount: fallback.indexCount)

        self.depthStateMesh = Self.makeDepthState(device: device)
        // Lines should not write depth; otherwise they can block other lines at the same depth.
        self.depthStateLines = Self.makeDepthState(device: device, compare: .lessEqual, writeEnabled: false)
        // Debug lines: keep depth testing, but do not write depth.
        self.depthStateGrid = Self.makeDepthState(device: device, compare: .lessEqual, writeEnabled: false)
        // Debug overlay: always pass depth test, no depth writes.
        self.depthStateOverlayLines = Self.makeDepthState(device: device, compare: .always, writeEnabled: false)
        // Debug overlay solids: normal depth testing + depth writes.
        // Used with a separate cleared depth buffer so solids self-occlude.
        self.depthStateOverlaySolids = Self.makeDepthState(device: device, compare: .lessEqual, writeEnabled: true)
        let vdPCN = Self.makeVertexDescriptorPCN()
        let vdSkinned = Self.makeVertexDescriptorSkinned()
        let vdUI = Self.makeVertexDescriptorUI()

        self.pipelineUnlit = Self.makePipeline(
            device: device,
            view: mtkView,
            vertexFnName: "vertex_main",
            fragmentFnName: "fragment_main",
            vertexDescriptor: vdPCN,
            label: "Pipeline.UnlitVertexColor"
        )
        self.pipelineLit = Self.makePipeline(
            device: device,
            view: mtkView,
            vertexFnName: "vertex_lit",
            fragmentFnName: "fragment_lit",
            vertexDescriptor: vdPCN,
            label: "Pipeline.LitLambert"
        )
        self.pipelineFlatLit = Self.makePipeline(
            device: device,
            view: mtkView,
            vertexFnName: "vertex_lit",
            fragmentFnName: "fragment_flat_lit",
            vertexDescriptor: vdPCN,
            label: "Pipeline.FlatLambert"
        )
        self.pipelineMatcap = Self.makePipeline(
            device: device,
            view: mtkView,
            vertexFnName: "vertex_lit",
            fragmentFnName: "fragment_matcap",
            vertexDescriptor: vdPCN,
            label: "Pipeline.MatCap"
        )
        self.pipelineNormalDebug = Self.makePipeline(
            device: device,
            view: mtkView,
            vertexFnName: "vertex_lit",
            fragmentFnName: "fragment_normal_debug",
            vertexDescriptor: vdPCN,
            label: "Pipeline.NormalDebug"
        )
        self.pipelineUnlitSkinned = Self.makePipeline(
            device: device,
            view: mtkView,
            vertexFnName: "vertex_main_skinned",
            fragmentFnName: "fragment_main",
            vertexDescriptor: vdSkinned,
            label: "Pipeline.UnlitVertexColor.Skinned"
        )
        self.pipelineLitSkinned = Self.makePipeline(
            device: device,
            view: mtkView,
            vertexFnName: "vertex_lit_skinned",
            fragmentFnName: "fragment_lit",
            vertexDescriptor: vdSkinned,
            label: "Pipeline.LitLambert.Skinned"
        )
        self.pipelineFlatLitSkinned = Self.makePipeline(
            device: device,
            view: mtkView,
            vertexFnName: "vertex_lit_skinned",
            fragmentFnName: "fragment_flat_lit",
            vertexDescriptor: vdSkinned,
            label: "Pipeline.FlatLambert.Skinned"
        )
        self.pipelineMatcapSkinned = Self.makePipeline(
            device: device,
            view: mtkView,
            vertexFnName: "vertex_lit_skinned",
            fragmentFnName: "fragment_matcap",
            vertexDescriptor: vdSkinned,
            label: "Pipeline.MatCap.Skinned"
        )
        self.pipelineNormalDebugSkinned = Self.makePipeline(
            device: device,
            view: mtkView,
            vertexFnName: "vertex_lit_skinned",
            fragmentFnName: "fragment_normal_debug",
            vertexDescriptor: vdSkinned,
            label: "Pipeline.NormalDebug.Skinned"
        )

        self.pipelineUI = Self.makePipelineUI(
            device: device,
            view: mtkView,
            vertexFnName: "vertex_ui",
            fragmentFnName: "fragment_ui",
            vertexDescriptor: vdUI,
            label: "Pipeline.UI.Overlay"
        )

        // Single-sample overlay pipelines (render directly into drawable).
        self.pipelineUnlit1x = Self.makePipeline(
            device: device,
            view: mtkView,
            vertexFnName: "vertex_main",
            fragmentFnName: "fragment_main",
            vertexDescriptor: vdPCN,
            label: "Pipeline.UnlitVertexColor.Overlay1x",
            sampleCount: 1
        )
        self.pipelineLit1x = Self.makePipeline(
            device: device,
            view: mtkView,
            vertexFnName: "vertex_lit",
            fragmentFnName: "fragment_lit",
            vertexDescriptor: vdPCN,
            label: "Pipeline.LitLambert.Overlay1x",
            sampleCount: 1
        )
        self.pipelineUI1x = Self.makePipelineUI(
            device: device,
            view: mtkView,
            vertexFnName: "vertex_ui",
            fragmentFnName: "fragment_ui",
            vertexDescriptor: vdUI,
            label: "Pipeline.UI.Overlay1x",
            sampleCount: 1
        )

        // GPU picking: ID buffer (RGBA8) + depth (single-sample).
        self.pipelinePickId = Self.makePipelineExplicit(
            device: device,
            vertexFnName: "vertex_main",
            fragmentFnName: "fragment_main",
            vertexDescriptor: vdPCN,
            colorPixelFormat: .rgba8Unorm,
            depthPixelFormat: .depth32Float,
            sampleCount: 1,
            label: "Pipeline.PickId.RGBA8"
        )
        self.depthStatePick = Self.makeDepthState(device: device, compare: .lessEqual, writeEnabled: true)

        let sampDesc = MTLSamplerDescriptor()
        sampDesc.minFilter = .linear
        sampDesc.magFilter = .linear
        sampDesc.mipFilter = .notMipmapped
        sampDesc.sAddressMode = .clampToEdge
        sampDesc.tAddressMode = .clampToEdge
        guard let samp = device.makeSamplerState(descriptor: sampDesc) else {
            fatalError("Failed to create UI sampler")
        }
        self.samplerUI = samp
        guard let sampMatcap = device.makeSamplerState(descriptor: sampDesc) else {
            fatalError("Failed to create MatCap sampler")
        }
        self.samplerMatcap = sampMatcap
        self.defaultMatcapTexture = Self.makeDefaultMatcapTexture(device: device)

        // Screen-space outline pipelines:
        // - mask: render selected mesh into an offscreen RGBA8 mask (single-sample)
        // - outline: fullscreen overlay sampling the mask (MSAA + 1x variants)
        self.pipelineMask = Self.makePipelineExplicit(
            device: device,
            vertexFnName: "vertex_main",
            fragmentFnName: "fragment_mask",
            vertexDescriptor: vdPCN,
            colorPixelFormat: .rgba8Unorm,
            depthPixelFormat: .invalid,
            sampleCount: 1,
            label: "Pipeline.Outline.Mask.RGBA8"
        )

        let vdFS = MTLVertexDescriptor()
        self.pipelineOutline = Self.makePipelineUI(
            device: device,
            view: mtkView,
            vertexFnName: "vertex_fullscreen",
            fragmentFnName: "fragment_outline",
            vertexDescriptor: vdFS,
            label: "Pipeline.Outline.Overlay"
        )
        self.pipelineOutline1x = Self.makePipelineUI(
            device: device,
            view: mtkView,
            vertexFnName: "vertex_fullscreen",
            fragmentFnName: "fragment_outline",
            vertexDescriptor: vdFS,
            label: "Pipeline.Outline.Overlay1x",
            sampleCount: 1
        )

        let sampOutlineDesc = MTLSamplerDescriptor()
        sampOutlineDesc.minFilter = .nearest
        sampOutlineDesc.magFilter = .nearest
        sampOutlineDesc.mipFilter = .notMipmapped
        sampOutlineDesc.sAddressMode = .clampToEdge
        sampOutlineDesc.tAddressMode = .clampToEdge
        guard let sampOutline = device.makeSamplerState(descriptor: sampOutlineDesc) else {
            fatalError("Failed to create outline sampler")
        }
        self.samplerOutline = sampOutline
    }
    
    // MARK: - Dynamic buffer helpers
    
    @inline(__always)
    private static func alignUp(_ value: Int, _ alignment: Int) -> Int {
        precondition(alignment > 0 && (alignment & (alignment - 1)) == 0, "alignment must be power-of-two")
        return (value + (alignment - 1)) & ~(alignment - 1)
    }
    
    /// Reset ring-buffer write head for a new frame.
    private func beginDynamicLineStreamFrame() {
        dynamicLineFrameIndex = (dynamicLineFrameIndex + 1) % dynamicLineVertexBuffers.count
        dynamicLineWriteHeadBytes = 0
        dynamicSkinWriteHeadBytes = 0
        dynamicLightingWriteHeadBytes = 0
        dynamicUIVertexWriteHeadBytes = 0
        dynamicUIIndexWriteHeadBytes = 0
    }

    /// Reset joint-matrix upload ring-buffer write head for a new frame.
    private func beginDynamicSkinPaletteFrame() {
        // Uses the same 3-frame ring index as dynamic lines (`dynamicLineFrameIndex`).
        dynamicSkinWriteHeadBytes = 0
    }

    // MARK: - GPU picking API

    func requestPick(_ req: RenderPickRequest) {
        switch req.kind {
        case .hover:
            if let i = pendingPickRequests.lastIndex(where: { $0.kind == .hover }) {
                pendingPickRequests[i] = req
            } else {
                pendingPickRequests.append(req)
            }
        case .click:
            // Keep only the latest click to avoid applying stale clicks.
            pendingPickRequests.removeAll(where: { $0.kind == .click })
            pendingPickRequests.append(req)
        }
#if DEBUG
        if pickDebugLogRemaining > 0 {
            pickDebugLogRemaining -= 1
            print("[Pick] renderer.requestPick kind=\(req.kind) posPxTopLeft=\(req.positionPxTopLeft) serial=\(req.debugSerial) pending=\(pendingPickRequests.count)")
        }
#endif
    }

    func takeLatestPickResults() -> [RenderPickResult] {
        pickResultLock.lock()
        defer { pickResultLock.unlock() }
        if latestPickResults.isEmpty { return [] }
        let out = latestPickResults
        latestPickResults.removeAll(keepingCapacity: true)
        return out
    }

    private func getOrCreateOverlayDepthTexture1x(width: Int, height: Int, pixelFormat: MTLPixelFormat) -> MTLTexture? {
        guard width > 1, height > 1 else { return nil }
        guard pixelFormat != .invalid else { return nil }

        if let t = overlayDepthTexture1x,
           overlayDepthTexture1xWidth == width,
           overlayDepthTexture1xHeight == height
        {
            return t
        }

        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: pixelFormat,
                                                            width: width,
                                                            height: height,
                                                            mipmapped: false)
        desc.usage = [.renderTarget]
        desc.storageMode = .private
        guard let t = device.makeTexture(descriptor: desc) else { return nil }
        t.label = "Depth.OverlaySolids.1x"

        overlayDepthTexture1x = t
        overlayDepthTexture1xWidth = width
        overlayDepthTexture1xHeight = height
        return t
    }

    private func getOrCreatePickTargets(width: Int, height: Int) -> (idTex: MTLTexture, depthTex: MTLTexture)? {
        guard width > 1, height > 1 else { return nil }

        if let id = pickIdTexture,
           let d = pickDepthTexture,
           pickTexWidth == width,
           pickTexHeight == height
        {
            return (id, d)
        }

        let idDesc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm,
                                                              width: width,
                                                              height: height,
                                                              mipmapped: false)
        idDesc.usage = [.renderTarget, .shaderRead]
        idDesc.storageMode = .private

        let depthDesc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .depth32Float,
                                                                 width: width,
                                                                 height: height,
                                                                 mipmapped: false)
        depthDesc.usage = [.renderTarget]
        depthDesc.storageMode = .private

        guard let idTex = device.makeTexture(descriptor: idDesc),
              let depthTex = device.makeTexture(descriptor: depthDesc) else {
            return nil
        }
        idTex.label = "Pick.Id.RGBA8"
        depthTex.label = "Pick.Depth.32F"

        pickIdTexture = idTex
        pickDepthTexture = depthTex
        pickTexWidth = width
        pickTexHeight = height

        return (idTex, depthTex)
    }

    private func getOrCreateOutlineMaskTexture(width: Int, height: Int) -> MTLTexture? {
        guard width > 1, height > 1 else { return nil }
        if let t = outlineMaskTexture,
           outlineMaskTexWidth == width,
           outlineMaskTexHeight == height {
            return t
        }

        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm,
                                                            width: width,
                                                            height: height,
                                                            mipmapped: false)
        desc.usage = [.renderTarget, .shaderRead]
        desc.storageMode = .private
        guard let t = device.makeTexture(descriptor: desc) else { return nil }
        t.label = "Outline.Mask.RGBA8"
        outlineMaskTexture = t
        outlineMaskTexWidth = width
        outlineMaskTexHeight = height
        return t
    }

    /// Uploads lighting uniforms into a per-frame ring buffer and binds it as a fragment buffer.
    ///
    /// IMPORTANT:
    /// - We may encode multiple passes per frame with different cameras.
    /// - Each pass needs its own VIEW-space lighting data.
    /// - Using a single fixed offset would allow later writes to overwrite earlier pass uniforms.
    private func bindDynamicLightingUniforms(
        rig: RenderLightingRig,
        viewMatrix: simd_float4x4,
        encoder enc: MTLRenderCommandEncoder,
        at index: Int
    ) {
        let byteCount = LightingSystem.gpuBufferLength
        let offset = Self.alignUp(dynamicLightingWriteHeadBytes, 256)
        let required = offset + byteCount

        let current = dynamicLightingUniformBuffers[dynamicLineFrameIndex]
        if current == nil || current!.length < required {
            let curCap = current?.length ?? 0
            let newCap = max(required, max(4096, curCap * 2))
            guard let buf = device.makeBuffer(length: newCap, options: [.storageModeShared]) else {
                return
            }
            buf.label = "Dynamic.LightingUniforms[\(dynamicLineFrameIndex)]"
            dynamicLightingUniformBuffers[dynamicLineFrameIndex] = buf
        }

        guard let buf = dynamicLightingUniformBuffers[dynamicLineFrameIndex] else { return }
        LightingSystem.writeGPUUniforms(rig: rig, viewMatrix: viewMatrix, into: buf, byteOffset: offset)
        enc.setFragmentBuffer(buf, offset: offset, index: index)
        dynamicLightingWriteHeadBytes = required
    }

    /// Uploads `[simd_float4x4]` into a reusable shared `MTLBuffer` and binds it as a vertex buffer.
    private func bindDynamicJointMatrices(
        _ jointMatrices: [simd_float4x4],
        encoder enc: MTLRenderCommandEncoder,
        at index: Int
    ) {
        let count = max(1, min(jointMatrices.count, Self.maxSkinJoints))
        let byteCount = count * MemoryLayout<simd_float4x4>.stride
        let offset = Self.alignUp(dynamicSkinWriteHeadBytes, 256)
        let required = offset + byteCount

        let current = dynamicSkinPaletteBuffers[dynamicLineFrameIndex]
        if current == nil || current!.length < required {
            let curCap = current?.length ?? 0
            let newCap = max(required, max(16_384, curCap * 2))
            guard let buf = device.makeBuffer(length: newCap, options: [.storageModeShared]) else {
                return
            }
            buf.label = "Dynamic.SkinPalette.Mat4x4[\(dynamicLineFrameIndex)]"
            dynamicSkinPaletteBuffers[dynamicLineFrameIndex] = buf
        }

        guard let vb = dynamicSkinPaletteBuffers[dynamicLineFrameIndex] else { return }
        jointMatrices.withUnsafeBytes { src in
            guard let base = src.baseAddress else { return }
            memcpy(vb.contents().advanced(by: offset), base, byteCount)
        }

        enc.setVertexBuffer(vb, offset: offset, index: index)
        dynamicSkinWriteHeadBytes = required
    }
    
    /// Uploads `[VertexPCN]` into a reusable shared `MTLBuffer` and binds it as a vertex buffer.
    /// Returns the vertex count (for draw calls).
    private func bindDynamicLineVertices(_ vertices: [VertexPCN],
                                         encoder enc: MTLRenderCommandEncoder,
                                         at index: Int) -> Int {
        let count = vertices.count
        guard count > 0 else { return 0 }
        
        let byteCount = count * MemoryLayout<VertexPCN>.stride
        // Vertex buffer offset alignment requirement is 4 bytes; we use 256 for safety.
        let offset = Self.alignUp(dynamicLineWriteHeadBytes, 256)
        let required = offset + byteCount
        
        let current = dynamicLineVertexBuffers[dynamicLineFrameIndex]
        if current == nil || current!.length < required {
            let curCap = current?.length ?? 0
            // Grow with some slack to avoid reallocating too often.
            let newCap = max(required, max(16_384, curCap * 2))
            guard let buf = device.makeBuffer(length: newCap, options: [.storageModeShared]) else {
                return 0
            }
            buf.label = "Dynamic.LineVertices.VertexPCN[\(dynamicLineFrameIndex)]"
            dynamicLineVertexBuffers[dynamicLineFrameIndex] = buf
        }
        
        guard let vb = dynamicLineVertexBuffers[dynamicLineFrameIndex] else { return 0 }
        vertices.withUnsafeBytes { src in
            guard let base = src.baseAddress else { return }
            memcpy(vb.contents().advanced(by: offset), base, byteCount)
        }
        
        enc.setVertexBuffer(vb, offset: offset, index: index)
        dynamicLineWriteHeadBytes = required
        return count
    }

    /// Uploads `[RenderUIVertex]` into a reusable shared `MTLBuffer` and binds it as a vertex buffer.
    /// Returns the vertex count (for draw calls).
    private func bindDynamicUIVertices(_ vertices: [RenderUIVertex],
                                       encoder enc: MTLRenderCommandEncoder,
                                       at index: Int) -> Int {
        let count = vertices.count
        guard count > 0 else { return 0 }

        let byteCount = count * MemoryLayout<RenderUIVertex>.stride
        let offset = Self.alignUp(dynamicUIVertexWriteHeadBytes, 256)
        let required = offset + byteCount

        let current = dynamicUIVertexBuffers[dynamicLineFrameIndex]
        if current == nil || current!.length < required {
            let curCap = current?.length ?? 0
            let newCap = max(required, max(16_384, curCap * 2))
            guard let buf = device.makeBuffer(length: newCap, options: [.storageModeShared]) else {
                return 0
            }
            buf.label = "Dynamic.UIVertices.RenderUIVertex[\(dynamicLineFrameIndex)]"
            dynamicUIVertexBuffers[dynamicLineFrameIndex] = buf
        }

        guard let vb = dynamicUIVertexBuffers[dynamicLineFrameIndex] else { return 0 }
        vertices.withUnsafeBytes { src in
            guard let base = src.baseAddress else { return }
            memcpy(vb.contents().advanced(by: offset), base, byteCount)
        }

        enc.setVertexBuffer(vb, offset: offset, index: index)
        dynamicUIVertexWriteHeadBytes = required
        return count
    }

    /// Uploads `[UInt32]` indices into a reusable shared `MTLBuffer`.
    private func bindDynamicUIIndices(_ indices: [UInt32]) -> (buffer: MTLBuffer, offset: Int, count: Int)? {
        let count = indices.count
        guard count > 0 else { return nil }

        let byteCount = count * MemoryLayout<UInt32>.stride
        let offset = Self.alignUp(dynamicUIIndexWriteHeadBytes, 256)
        let required = offset + byteCount

        let current = dynamicUIIndexBuffers[dynamicLineFrameIndex]
        if current == nil || current!.length < required {
            let curCap = current?.length ?? 0
            let newCap = max(required, max(16_384, curCap * 2))
            guard let buf = device.makeBuffer(length: newCap, options: [.storageModeShared]) else {
                return nil
            }
            buf.label = "Dynamic.UIIndices.UInt32[\(dynamicLineFrameIndex)]"
            dynamicUIIndexBuffers[dynamicLineFrameIndex] = buf
        }

        guard let ib = dynamicUIIndexBuffers[dynamicLineFrameIndex] else { return nil }
        indices.withUnsafeBytes { src in
            guard let base = src.baseAddress else { return }
            memcpy(ib.contents().advanced(by: offset), base, byteCount)
        }

        dynamicUIIndexWriteHeadBytes = required
        return (ib, offset, count)
    }

    private func getOrLoadMesh(_ resource: RenderMeshResource) -> MeshGPU {
        if let mesh = assets.getOrLoadMeshGPU(resource: resource, variant: .rigid) { return mesh }
        return fallbackMesh
    }

    private func getOrLoadSkinnedMesh(_ resource: RenderMeshResource) -> MeshGPU {
        if let mesh = assets.getOrLoadMeshGPU(resource: resource, variant: .skinned) { return mesh }
        // If skin-capable mesh fails to build, fall back to rigid (still better than cube for debugging).
        return getOrLoadMesh(resource)
    }

    private func getOrLoadSkinnedMeshIfAvailable(_ resource: RenderMeshResource) -> MeshGPU? {
        // Do NOT fall back to rigid here: skinned pipeline requires VertexSkinned layout.
        assets.getOrLoadMeshGPU(resource: resource, variant: .skinned)
    }

    private func getOrLoadSkeletonDebugData(_ resource: RenderMeshResource) -> GltfSkeletonDebugLoader.SkeletonDebugData? {
        assets.getOrLoadRuntimeSkeletonDebugFactsAdaptedToMesh(for: resource)
    }

    private func getOrLoadRestPoseJointMatrices(_ resource: RenderMeshResource) -> [simd_float4x4] {
        if let dbg = getOrLoadSkeletonDebugData(resource) { return dbg.jointMatricesRestPose }
        if let skin = assets.getOrLoadRuntimeMeshSkinningFacts(for: resource) { return skin.jointMatricesRestPose }
        // Fallback: provide a full palette of identities so any joint index is safe.
        return Array(repeating: matrix_identity_float4x4, count: Self.maxSkinJoints)
    }

    func drawFrame(frame: RenderFrame) {
        drawFrame(camera: frame.camera,
                  lighting: frame.lighting,
                  items: frame.items,
                  outline: frame.outline,
                  debugLineBatches: frame.debugLineBatches,
                  extraPasses: frame.extraPasses,
                  ui: frame.ui)
    }

    func drawFrame(
        camera: RenderCamera,
        lighting: RenderLightingRig,
        items: [RenderItem],
        outline: RenderOutlineRequest? = nil,
        debugLineBatches: [RenderLineBatch] = [],
        extraPasses: [RenderPass] = [],
        ui: RenderUIFrame? = nil
    ) {
        guard let v = view else {
#if DEBUG
            if renderDebugLogRemaining > 0 {
                renderDebugLogRemaining -= 1
                print("[Renderer] drawFrame early-exit: view == nil")
            }
#endif
            return
        }
        guard let drawable = v.currentDrawable else {
#if DEBUG
            if renderDebugLogRemaining > 0 {
                renderDebugLogRemaining -= 1
                print("[Renderer] drawFrame early-exit: currentDrawable == nil")
            }
#endif
            return
        }
        guard let rpd = v.currentRenderPassDescriptor else {
#if DEBUG
            if renderDebugLogRemaining > 0 {
                renderDebugLogRemaining -= 1
                print("[Renderer] drawFrame early-exit: currentRenderPassDescriptor == nil")
            }
#endif
            return
        }
        guard let cmd = queue.makeCommandBuffer() else {
#if DEBUG
            if renderDebugLogRemaining > 0 {
                renderDebugLogRemaining -= 1
                print("[Renderer] drawFrame early-exit: makeCommandBuffer failed")
            }
#endif
            return
        }

        // Render target (actual) pixel size. This is the ground truth for viewport/scissor validation.
        let rtW: CGFloat = CGFloat(drawable.texture.width)
        let rtH: CGFloat = CGFloat(drawable.texture.height)
        let rtBoundsPxTopLeft = CGRect(x: 0, y: 0, width: rtW, height: rtH)

        let layout = viewports.layout
        let windowPxH = rtH

        beginDynamicLineStreamFrame()
        beginDynamicSkinPaletteFrame()

#if DEBUG
        if !didLogFirstSuccessfulFrame {
            didLogFirstSuccessfulFrame = true
            print("[Renderer] drawFrame first-success: items=\(items.count) drawableSize=\(v.drawableSize) clearColor=\(v.clearColor) sampleCount=\(v.sampleCount) colorPF=\(v.colorPixelFormat.rawValue) depthPF=\(v.depthStencilPixelFormat.rawValue)")
        }
#endif

        // GPU picking (async): render skeleton IDs into an offscreen buffer and read back a neighborhood.
        // Process at most one request per frame.
        if !pendingPickRequests.isEmpty {
            // Prioritize click over hover.
            let pickIndex: Int = pendingPickRequests.lastIndex(where: { $0.kind == .click })
                ?? pendingPickRequests.lastIndex(where: { $0.kind == .hover })
                ?? 0
            let pickReq = pendingPickRequests.remove(at: pickIndex)

            let W = Int(rtW)
            let H = Int(rtH)

            if let targets = getOrCreatePickTargets(width: W, height: H) {
                let p = pickReq.positionPxTopLeft
                let x = Int(floor(p.x))
                let yTop = Int(floor(p.y))
                let yMetal = H - 1 - yTop

                if x >= 0, x < W, yMetal >= 0, yMetal < H {
                    let targetRect: CGRect = {
                        // Prefer the viewport that contains the click.
                        for vp in layout.viewports {
                            if vp.rectPxTopLeft.contains(p) { return vp.rectPxTopLeft }
                        }
                        return rtBoundsPxTopLeft
                    }()

                    let r = targetRect.intersection(rtBoundsPxTopLeft)
                    if r.size.width > 0, r.size.height > 0 {
                        let pickDesc = MTLRenderPassDescriptor()
                        pickDesc.colorAttachments[0].texture = targets.idTex
                        pickDesc.colorAttachments[0].loadAction = .clear
                        pickDesc.colorAttachments[0].storeAction = .store
                        pickDesc.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 0)
                        pickDesc.depthAttachment.texture = targets.depthTex
                        pickDesc.depthAttachment.loadAction = .clear
                        pickDesc.depthAttachment.storeAction = .dontCare
                        pickDesc.depthAttachment.clearDepth = 1.0

                        if let pickEnc = cmd.makeRenderCommandEncoder(descriptor: pickDesc) {
                            pickEnc.label = "PickEncoder"
                            pickEnc.setCullMode(.none)
                            pickEnc.setFrontFacing(.counterClockwise)

                            let metalY = Double(windowPxH - (r.origin.y + r.size.height))
                            pickEnc.setViewport(MTLViewport(
                                originX: Double(r.origin.x),
                                originY: metalY,
                                width: Double(r.size.width),
                                height: Double(r.size.height),
                                znear: 0,
                                zfar: 1
                            ))

                            let aspect = Float(r.size.width / r.size.height)
                            let proj = camera.projectionMatrix(aspect: aspect)

                            var pickMeshes: [RenderMeshResource] = []
                            pickMeshes.reserveCapacity(items.count)

                            pickEnc.setRenderPipelineState(pipelinePickId)
                            pickEnc.setDepthStencilState(depthStatePick)

                            var pickableItemCount: Int = 0
                            for item in items {
                                guard item.debugDrawSkeleton, item.debugSkeletonPickable else { continue }
                                guard let skel = getOrLoadSkeletonDebugData(item.mesh) else { continue }
                                pickableItemCount += 1

                                let itemPickIndex = pickMeshes.count
                                pickMeshes.append(item.mesh)

                                let viewModel = camera.viewMatrix * item.modelMatrix
                                let mvp = proj * viewModel

                                let skinMats: [simd_float4x4]? = {
                                    if let explicit = item.jointMatricesModel { return explicit }
                                    if item.skinningMode == .restPose { return getOrLoadRestPoseJointMatrices(item.mesh) }
                                    return nil
                                }()

                                let skelLines = GltfSkeletonLoader.SkeletonLines(
                                    jointParents: skel.jointParents,
                                    jointPositionsModel: skel.jointBindPositionsModel
                                )

                                let pickRadiusModel: Float = {
                                    let minR: Float = 0.02
                                    switch item.debugSkeletonStyle {
                                    case .lines:
                                        return minR
                                    case .rods3D(let radiusModel, _, _):
                                        return max(minR, radiusModel)
                                    case .rods3DJointSpheres(let rodRadiusModel, _, _, _, _):
                                        return max(minR, rodRadiusModel)
                                    case .rods3DJointSpheresFixedWorld(let rodRadiusWorld, _, _, _, _):
                                        return max(minR, rodRadiusWorld)
                                    case .octahedral3D(let radiusModel):
                                        return max(minR, radiusModel)
                                    }
                                }()

                                // ID encoding: 24-bit packed into RGB (RGBA8). Layout:
                                // - 12 bits: itemPickIndex
                                // - 12 bits: jointIndex
                                @inline(__always)
                                func idColor(itemIndex: Int, jointIndex: Int) -> SIMD3<Float> {
                                    let ii = UInt32(itemIndex) & 0xFFF
                                    let ji = UInt32(jointIndex) & 0xFFF
                                    // ID encoding (24-bit in RGB):
                                    // - 12 bits: itemPickIndex
                                    // - 12 bits: jointIndex
                                    //
                                    // Miss/hit is encoded via ALPHA:
                                    // - miss: render target is cleared to (0,0,0,0)
                                    // - hit: `fragment_main` always outputs alpha=1
                                    //
                                    // Therefore, packed=0 is a valid hit (item=0,joint=0) and MUST be supported.
                                    let packed = (ii << 12) | ji
                                    @inline(__always)
                                    func u8(_ v: UInt32) -> Float {
                                        // Bias by half LSB to make the RGBA8 quantization round to the intended byte.
                                        if v == 0 { return 0.0 }
                                        return min(1.0, (Float(v) + 0.5) / 255.0)
                                    }
                                    let r = u8(packed & 0xFF)
                                    let g = u8((packed >> 8) & 0xFF)
                                    let b = u8((packed >> 16) & 0xFF)
                                    return SIMD3<Float>(r, g, b)
                                }

                                let pickVertices = Self.makeSkeletonRodTriangleVerticesPicking(
                                    skeleton: skelLines,
                                    jointMatricesModel: skinMats,
                                    radiusModel: pickRadiusModel,
                                    sides: 10,
                                    capped: true,
                                    colorForChildJoint: { jointIndex in
                                        idColor(itemIndex: itemPickIndex, jointIndex: jointIndex)
                                    }
                                )
                                if pickVertices.isEmpty { continue }

                                var uniformsPick = Uniforms(mvp: mvp)
                                pickEnc.setVertexBytes(&uniformsPick, length: MemoryLayout<Uniforms>.stride, index: 1)
                                let vc = bindDynamicLineVertices(pickVertices, encoder: pickEnc, at: 0)
                                if vc > 0 {
                                    pickEnc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: vc)
                                }
                            }

                            pickEnc.endEncoding()

#if DEBUG
                            if pickDebugLogRemaining > 0 {
                                pickDebugLogRemaining -= 1
                                print("[Pick] pass done serial=\(pickReq.debugSerial) W=\(W) H=\(H) x=\(x) yTop=\(yTop) yMetal=\(yMetal) pickableItems=\(pickableItemCount)")
                            }
#endif

                            if pickReadbackBuffer == nil {
                                // Need enough space for 2 blocks:
                                // - Block A: 3x3 RGBA8 at yMetal
                                // - Block B: 3x3 RGBA8 at yTop
                                // Each row uses bytesPerRow=256 due to Metal's alignment requirement.
                                pickReadbackBuffer = device.makeBuffer(length: 4096, options: [.storageModeShared])
                                pickReadbackBuffer?.label = "Pick.Readback"
                            }

                            if let buf = pickReadbackBuffer,
                               let blit = cmd.makeBlitCommandEncoder() {
                                blit.label = "PickBlit"
                                // Readback strategy:
                                // - We don't assume whether texture-space Y is top-left or bottom-left.
                                // - Copy 2 candidate 3x3 neighborhoods into the buffer:
                                //   - Block A: around (x, yMetal) (flipped)
                                //   - Block B: around (x, yTop) (unflipped)
                                //
                                // Motivation: diagnose A/B bone ambiguity near boundaries.
                                let bytesPerRow = 256
                                let blockRows = 3
                                let blockBytes = bytesPerRow * blockRows
                                let offA = 0
                                let offB = 1024 // keep some padding; must be >= blockBytes

                                @inline(__always)
                                func clampI(_ v: Int, _ lo: Int, _ hi: Int) -> Int { max(lo, min(hi, v)) }

                                let x0 = clampI(x - 1, 0, W - 1)
                                let yMetal0 = clampI(yMetal - 1, 0, H - 1)
                                let w3 = min(3, W - x0)
                                let h3Metal = min(3, H - yMetal0)

                                blit.copy(from: targets.idTex,
                                          sourceSlice: 0,
                                          sourceLevel: 0,
                                          sourceOrigin: MTLOrigin(x: x0, y: yMetal0, z: 0),
                                          sourceSize: MTLSize(width: w3, height: h3Metal, depth: 1),
                                          to: buf,
                                          destinationOffset: offA,
                                          destinationBytesPerRow: bytesPerRow,
                                          destinationBytesPerImage: blockBytes)

                                if yTop >= 0, yTop < H {
                                    let yTop0 = clampI(yTop - 1, 0, H - 1)
                                    let h3Top = min(3, H - yTop0)
                                    blit.copy(from: targets.idTex,
                                              sourceSlice: 0,
                                              sourceLevel: 0,
                                              sourceOrigin: MTLOrigin(x: x0, y: yTop0, z: 0),
                                              sourceSize: MTLSize(width: w3, height: h3Top, depth: 1),
                                              to: buf,
                                              destinationOffset: offB,
                                              destinationBytesPerRow: bytesPerRow,
                                              destinationBytesPerImage: blockBytes)
                                }
                                blit.endEncoding()

#if DEBUG
                                if pickDebugLogRemaining > 0 {
                                    pickDebugLogRemaining -= 1
                                    print("[Pick] blit scheduled offA(yMetal)=\(offA) offB(yTop)=\(offB)")
                                }
#endif

                                cmd.addCompletedHandler { [weak self] _ in
                                    guard let self else { return }
                                    let base = buf.contents().bindMemory(to: UInt8.self, capacity: 4096)

                                    @inline(__always)
                                    func readPackedAndAlpha(blockOffset: Int, row: Int, col: Int) -> (packed24: UInt32, a: UInt8) {
                                        let p = base.advanced(by: blockOffset + row * bytesPerRow + col * 4)
                                        let r0 = UInt32(p[0])
                                        let g0 = UInt32(p[1])
                                        let b0 = UInt32(p[2])
                                        let a0 = p[3]
                                        return (r0 | (g0 << 8) | (b0 << 16), a0)
                                    }

                                    // Center pixel in each 3x3 block is (row=1,col=1) in buffer space.
                                    // Note: near edges where w3/h3<3, center may not exist; treat as 0.
                                    let pa = (w3 >= 2 && h3Metal >= 2)
                                        ? readPackedAndAlpha(blockOffset: offA, row: 1, col: 1)
                                        : (packed24: 0, a: 0) // yMetal (flipped)
                                    let pb = (w3 >= 2)
                                        ? readPackedAndAlpha(blockOffset: offB, row: 1, col: 1)
                                        : (packed24: 0, a: 0) // yTop (no flip)
                                    let packedA = pa.packed24
                                    let packedB = pb.packed24
                                    let alphaA = pa.a
                                    let alphaB = pb.a

                                    // IMPORTANT:
                                    // `MTLBlitCommandEncoder.copy(from:sourceOrigin:)` uses texture-space coordinates
                                    // with origin at top-left for 2D textures. Therefore `yTop` is the correct Y convention
                                    // for pointer/touch positions in top-left window pixel space.
                                    let packed: UInt32 = packedB
                                    let alphaChosen: UInt8 = alphaB

#if DEBUG
                                    self.pickResultLock.lock()
                                    let shouldLogReadback = self.pickDebugLogRemaining > 0
                                    if shouldLogReadback { self.pickDebugLogRemaining -= 1 }
                                    self.pickResultLock.unlock()
                                    if shouldLogReadback {
                                        print("[Pick] readback3x3 serial=\(pickReq.debugSerial) center packedA(yMetal)=\(packedA) packedB(yTop)=\(packedB) chosen=\(packed)")
                                    }
#endif

                                    if alphaChosen == 0 {
                                        return
                                    }

#if DEBUG
                                    // Neighborhood histogram: decode joints in 3x3 around the top-left convention.
                                    // This is used to diagnose unstable selection near bone boundaries.
                                    let useBlockOffset = offB
                                    var jointCounts: [Int: Int] = [:]
                                    var invalidItemCount: Int = 0
                                    var nonZeroCount: Int = 0
                                    for rr in 0..<3 {
                                        for cc in 0..<3 {
                                            let px = readPackedAndAlpha(blockOffset: useBlockOffset, row: rr, col: cc)
                                            if px.a == 0 { continue }
                                            let pk = px.packed24
                                            nonZeroCount += 1
                                            let ii = Int((pk >> 12) & 0xFFF)
                                            let jj = Int(pk & 0xFFF)
                                            if ii < 0 || ii >= pickMeshes.count {
                                                invalidItemCount += 1
                                                continue
                                            }
                                            jointCounts[jj, default: 0] += 1
                                        }
                                    }
                                    // Print top-3 joints by count.
                                    let top = jointCounts.sorted(by: { a, b in
                                        if a.value != b.value { return a.value > b.value }
                                        return a.key < b.key
                                    }).prefix(3)
                                    if pickDebugLogRemaining > 0 {
                                        pickDebugLogRemaining -= 1
                                        let topStr = top.map { "j\($0.key)=\($0.value)" }.joined(separator: " ")
                                        print("[Pick] neigh3x3 serial=\(pickReq.debugSerial) nonZero=\(nonZeroCount) invalidItem=\(invalidItemCount) uniqueJoints=\(jointCounts.count) top={\(topStr)}")
                                    }
#endif
                                    let itemIndex = Int((packed >> 12) & 0xFFF)
                                    let jointIndex = Int(packed & 0xFFF)
                                    if itemIndex < 0 || itemIndex >= pickMeshes.count { return }

                                    let result = RenderPickResult(
                                        mesh: pickMeshes[itemIndex],
                                        jointIndex: jointIndex,
                                        debugSerial: pickReq.debugSerial,
                                        kind: (pickReq.kind == .click) ? .click : .hover,
                                        packedTopLeft: packedB,
                                        packedMetalFlipped: packedA,
                                        packedChosen: packed,
                                        alphaTopLeft: alphaB,
                                        alphaMetalFlipped: alphaA,
                                        alphaChosen: alphaChosen
                                    )
                                    self.pickResultLock.lock()
                                    self.latestPickResults.append(result)
                                    if self.latestPickResults.count > 32 {
                                        self.latestPickResults.removeFirst(self.latestPickResults.count - 32)
                                    }
#if DEBUG
                                    let shouldLog = self.pickDebugLogRemaining > 0
                                    if shouldLog { self.pickDebugLogRemaining -= 1 }
#endif
                                    self.pickResultLock.unlock()
#if DEBUG
                                    if shouldLog {
                                        print("[Pick] hit serial=\(pickReq.debugSerial) packed=\(packed) itemIndex=\(itemIndex) jointIndex=\(jointIndex) mesh=\(result.mesh)")
                                    }
#endif
                                }
                            } else {
#if DEBUG
                                if pickDebugLogRemaining > 0 {
                                    pickDebugLogRemaining -= 1
                                    print("[Pick] blit encoder unavailable (buf=\(pickReadbackBuffer != nil))")
                                }
#endif
                            }
                        }
                    }
                } else {
#if DEBUG
                    // Purpose: iPadOS 点击/拾取错位定位
                    // - 如果输入 px 坐标超出 drawable 像素范围，说明 scale/坐标系/viewport 计算存在不一致
                    print("[Pick] drop request outOfBounds kind=\(pickReq.kind) posTopLeft=\(p) rtWH=(\(W),\(H)) x=\(x) yTop=\(yTop) yMetal=\(yMetal) drawableSize=\(v.drawableSize) viewports=\(layout.viewports.count)")
#endif
                }
            }
        }

        // Screen-space outline (optional):
        // Render the selected mesh into an offscreen mask, then overlay an outline later.
        if let outline {
            let W = Int(rtW)
            let H = Int(rtH)
            if let maskTex = getOrCreateOutlineMaskTexture(width: W, height: H) {
                let maskDesc = MTLRenderPassDescriptor()
                maskDesc.colorAttachments[0].texture = maskTex
                maskDesc.colorAttachments[0].loadAction = .clear
                maskDesc.colorAttachments[0].storeAction = .store
                maskDesc.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 0)

                if let maskEnc = cmd.makeRenderCommandEncoder(descriptor: maskDesc) {
                    maskEnc.label = "OutlineMaskEncoder"
                    maskEnc.setCullMode(.none)
                    maskEnc.setFrontFacing(.counterClockwise)
                    maskEnc.setRenderPipelineState(pipelineMask)

                    // Draw the outline mesh into the mask using the same per-viewport projection.
                    let mesh = getOrLoadMesh(outline.mesh)
                    for vp in layout.viewports {
                        let r = vp.rectPxTopLeft.intersection(rtBoundsPxTopLeft)
                        if r.size.width <= 0 || r.size.height <= 0 { continue }

                        let metalY = Double(windowPxH - (r.origin.y + r.size.height))
                        maskEnc.setViewport(MTLViewport(
                            originX: Double(r.origin.x),
                            originY: metalY,
                            width: Double(r.size.width),
                            height: Double(r.size.height),
                            znear: 0,
                            zfar: 1
                        ))
                        let x0 = max(0, min(Int(floor(r.minX)), W))
                        let y0 = max(0, min(Int(floor(r.minY)), H))
                        let x1 = max(0, min(Int(ceil(r.maxX)), W))
                        let y1 = max(0, min(Int(ceil(r.maxY)), H))
                        let scissor = MTLScissorRect(
                            x: x0,
                            y: y0,
                            width: max(0, x1 - x0),
                            height: max(0, y1 - y0)
                        )
                        maskEnc.setScissorRect(scissor)

                        let aspect = Float(r.size.width / r.size.height)
                        let proj = camera.projectionMatrix(aspect: aspect)
                        let viewModel = camera.viewMatrix * outline.modelMatrix
                        let mvp = proj * viewModel

                        var u = Uniforms(mvp: mvp)
                        maskEnc.setVertexBytes(&u, length: MemoryLayout<Uniforms>.stride, index: 1)
                        maskEnc.setVertexBuffer(mesh.vertexBuffer, offset: 0, index: 0)
                        maskEnc.drawIndexedPrimitives(
                            type: .triangle,
                            indexCount: mesh.indexCount,
                            indexType: .uint32,
                            indexBuffer: mesh.indexBuffer,
                            indexBufferOffset: 0
                        )
                    }

                    maskEnc.endEncoding()
                }
            }
        }

        // Main render encoder (must start AFTER picking encoders are finished).
        guard let enc = cmd.makeRenderCommandEncoder(descriptor: rpd) else {
#if DEBUG
            if renderDebugLogRemaining > 0 {
                renderDebugLogRemaining -= 1
                print("[Renderer] drawFrame early-exit: makeRenderCommandEncoder failed")
            }
#endif
            return
        }

        // Ensure depth is cleared when depth attachment is present.
        if let depth = rpd.depthAttachment {
            depth.loadAction = .clear
            depth.storeAction = .dontCare
            depth.clearDepth = 1.0
        }

        enc.setCullMode(.back)
        enc.setFrontFacing(.counterClockwise)

        // If any item requests overlay skeleton solids, we render them in a separate single-sample pass:
        // - Color: load from the resolved drawable (keeps the main MSAA scene)
        // - Depth: a cleared 1x depth texture (so solids are visible through meshes yet self-occlude correctly)
        let wantsOverlaySkeletonSolids: Bool = {
            @inline(__always)
            func hasOverlaySolids(_ items: [RenderItem]) -> Bool {
                for it in items {
                    guard it.debugDrawSkeleton, it.debugSkeletonDepthMode == .overlay else { continue }
                    switch it.debugSkeletonStyle {
                    case .rods3D(_, _, _), .rods3DJointSpheres(_, _, _, _, _), .rods3DJointSpheresFixedWorld(_, _, _, _, _), .octahedral3D(_):
                        return true
                    case .lines:
                        break
                    }
                }
                return false
            }
            if hasOverlaySolids(items) { return true }
            for p in extraPasses {
                if hasOverlaySolids(p.items) { return true }
            }
            return false
        }()

        let overlayDepthTex1x: MTLTexture? = wantsOverlaySkeletonSolids
            ? getOrCreateOverlayDepthTexture1x(width: Int(rtW), height: Int(rtH), pixelFormat: v.depthStencilPixelFormat)
            : nil
        let useOverlaySolidsPass: Bool = (overlayDepthTex1x != nil)

#if DEBUG
        if renderDebugLogRemaining > 0 {
            renderDebugLogRemaining -= 1
            print("[Renderer] viewports windowPx=\(layout.windowPixelSize) rtPx=(\(rtW), \(rtH)) viewportCount=\(layout.viewports.count)")
        }
#endif

        func drawRectPass(
            rectPxTopLeft r: CGRect,
            camera passCamera: RenderCamera,
            lighting passLighting: RenderLightingRig,
            items passItems: [RenderItem],
            debugLineBatches passDebugLineBatches: [RenderLineBatch]
        ) {
            let r = r.intersection(rtBoundsPxTopLeft)
            if r.size.width <= 0 || r.size.height <= 0 {
#if DEBUG
                if renderDebugLogRemaining > 0 {
                    renderDebugLogRemaining -= 1
                    print("[Renderer] skip pass: rectPxTopLeft=\(r)")
                }
#endif
                return
            }

            let metalY = Double(windowPxH - (r.origin.y + r.size.height))
            enc.setViewport(MTLViewport(
                originX: Double(r.origin.x),
                originY: metalY,
                width: Double(r.size.width),
                height: Double(r.size.height),
                znear: 0,
                zfar: 1
            ))

            let aspect = Float(r.size.width / r.size.height)
            let proj = passCamera.projectionMatrix(aspect: aspect)
            let mvpWorld = proj * passCamera.viewMatrix

            // Lighting: Scene rig -> VIEW-space GPU uniforms.
            //
            // Needed for:
            // - Lit mesh items
            // - Lit debug geometry (e.g. 3D skeleton rods)
            let needsLighting = passItems.contains(where: { item in
                if item.shading == .litLambert || item.shading == .flatLambert { return true }
                if item.debugDrawSkeleton {
                    switch item.debugSkeletonStyle {
                    case .rods3D(_, _, _), .rods3DJointSpheres(_, _, _, _, _), .rods3DJointSpheresFixedWorld(_, _, _, _, _), .octahedral3D(_):
                        return true
                    case .lines:
                        break
                    }
                }
                return false
            })
            if needsLighting {
                bindDynamicLightingUniforms(rig: passLighting, viewMatrix: passCamera.viewMatrix, encoder: enc, at: 2)
            }

            // 1) Render items (triangles first)
            for item in passItems {
#if DEBUG
                if renderDebugLogRemaining > 0 {
                    renderDebugLogRemaining -= 1
                    print("[Renderer] draw item mesh=\(item.mesh) shading=\(item.shading) skin=\(item.skinningMode) axes=\(item.debugDrawAxes) skel=\(item.debugDrawSkeleton)")
                }
#endif
                let viewModel = passCamera.viewMatrix * item.modelMatrix
                let mvp = proj * viewModel
                enc.setCullMode(item.backfaceCullingEnabled ? .back : .none)

                let skinMats: [simd_float4x4]? = {
                    if let explicit = item.jointMatricesModel { return explicit }
                    if item.skinningMode == .restPose { return getOrLoadRestPoseJointMatrices(item.mesh) }
                    return nil
                }()

                // Skinned rendering requires a VertexSkinned GPU buffer layout.
                // Only enable the skinned pipeline when a skinned mesh variant is actually available.
                let skinnedMesh: MeshGPU? = (skinMats != nil) ? getOrLoadSkinnedMeshIfAvailable(item.mesh) : nil
                let isSkinned = (skinnedMesh != nil)
                let mesh = skinnedMesh ?? getOrLoadMesh(item.mesh)

                // 1.1) Main mesh (triangles)
                switch item.shading {
                case .unlitVertexColor:
                    enc.setRenderPipelineState(isSkinned ? pipelineUnlitSkinned : pipelineUnlit)
                    enc.setDepthStencilState(depthStateMesh)
                    var uniforms = Uniforms(mvp: mvp)
                    enc.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
                    if isSkinned {
                        bindDynamicJointMatrices(skinMats ?? [matrix_identity_float4x4], encoder: enc, at: 3)
                    }
                    enc.setVertexBuffer(mesh.vertexBuffer, offset: 0, index: 0)
                    enc.drawIndexedPrimitives(
                        type: .triangle,
                        indexCount: mesh.indexCount,
                        indexType: .uint32,
                        indexBuffer: mesh.indexBuffer,
                        indexBufferOffset: 0
                    )

                case .litLambert:
                    enc.setRenderPipelineState(isSkinned ? pipelineLitSkinned : pipelineLit)
                    enc.setDepthStencilState(depthStateMesh)
                    // Some Swift/SDK versions don't provide simd_float3x3(simd_float4x4) initializer.
                    // Extract the upper-left 3x3 (MODEL->VIEW rotation/scale) explicitly.
                    let mv3 = simd_float3x3(columns: (
                        SIMD3<Float>(viewModel.columns.0.x, viewModel.columns.0.y, viewModel.columns.0.z),
                        SIMD3<Float>(viewModel.columns.1.x, viewModel.columns.1.y, viewModel.columns.1.z),
                        SIMD3<Float>(viewModel.columns.2.x, viewModel.columns.2.y, viewModel.columns.2.z)
                    ))
                    let normalMatrix = simd_transpose(simd_inverse(mv3))
                    var meshU = MeshUniformsLit(mvp: mvp, modelView: viewModel, normalMatrix: normalMatrix)
                    enc.setVertexBytes(&meshU, length: MemoryLayout<MeshUniformsLit>.stride, index: 1)
                    if isSkinned {
                        bindDynamicJointMatrices(skinMats ?? [matrix_identity_float4x4], encoder: enc, at: 3)
                    }
                    enc.setVertexBuffer(mesh.vertexBuffer, offset: 0, index: 0)
                    enc.drawIndexedPrimitives(
                        type: .triangle,
                        indexCount: mesh.indexCount,
                        indexType: .uint32,
                        indexBuffer: mesh.indexBuffer,
                        indexBufferOffset: 0
                    )

                case .flatLambert:
                    enc.setRenderPipelineState(isSkinned ? pipelineFlatLitSkinned : pipelineFlatLit)
                    enc.setDepthStencilState(depthStateMesh)
                    let mv3 = simd_float3x3(columns: (
                        SIMD3<Float>(viewModel.columns.0.x, viewModel.columns.0.y, viewModel.columns.0.z),
                        SIMD3<Float>(viewModel.columns.1.x, viewModel.columns.1.y, viewModel.columns.1.z),
                        SIMD3<Float>(viewModel.columns.2.x, viewModel.columns.2.y, viewModel.columns.2.z)
                    ))
                    let normalMatrix = simd_transpose(simd_inverse(mv3))
                    var meshU = MeshUniformsLit(mvp: mvp, modelView: viewModel, normalMatrix: normalMatrix)
                    enc.setVertexBytes(&meshU, length: MemoryLayout<MeshUniformsLit>.stride, index: 1)
                    if isSkinned {
                        bindDynamicJointMatrices(skinMats ?? [matrix_identity_float4x4], encoder: enc, at: 3)
                    }
                    enc.setVertexBuffer(mesh.vertexBuffer, offset: 0, index: 0)
                    enc.drawIndexedPrimitives(
                        type: .triangle,
                        indexCount: mesh.indexCount,
                        indexType: .uint32,
                        indexBuffer: mesh.indexBuffer,
                        indexBufferOffset: 0
                    )

                case .matcap:
                    enc.setRenderPipelineState(isSkinned ? pipelineMatcapSkinned : pipelineMatcap)
                    enc.setDepthStencilState(depthStateMesh)
                    let mv3 = simd_float3x3(columns: (
                        SIMD3<Float>(viewModel.columns.0.x, viewModel.columns.0.y, viewModel.columns.0.z),
                        SIMD3<Float>(viewModel.columns.1.x, viewModel.columns.1.y, viewModel.columns.1.z),
                        SIMD3<Float>(viewModel.columns.2.x, viewModel.columns.2.y, viewModel.columns.2.z)
                    ))
                    let normalMatrix = simd_transpose(simd_inverse(mv3))
                    var meshU = MeshUniformsLit(mvp: mvp, modelView: viewModel, normalMatrix: normalMatrix)
                    enc.setVertexBytes(&meshU, length: MemoryLayout<MeshUniformsLit>.stride, index: 1)
                    enc.setFragmentTexture(defaultMatcapTexture, index: 0)
                    enc.setFragmentSamplerState(samplerMatcap, index: 0)
                    if isSkinned {
                        bindDynamicJointMatrices(skinMats ?? [matrix_identity_float4x4], encoder: enc, at: 3)
                    }
                    enc.setVertexBuffer(mesh.vertexBuffer, offset: 0, index: 0)
                    enc.drawIndexedPrimitives(
                        type: .triangle,
                        indexCount: mesh.indexCount,
                        indexType: .uint32,
                        indexBuffer: mesh.indexBuffer,
                        indexBufferOffset: 0
                    )

                case .normalDebug:
                    enc.setRenderPipelineState(isSkinned ? pipelineNormalDebugSkinned : pipelineNormalDebug)
                    enc.setDepthStencilState(depthStateMesh)
                    let mv3 = simd_float3x3(columns: (
                        SIMD3<Float>(viewModel.columns.0.x, viewModel.columns.0.y, viewModel.columns.0.z),
                        SIMD3<Float>(viewModel.columns.1.x, viewModel.columns.1.y, viewModel.columns.1.z),
                        SIMD3<Float>(viewModel.columns.2.x, viewModel.columns.2.y, viewModel.columns.2.z)
                    ))
                    let normalMatrix = simd_transpose(simd_inverse(mv3))
                    var meshU = MeshUniformsLit(mvp: mvp, modelView: viewModel, normalMatrix: normalMatrix)
                    enc.setVertexBytes(&meshU, length: MemoryLayout<MeshUniformsLit>.stride, index: 1)
                    if isSkinned {
                        bindDynamicJointMatrices(skinMats ?? [matrix_identity_float4x4], encoder: enc, at: 3)
                    }
                    enc.setVertexBuffer(mesh.vertexBuffer, offset: 0, index: 0)
                    enc.drawIndexedPrimitives(
                        type: .triangle,
                        indexCount: mesh.indexCount,
                        indexType: .uint32,
                        indexBuffer: mesh.indexBuffer,
                        indexBufferOffset: 0
                    )
                }
            }

            // 2) Debug line batches (unlit lines, world-space)
            //
            // Draw AFTER triangles with depth testing enabled so the mesh occludes the lines where appropriate.
            if !passDebugLineBatches.isEmpty {
                enc.setRenderPipelineState(pipelineUnlit)
                var u = Uniforms(mvp: mvpWorld)
                enc.setVertexBytes(&u, length: MemoryLayout<Uniforms>.stride, index: 1)

                let n = SIMD3<Float>(0, 0, 1) // unused by unlit pipeline

                for batch in passDebugLineBatches {
                    switch batch.depthMode {
                    case .depthTest:
                        enc.setDepthStencilState(depthStateGrid)
                    case .overlay:
                        enc.setDepthStencilState(depthStateOverlayLines)
                    }

                    // Convert renderer-facing vertices into the engine's streamed line vertex format.
                    var lineVerts: [VertexPCN] = []
                    lineVerts.reserveCapacity(batch.vertices.count)
                    for vtx in batch.vertices {
                        lineVerts.append(VertexPCN(position: vtx.positionWorld, color: vtx.color, normal: n))
                    }

                    let vc = bindDynamicLineVertices(lineVerts, encoder: enc, at: 0)
                    if vc > 0 {
                        enc.drawPrimitives(type: .line, vertexStart: 0, vertexCount: vc)
                    }
                }
            }

            // 3) Per-item debug lines (axes + skeleton)
            for item in passItems {
                let viewModel = passCamera.viewMatrix * item.modelMatrix
                let mvp = proj * viewModel

                // 1.2) XYZ axes + labels (optional)
                if item.debugDrawAxes {
                    // Camera basis in MODEL space (for billboard labels).
                    let invViewModel = simd_inverse(viewModel)
                    var camRight = SIMD3<Float>(invViewModel.columns.0.x, invViewModel.columns.0.y, invViewModel.columns.0.z)
                    var camUp = SIMD3<Float>(invViewModel.columns.1.x, invViewModel.columns.1.y, invViewModel.columns.1.z)
                    camRight = simd_normalize(camRight)
                    camUp = simd_normalize(camUp)
                    let axisLineVertices = Self.makeAxesAndLabelsLineVertices(cameraRightModel: camRight,
                                                                              cameraUpModel: camUp)

                    enc.setRenderPipelineState(pipelineUnlit)
                    enc.setDepthStencilState(depthStateLines)
                    var uniformsAxes = Uniforms(mvp: mvp)
                    enc.setVertexBytes(&uniformsAxes, length: MemoryLayout<Uniforms>.stride, index: 1)
                    let vc = bindDynamicLineVertices(axisLineVertices, encoder: enc, at: 0)
                    if vc > 0 {
                        enc.drawPrimitives(type: .line, vertexStart: 0, vertexCount: vc)
                    }
                }

                // 1.3) Skeleton debug (optional)
                if item.debugDrawSkeleton, let skel = getOrLoadSkeletonDebugData(item.mesh) {
                    let skinMats: [simd_float4x4]? = {
                        if let explicit = item.jointMatricesModel { return explicit }
                        if item.skinningMode == .restPose { return getOrLoadRestPoseJointMatrices(item.mesh) }
                        return nil
                    }()

                    let skelColor = item.debugSkeletonBaseColor
                    let skelDepthState = (item.debugSkeletonDepthMode == .overlay) ? depthStateOverlayLines : depthStateLines
                    let skelLines = GltfSkeletonLoader.SkeletonLines(
                        jointParents: skel.jointParents,
                        jointPositionsModel: skel.jointBindPositionsModel
                    )

                    switch item.debugSkeletonStyle {
                    case .lines:
                        let skelLineVertices = Self.makeSkeletonLineVertices(
                            skeleton: skelLines,
                            color: skelColor,
                            jointMatricesModel: skinMats
                        )
                        enc.setRenderPipelineState(pipelineUnlit)
                        enc.setDepthStencilState(skelDepthState)
                        var uniformsSkel = Uniforms(mvp: mvp)
                        enc.setVertexBytes(&uniformsSkel, length: MemoryLayout<Uniforms>.stride, index: 1)
                        let vc = bindDynamicLineVertices(skelLineVertices, encoder: enc, at: 0)
                        if vc > 0 {
                            enc.drawPrimitives(type: .line, vertexStart: 0, vertexCount: vc)
                        }

                    case .rods3D(let radiusModel, let sides, let capped):
                        // Overlay rods are drawn in a dedicated pass with a cleared depth buffer so they
                        // remain visible through the mesh yet self-occlude correctly.
                        if item.debugSkeletonDepthMode == .overlay, useOverlaySolidsPass {
                            break
                        }

                        let rodVertices = Self.makeSkeletonRodTriangleVertices(
                            skeleton: skelLines,
                            color: skelColor,
                            jointMatricesModel: skinMats,
                            radiusModel: radiusModel,
                            sides: sides,
                            capped: capped
                        )

                        enc.setRenderPipelineState(pipelineLit)
                        // 3D rods need depth writes for correct self-occlusion.
                        // - depthTest: use the main depth buffer (occluded by mesh)
                        // - overlay: fallback to the old overlay behavior if the overlay solids pass isn't available
                        let rodDepthState = (item.debugSkeletonDepthMode == .depthTest) ? depthStateOverlaySolids : depthStateOverlayLines
                        enc.setDepthStencilState(rodDepthState)

                        let mv3 = simd_float3x3(columns: (
                            SIMD3<Float>(viewModel.columns.0.x, viewModel.columns.0.y, viewModel.columns.0.z),
                            SIMD3<Float>(viewModel.columns.1.x, viewModel.columns.1.y, viewModel.columns.1.z),
                            SIMD3<Float>(viewModel.columns.2.x, viewModel.columns.2.y, viewModel.columns.2.z)
                        ))
                        let normalMatrix = simd_transpose(simd_inverse(mv3))
                        var meshU = MeshUniformsLit(mvp: mvp, modelView: viewModel, normalMatrix: normalMatrix)
                        enc.setVertexBytes(&meshU, length: MemoryLayout<MeshUniformsLit>.stride, index: 1)

                        let vc = bindDynamicLineVertices(rodVertices, encoder: enc, at: 0)
                        if vc > 0 {
                            enc.setCullMode(.none)
                            enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: vc)
                            enc.setCullMode(.back)
                        }

                    case .rods3DJointSpheres(let rodRadiusModel, let rodSides, let sphereRadiusScale, let sphereSlices, let sphereStacks):
                        // Overlay solids are drawn in a dedicated pass with a cleared depth buffer so they
                        // remain visible through the mesh yet self-occlude correctly.
                        if item.debugSkeletonDepthMode == .overlay, useOverlaySolidsPass {
                            break
                        }

                        let parents = skelLines.jointParents
                        let hovered = item.debugHoveredSkeletonBone
                        let selected = item.debugSelectedSkeletonBone

                        @inline(__always)
                        func colorForChildJoint(_ i: Int) -> SIMD3<Float> {
                            if selected == i { return item.debugSkeletonSelectedColor }
                            if hovered == i { return item.debugSkeletonHoverColor }
                            return item.debugSkeletonBaseColor
                        }

                        @inline(__always)
                        func colorForJoint(_ j: Int) -> SIMD3<Float> {
                            if let s = selected, s >= 0, s < parents.count {
                                let p = parents[s]
                                if j == s || j == p { return item.debugSkeletonSelectedColor }
                            }
                            if let h = hovered, h >= 0, h < parents.count {
                                let p = parents[h]
                                if j == h || j == p { return item.debugSkeletonHoverColor }
                            }
                            return item.debugSkeletonBaseColor
                        }

                        let rodVertices = Self.makeSkeletonRodTriangleVerticesColored(
                            skeleton: skelLines,
                            jointMatricesModel: skinMats,
                            radiusModel: rodRadiusModel,
                            sides: rodSides,
                            capped: true,
                            colorForChildJoint: colorForChildJoint
                        )

                        let sphereVertices = Self.makeSkeletonJointSphereTriangleVertices(
                            skeleton: skelLines,
                            jointMatricesModel: skinMats,
                            radiusModel: rodRadiusModel * max(0.01, sphereRadiusScale),
                            slices: sphereSlices,
                            stacks: sphereStacks,
                            colorForJoint: colorForJoint
                        )

                        let solidVertices = rodVertices + sphereVertices
                        if solidVertices.isEmpty { break }

                        enc.setRenderPipelineState(pipelineLit)
                        let solidDepthState = (item.debugSkeletonDepthMode == .depthTest) ? depthStateOverlaySolids : depthStateOverlayLines
                        enc.setDepthStencilState(solidDepthState)

                        let mv3 = simd_float3x3(columns: (
                            SIMD3<Float>(viewModel.columns.0.x, viewModel.columns.0.y, viewModel.columns.0.z),
                            SIMD3<Float>(viewModel.columns.1.x, viewModel.columns.1.y, viewModel.columns.1.z),
                            SIMD3<Float>(viewModel.columns.2.x, viewModel.columns.2.y, viewModel.columns.2.z)
                        ))
                        let normalMatrix = simd_transpose(simd_inverse(mv3))
                        var meshU = MeshUniformsLit(mvp: mvp, modelView: viewModel, normalMatrix: normalMatrix)
                        enc.setVertexBytes(&meshU, length: MemoryLayout<MeshUniformsLit>.stride, index: 1)

                        let vc = bindDynamicLineVertices(solidVertices, encoder: enc, at: 0)
                        if vc > 0 {
                            enc.setCullMode(.none)
                            enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: vc)
                            enc.setCullMode(.back)
                        }

                    case .rods3DJointSpheresFixedWorld(let rodRadiusWorld, let rodSides, let sphereRadiusScale, let sphereSlices, let sphereStacks):
                        if item.debugSkeletonDepthMode == .overlay, useOverlaySolidsPass {
                            break
                        }

                        let parents = skelLines.jointParents
                        let hovered = item.debugHoveredSkeletonBone
                        let selected = item.debugSelectedSkeletonBone

                        @inline(__always)
                        func colorForChildJoint(_ i: Int) -> SIMD3<Float> {
                            if selected == i { return item.debugSkeletonSelectedColor }
                            if hovered == i { return item.debugSkeletonHoverColor }
                            return item.debugSkeletonBaseColor
                        }

                        @inline(__always)
                        func colorForJoint(_ j: Int) -> SIMD3<Float> {
                            if let s = selected, s >= 0, s < parents.count {
                                let p = parents[s]
                                if j == s || j == p { return item.debugSkeletonSelectedColor }
                            }
                            if let h = hovered, h >= 0, h < parents.count {
                                let p = parents[h]
                                if j == h || j == p { return item.debugSkeletonHoverColor }
                            }
                            return item.debugSkeletonBaseColor
                        }

                        let jointPositionsWorld = Self.makeSkeletonJointPositions(
                            skeleton: skelLines,
                            jointMatricesModel: skinMats,
                            objectToWorld: item.modelMatrix
                        )
                        let rodVertices = Self.makeSkeletonRodTriangleVerticesColored(
                            jointParents: parents,
                            jointPositions: jointPositionsWorld,
                            radius: rodRadiusWorld,
                            sides: rodSides,
                            capped: true,
                            colorForChildJoint: colorForChildJoint
                        )
                        let sphereVertices = Self.makeSkeletonJointSphereTriangleVertices(
                            jointPositions: jointPositionsWorld,
                            radius: rodRadiusWorld * max(0.01, sphereRadiusScale),
                            slices: sphereSlices,
                            stacks: sphereStacks,
                            colorForJoint: colorForJoint
                        )

                        let solidVertices = rodVertices + sphereVertices
                        if solidVertices.isEmpty { break }

                        enc.setRenderPipelineState(pipelineLit)
                        let solidDepthState = (item.debugSkeletonDepthMode == .depthTest) ? depthStateOverlaySolids : depthStateOverlayLines
                        enc.setDepthStencilState(solidDepthState)

                        let view = passCamera.viewMatrix
                        let view3 = simd_float3x3(columns: (
                            SIMD3<Float>(view.columns.0.x, view.columns.0.y, view.columns.0.z),
                            SIMD3<Float>(view.columns.1.x, view.columns.1.y, view.columns.1.z),
                            SIMD3<Float>(view.columns.2.x, view.columns.2.y, view.columns.2.z)
                        ))
                        let normalMatrix = simd_transpose(simd_inverse(view3))
                        var meshU = MeshUniformsLit(mvp: proj * view, modelView: view, normalMatrix: normalMatrix)
                        enc.setVertexBytes(&meshU, length: MemoryLayout<MeshUniformsLit>.stride, index: 1)

                        let vc = bindDynamicLineVertices(solidVertices, encoder: enc, at: 0)
                        if vc > 0 {
                            enc.setCullMode(.none)
                            enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: vc)
                            enc.setCullMode(.back)
                        }

                    case .octahedral3D(let radiusModel):
                        // Overlay solids are drawn in a dedicated pass with a cleared depth buffer so they
                        // remain visible through the mesh yet self-occlude correctly.
                        if item.debugSkeletonDepthMode == .overlay, useOverlaySolidsPass {
                            break
                        }

                        let octVertices = Self.makeSkeletonOctahedralTriangleVertices(
                            skeleton: skel,
                            color: skelColor,
                            jointMatricesModel: skinMats,
                            radiusModel: radiusModel
                        )

                        enc.setRenderPipelineState(pipelineLit)
                        // 3D solids need depth writes for correct self-occlusion.
                        // - depthTest: use the main depth buffer (occluded by mesh)
                        // - overlay: fallback to the old overlay behavior if the overlay solids pass isn't available
                        let solidDepthState = (item.debugSkeletonDepthMode == .depthTest) ? depthStateOverlaySolids : depthStateOverlayLines
                        enc.setDepthStencilState(solidDepthState)

                        let mv3 = simd_float3x3(columns: (
                            SIMD3<Float>(viewModel.columns.0.x, viewModel.columns.0.y, viewModel.columns.0.z),
                            SIMD3<Float>(viewModel.columns.1.x, viewModel.columns.1.y, viewModel.columns.1.z),
                            SIMD3<Float>(viewModel.columns.2.x, viewModel.columns.2.y, viewModel.columns.2.z)
                        ))
                        let normalMatrix = simd_transpose(simd_inverse(mv3))
                        var meshU = MeshUniformsLit(mvp: mvp, modelView: viewModel, normalMatrix: normalMatrix)
                        enc.setVertexBytes(&meshU, length: MemoryLayout<MeshUniformsLit>.stride, index: 1)

                        let vc = bindDynamicLineVertices(octVertices, encoder: enc, at: 0)
                        if vc > 0 {
                            enc.setCullMode(.none)
                            enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: vc)
                            enc.setCullMode(.back)
                        }
                    }

                    // Rotation gizmo (overlay): three thick rings (triangles), always on top.
                    //
                    // Important:
                    // - When overlay solids pass is enabled, we draw the gizmo there so it is above rods/oct.
                    if !useOverlaySolidsPass,
                       item.debugShowSkeletonRotationGizmo,
                       let selected = item.debugSelectedSkeletonBone {
                        let gizmoJoint = item.debugSkeletonGizmoJointIndex ?? selected
                        let basisOverrideModel: (x: SIMD3<Float>, y: SIMD3<Float>, z: SIMD3<Float>)? = {
                            guard item.debugSkeletonGizmoFacingMode == .screen else { return nil }
                            let invViewModel = simd_inverse(viewModel)
                            var right = SIMD3<Float>(invViewModel.columns.0.x, invViewModel.columns.0.y, invViewModel.columns.0.z)
                            var up = SIMD3<Float>(invViewModel.columns.1.x, invViewModel.columns.1.y, invViewModel.columns.1.z)
                            let r2 = simd_length_squared(right)
                            if r2 > 1e-12 { right /= sqrt(r2) } else { right = SIMD3<Float>(1, 0, 0) }
                            up -= right * simd_dot(right, up)
                            let u2 = simd_length_squared(up)
                            if u2 > 1e-12 { up /= sqrt(u2) } else { up = SIMD3<Float>(0, 1, 0) }
                            var forward = simd_cross(right, up)
                            let f2 = simd_length_squared(forward)
                            if f2 > 1e-12 { forward /= sqrt(f2) } else { forward = SIMD3<Float>(0, 0, 1) }
                            return (right, up, forward)
                        }()
                        let gizmoVerts = Self.makeSkeletonRotationGizmoRingTriangleVertices(
                            skeleton: skel,
                            jointMatricesModel: skinMats,
                            jointIndex: gizmoJoint,
                            hotAxis: item.debugGizmoHotAxis,
                            activeAxis: item.debugGizmoActiveAxis,
                            gizmoFacingMode: item.debugSkeletonGizmoFacingMode,
                            fixedSizeEnabled: item.debugSkeletonGizmoFixedSizeEnabled,
                            fixedDiameterPx: item.debugSkeletonGizmoFixedDiameterPx,
                            fixedWorldRadiusEnabled: item.debugSkeletonGizmoFixedWorldRadiusEnabled,
                            fixedWorldRadius: item.debugSkeletonGizmoFixedWorldRadius,
                            basisOverrideModel: basisOverrideModel,
                            viewModel: viewModel,
                            proj: proj,
                            viewportRectPxTopLeft: r
                        )
#if DEBUG
                        if gizmoDebugLogRemaining > 0 {
                            gizmoDebugLogRemaining -= 1
                            print("[Gizmo] mainpass enter mesh=\(item.mesh) selectedJoint=\(selected) verts=\(gizmoVerts.count)")
                        }
#endif
                        if !gizmoVerts.isEmpty {
                            enc.setRenderPipelineState(pipelineUnlit)
                            enc.setDepthStencilState(depthStateOverlayLines)
                            var uniformsGizmo = Uniforms(mvp: mvp)
                            enc.setVertexBytes(&uniformsGizmo, length: MemoryLayout<Uniforms>.stride, index: 1)
                            let vc = bindDynamicLineVertices(gizmoVerts, encoder: enc, at: 0)
                            if vc > 0 {
                                enc.setCullMode(.none)
                                enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: vc)
                                enc.setCullMode(.back)
                            }
                        }
                    }
                }
            }
        }

        for vp in layout.viewports {
            drawRectPass(rectPxTopLeft: vp.rectPxTopLeft,
                         camera: camera,
                         lighting: lighting,
                         items: items,
                         debugLineBatches: debugLineBatches)
        }

        for pass in extraPasses {
            drawRectPass(rectPxTopLeft: pass.rectPxTopLeft,
                         camera: pass.camera,
                         lighting: pass.lighting,
                         items: pass.items,
                         debugLineBatches: pass.debugLineBatches)
        }

        // Screen-space outline overlay (optional): drawn after 3D, before UI.
        if !useOverlaySolidsPass, let outline, let maskTex = outlineMaskTexture {
            let W = rtW
            let H = rtH
            if W > 1, H > 1 {
                enc.setViewport(MTLViewport(originX: 0,
                                            originY: 0,
                                            width: Double(W),
                                            height: Double(H),
                                            znear: 0,
                                            zfar: 1))
                enc.setRenderPipelineState(pipelineOutline)
                enc.setDepthStencilState(depthStateOverlayLines)
                enc.setCullMode(.none)
                enc.setFragmentTexture(maskTex, index: 0)
                enc.setFragmentSamplerState(samplerOutline, index: 0)
                var u = OutlineUniforms(
                    invTexSize: SIMD2<Float>(1.0 / Float(W), 1.0 / Float(H)),
                    thicknessPx: UInt32(max(1, outline.thicknessPx)),
                    color: outline.color,
                    _pad: 0
                )
                enc.setFragmentBytes(&u, length: MemoryLayout<OutlineUniforms>.stride, index: 0)
                enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
                enc.setCullMode(.back)
            }
        }

        // 4) UI overlay (optional): drawn once in full-window pixel space.
        //
        // If we're going to run an overlay solids pass (for 3D skeleton rods), we draw UI there so it
        // remains the topmost layer.
        if !useOverlaySolidsPass, let ui, !ui.drawList.isEmpty {
            let W = rtW
            let H = rtH
            if W > 1, H > 1 {
                enc.setViewport(MTLViewport(originX: 0,
                                            originY: 0,
                                            width: Double(W),
                                            height: Double(H),
                                            znear: 0,
                                            zfar: 1))

                enc.setRenderPipelineState(pipelineUI)
                enc.setDepthStencilState(depthStateOverlayLines)
                enc.setCullMode(.none)

                var u = UIUniforms(viewportSizePx: SIMD2<Float>(Float(W), Float(H)))
                enc.setVertexBytes(&u, length: MemoryLayout<UIUniforms>.stride, index: 1)

                _ = bindDynamicUIVertices(ui.drawList.vertices, encoder: enc, at: 0)
                if let idx = bindDynamicUIIndices(ui.drawList.indices) {
                    enc.setFragmentTexture(ui.atlasTexture, index: 0)
                    enc.setFragmentSamplerState(samplerUI, index: 0)

                    let fullScissor = MTLScissorRect(
                        x: 0,
                        y: 0,
                        width: max(0, Int(W)),
                        height: max(0, Int(H))
                    )

                    for cmd in ui.drawList.cmds {
                        let scissor: MTLScissorRect = {
                            guard let r = cmd.scissorRectPxTopLeft else { return fullScissor }
                            let x0 = max(0, min(Int(floor(r.minX)), Int(W)))
                            let y0 = max(0, min(Int(floor(r.minY)), Int(H)))
                            let x1 = max(0, min(Int(ceil(r.maxX)), Int(W)))
                            let y1 = max(0, min(Int(ceil(r.maxY)), Int(H)))
                            let w = max(0, x1 - x0)
                            let h = max(0, y1 - y0)
                            if w == 0 || h == 0 { return MTLScissorRect(x: 0, y: 0, width: 0, height: 0) }
                            return MTLScissorRect(x: x0, y: y0, width: w, height: h)
                        }()
                        enc.setScissorRect(scissor)

                        let indexOffsetBytes = idx.offset + cmd.indexOffset * MemoryLayout<UInt32>.stride
                        enc.drawIndexedPrimitives(type: .triangle,
                                                  indexCount: cmd.indexCount,
                                                  indexType: .uint32,
                                                  indexBuffer: idx.buffer,
                                                  indexBufferOffset: indexOffsetBytes)
                    }
                }
            }
        }

        enc.endEncoding()

        // 5) Overlay solids pass (optional): draw 3D skeleton solids with an isolated depth buffer.
        if useOverlaySolidsPass, let depth1x = overlayDepthTex1x {
            let rpd2 = MTLRenderPassDescriptor()
            if let a = rpd2.colorAttachments[0] {
                a.texture = drawable.texture
                a.loadAction = .load
                a.storeAction = .store
            }
            if let d = rpd2.depthAttachment {
                d.texture = depth1x
                d.loadAction = .clear
                d.storeAction = .dontCare
                d.clearDepth = 1.0
            }

            if let enc2 = cmd.makeRenderCommandEncoder(descriptor: rpd2) {
                enc2.setCullMode(.back)
                enc2.setFrontFacing(.counterClockwise)

                let rtBounds2 = rtBoundsPxTopLeft
                let windowPxH2 = windowPxH

                func drawOverlaySolidsRectPass(
                    rectPxTopLeft r: CGRect,
                    camera passCamera: RenderCamera,
                    lighting passLighting: RenderLightingRig,
                    items passItems: [RenderItem]
                ) {
                    // Only draw if there are overlay skeleton solids in this pass.
                    let hasOverlaySolids = passItems.contains(where: { it in
                        guard it.debugDrawSkeleton, it.debugSkeletonDepthMode == .overlay else { return false }
                        switch it.debugSkeletonStyle {
                        case .rods3D(_, _, _), .rods3DJointSpheres(_, _, _, _, _), .rods3DJointSpheresFixedWorld(_, _, _, _, _), .octahedral3D(_):
                            return true
                        case .lines:
                            return false
                        }
                    })
                    if !hasOverlaySolids { return }

                    let r = r.intersection(rtBounds2)
                    if r.size.width <= 0 || r.size.height <= 0 { return }

                    let metalY = Double(windowPxH2 - (r.origin.y + r.size.height))
                    enc2.setViewport(MTLViewport(
                        originX: Double(r.origin.x),
                        originY: metalY,
                        width: Double(r.size.width),
                        height: Double(r.size.height),
                        znear: 0,
                        zfar: 1
                    ))

                    let aspect = Float(r.size.width / r.size.height)
                    let proj = passCamera.projectionMatrix(aspect: aspect)

                    // Lit solids need lighting uniforms (VIEW space).
                    bindDynamicLightingUniforms(rig: passLighting, viewMatrix: passCamera.viewMatrix, encoder: enc2, at: 2)

                    for item in passItems {
                        guard item.debugDrawSkeleton, item.debugSkeletonDepthMode == .overlay else { continue }
                        guard let skel = getOrLoadSkeletonDebugData(item.mesh) else { continue }

                        let viewModel = passCamera.viewMatrix * item.modelMatrix
                        let mvp = proj * viewModel

                        let skinMats: [simd_float4x4]? = {
                            if let explicit = item.jointMatricesModel { return explicit }
                            if item.skinningMode == .restPose { return getOrLoadRestPoseJointMatrices(item.mesh) }
                            return nil
                        }()

                        let skelColor = item.debugSkeletonBaseColor
                        let solidVertices: [VertexPCN] = {
                            switch item.debugSkeletonStyle {
                            case .rods3D(let radiusModel, let sides, let capped):
                                let skelLines = GltfSkeletonLoader.SkeletonLines(
                                    jointParents: skel.jointParents,
                                    jointPositionsModel: skel.jointBindPositionsModel
                                )
                                return Self.makeSkeletonRodTriangleVertices(
                                    skeleton: skelLines,
                                    color: skelColor,
                                    jointMatricesModel: skinMats,
                                    radiusModel: radiusModel,
                                    sides: sides,
                                    capped: capped
                                )
                            case .rods3DJointSpheres(let rodRadiusModel, let rodSides, let sphereRadiusScale, let sphereSlices, let sphereStacks):
                                let skelLines = GltfSkeletonLoader.SkeletonLines(
                                    jointParents: skel.jointParents,
                                    jointPositionsModel: skel.jointBindPositionsModel
                                )
                                let parents = skelLines.jointParents
                                let hovered = item.debugHoveredSkeletonBone
                                let selected = item.debugSelectedSkeletonBone

                                @inline(__always)
                                func colorForChildJoint(_ i: Int) -> SIMD3<Float> {
                                    if selected == i { return item.debugSkeletonSelectedColor }
                                    if hovered == i { return item.debugSkeletonHoverColor }
                                    return item.debugSkeletonBaseColor
                                }

                                @inline(__always)
                                func colorForJoint(_ j: Int) -> SIMD3<Float> {
                                    if let s = selected, s >= 0, s < parents.count {
                                        let p = parents[s]
                                        if j == s || j == p { return item.debugSkeletonSelectedColor }
                                    }
                                    if let h = hovered, h >= 0, h < parents.count {
                                        let p = parents[h]
                                        if j == h || j == p { return item.debugSkeletonHoverColor }
                                    }
                                    return item.debugSkeletonBaseColor
                                }

                                let rodVertices = Self.makeSkeletonRodTriangleVerticesColored(
                                    skeleton: skelLines,
                                    jointMatricesModel: skinMats,
                                    radiusModel: rodRadiusModel,
                                    sides: rodSides,
                                    capped: true,
                                    colorForChildJoint: colorForChildJoint
                                )
                                let sphereVertices = Self.makeSkeletonJointSphereTriangleVertices(
                                    skeleton: skelLines,
                                    jointMatricesModel: skinMats,
                                    radiusModel: rodRadiusModel * max(0.01, sphereRadiusScale),
                                    slices: sphereSlices,
                                    stacks: sphereStacks,
                                    colorForJoint: colorForJoint
                                )
                                return rodVertices + sphereVertices
                            case .rods3DJointSpheresFixedWorld(let rodRadiusWorld, let rodSides, let sphereRadiusScale, let sphereSlices, let sphereStacks):
                                let skelLines = GltfSkeletonLoader.SkeletonLines(
                                    jointParents: skel.jointParents,
                                    jointPositionsModel: skel.jointBindPositionsModel
                                )
                                let parents = skelLines.jointParents
                                let hovered = item.debugHoveredSkeletonBone
                                let selected = item.debugSelectedSkeletonBone

                                @inline(__always)
                                func colorForChildJoint(_ i: Int) -> SIMD3<Float> {
                                    if selected == i { return item.debugSkeletonSelectedColor }
                                    if hovered == i { return item.debugSkeletonHoverColor }
                                    return item.debugSkeletonBaseColor
                                }

                                @inline(__always)
                                func colorForJoint(_ j: Int) -> SIMD3<Float> {
                                    if let s = selected, s >= 0, s < parents.count {
                                        let p = parents[s]
                                        if j == s || j == p { return item.debugSkeletonSelectedColor }
                                    }
                                    if let h = hovered, h >= 0, h < parents.count {
                                        let p = parents[h]
                                        if j == h || j == p { return item.debugSkeletonHoverColor }
                                    }
                                    return item.debugSkeletonBaseColor
                                }

                                let jointPositionsWorld = Self.makeSkeletonJointPositions(
                                    skeleton: skelLines,
                                    jointMatricesModel: skinMats,
                                    objectToWorld: item.modelMatrix
                                )
                                let rodVertices = Self.makeSkeletonRodTriangleVerticesColored(
                                    jointParents: parents,
                                    jointPositions: jointPositionsWorld,
                                    radius: rodRadiusWorld,
                                    sides: rodSides,
                                    capped: true,
                                    colorForChildJoint: colorForChildJoint
                                )
                                let sphereVertices = Self.makeSkeletonJointSphereTriangleVertices(
                                    jointPositions: jointPositionsWorld,
                                    radius: rodRadiusWorld * max(0.01, sphereRadiusScale),
                                    slices: sphereSlices,
                                    stacks: sphereStacks,
                                    colorForJoint: colorForJoint
                                )
                                return rodVertices + sphereVertices
                            case .octahedral3D(let radiusModel):
                                return Self.makeSkeletonOctahedralTriangleVertices(
                                    skeleton: skel,
                                    color: skelColor,
                                    jointMatricesModel: skinMats,
                                    radiusModel: radiusModel
                                )
                            case .lines:
                                return []
                            }
                        }()
                        if solidVertices.isEmpty { continue }

                        enc2.setRenderPipelineState(pipelineLit1x)
                        enc2.setDepthStencilState(depthStateOverlaySolids)

                        let usesWorldSpaceSolid: Bool = {
                            switch item.debugSkeletonStyle {
                            case .rods3DJointSpheresFixedWorld(_, _, _, _, _):
                                return true
                            default:
                                return false
                            }
                        }()
                        let shadingModelView = usesWorldSpaceSolid ? passCamera.viewMatrix : viewModel
                        let shadingMvp = usesWorldSpaceSolid ? (proj * passCamera.viewMatrix) : mvp
                        let mv3 = simd_float3x3(columns: (
                            SIMD3<Float>(shadingModelView.columns.0.x, shadingModelView.columns.0.y, shadingModelView.columns.0.z),
                            SIMD3<Float>(shadingModelView.columns.1.x, shadingModelView.columns.1.y, shadingModelView.columns.1.z),
                            SIMD3<Float>(shadingModelView.columns.2.x, shadingModelView.columns.2.y, shadingModelView.columns.2.z)
                        ))
                        let normalMatrix = simd_transpose(simd_inverse(mv3))
                        var meshU = MeshUniformsLit(mvp: shadingMvp, modelView: shadingModelView, normalMatrix: normalMatrix)
                        enc2.setVertexBytes(&meshU, length: MemoryLayout<MeshUniformsLit>.stride, index: 1)

                        let vc = bindDynamicLineVertices(solidVertices, encoder: enc2, at: 0)
                        if vc > 0 {
                            enc2.setCullMode(.none)
                            enc2.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: vc)
                            enc2.setCullMode(.back)
                        }
                    }
                }

                func drawOverlayGizmoRectPass(
                    rectPxTopLeft r: CGRect,
                    camera passCamera: RenderCamera,
                    items passItems: [RenderItem]
                ) {
                    // Only draw if any item requests gizmo.
                    let hasGizmo = passItems.contains(where: { it in
                        it.debugDrawSkeleton && it.debugShowSkeletonRotationGizmo && it.debugSelectedSkeletonBone != nil
                    })
                    if !hasGizmo { return }

                    let r = r.intersection(rtBounds2)
                    if r.size.width <= 0 || r.size.height <= 0 { return }

                    let metalY = Double(windowPxH2 - (r.origin.y + r.size.height))
                    enc2.setViewport(MTLViewport(
                        originX: Double(r.origin.x),
                        originY: metalY,
                        width: Double(r.size.width),
                        height: Double(r.size.height),
                        znear: 0,
                        zfar: 1
                    ))

                    let aspect = Float(r.size.width / r.size.height)
                    let proj = passCamera.projectionMatrix(aspect: aspect)

                    enc2.setRenderPipelineState(pipelineUnlit1x)
                    enc2.setDepthStencilState(depthStateOverlayLines)
                    enc2.setCullMode(.none)

                    for item in passItems {
                        guard item.debugDrawSkeleton,
                              item.debugShowSkeletonRotationGizmo,
                              let selected = item.debugSelectedSkeletonBone else { continue }
                        guard let skel = getOrLoadSkeletonDebugData(item.mesh) else { continue }

                        let skinMats: [simd_float4x4]? = {
                            if let explicit = item.jointMatricesModel { return explicit }
                            if item.skinningMode == .restPose { return getOrLoadRestPoseJointMatrices(item.mesh) }
                            return nil
                        }()

                        let gizmoJoint = item.debugSkeletonGizmoJointIndex ?? selected
                        let viewModel = passCamera.viewMatrix * item.modelMatrix
                        let mvp = proj * viewModel
                        let basisOverrideModel: (x: SIMD3<Float>, y: SIMD3<Float>, z: SIMD3<Float>)? = {
                            guard item.debugSkeletonGizmoFacingMode == .screen else { return nil }
                            let invViewModel = simd_inverse(viewModel)
                            var right = SIMD3<Float>(invViewModel.columns.0.x, invViewModel.columns.0.y, invViewModel.columns.0.z)
                            var up = SIMD3<Float>(invViewModel.columns.1.x, invViewModel.columns.1.y, invViewModel.columns.1.z)
                            let r2 = simd_length_squared(right)
                            if r2 > 1e-12 { right /= sqrt(r2) } else { right = SIMD3<Float>(1, 0, 0) }
                            up -= right * simd_dot(right, up)
                            let u2 = simd_length_squared(up)
                            if u2 > 1e-12 { up /= sqrt(u2) } else { up = SIMD3<Float>(0, 1, 0) }
                            var forward = simd_cross(right, up)
                            let f2 = simd_length_squared(forward)
                            if f2 > 1e-12 { forward /= sqrt(f2) } else { forward = SIMD3<Float>(0, 0, 1) }
                            return (right, up, forward)
                        }()

                        let gizmoVerts = Self.makeSkeletonRotationGizmoRingTriangleVertices(
                            skeleton: skel,
                            jointMatricesModel: skinMats,
                            jointIndex: gizmoJoint,
                            hotAxis: item.debugGizmoHotAxis,
                            activeAxis: item.debugGizmoActiveAxis,
                            gizmoFacingMode: item.debugSkeletonGizmoFacingMode,
                            fixedSizeEnabled: item.debugSkeletonGizmoFixedSizeEnabled,
                            fixedDiameterPx: item.debugSkeletonGizmoFixedDiameterPx,
                            fixedWorldRadiusEnabled: item.debugSkeletonGizmoFixedWorldRadiusEnabled,
                            fixedWorldRadius: item.debugSkeletonGizmoFixedWorldRadius,
                            basisOverrideModel: basisOverrideModel,
                            viewModel: viewModel,
                            proj: proj,
                            viewportRectPxTopLeft: r
                        )
#if DEBUG
                        if gizmoDebugLogRemaining > 0 {
                            gizmoDebugLogRemaining -= 1
                            print("[Gizmo] overlaypass enter mesh=\(item.mesh) selectedJoint=\(selected) verts=\(gizmoVerts.count)")
                        }
#endif
                        if gizmoVerts.isEmpty { continue }

                        var uniformsGizmo = Uniforms(mvp: mvp)
                        enc2.setVertexBytes(&uniformsGizmo, length: MemoryLayout<Uniforms>.stride, index: 1)
                        let vc = bindDynamicLineVertices(gizmoVerts, encoder: enc2, at: 0)
                        if vc > 0 {
                            enc2.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: vc)
                        }
                    }

                    enc2.setCullMode(.back)
                }

                for vp in layout.viewports {
                    drawOverlaySolidsRectPass(rectPxTopLeft: vp.rectPxTopLeft,
                                              camera: camera,
                                              lighting: lighting,
                                              items: items)
                }

                for pass in extraPasses {
                    drawOverlaySolidsRectPass(rectPxTopLeft: pass.rectPxTopLeft,
                                              camera: pass.camera,
                                              lighting: pass.lighting,
                                              items: pass.items)
                }

                for vp in layout.viewports {
                    drawOverlayGizmoRectPass(rectPxTopLeft: vp.rectPxTopLeft,
                                             camera: camera,
                                             items: items)
                }

                for pass in extraPasses {
                    drawOverlayGizmoRectPass(rectPxTopLeft: pass.rectPxTopLeft,
                                             camera: pass.camera,
                                             items: pass.items)
                }

                // Screen-space outline overlay (optional): draw after overlay solids/gizmo, before UI.
                if let outline, let maskTex = outlineMaskTexture {
                    let W = rtW
                    let H = rtH
                    if W > 1, H > 1 {
                        enc2.setViewport(MTLViewport(originX: 0,
                                                     originY: 0,
                                                     width: Double(W),
                                                     height: Double(H),
                                                     znear: 0,
                                                     zfar: 1))
                        enc2.setRenderPipelineState(pipelineOutline1x)
                        enc2.setDepthStencilState(depthStateOverlayLines)
                        enc2.setCullMode(.none)
                        enc2.setFragmentTexture(maskTex, index: 0)
                        enc2.setFragmentSamplerState(samplerOutline, index: 0)
                        var u = OutlineUniforms(
                            invTexSize: SIMD2<Float>(1.0 / Float(W), 1.0 / Float(H)),
                            thicknessPx: UInt32(max(1, outline.thicknessPx)),
                            color: outline.color,
                            _pad: 0
                        )
                        enc2.setFragmentBytes(&u, length: MemoryLayout<OutlineUniforms>.stride, index: 0)
                        enc2.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
                        enc2.setCullMode(.back)
                    }
                }

                // UI overlay (optional): drawn once in full-window pixel space.
                if let ui, !ui.drawList.isEmpty {
                    let W = rtW
                    let H = rtH
                    if W > 1, H > 1 {
                        enc2.setViewport(MTLViewport(originX: 0,
                                                     originY: 0,
                                                     width: Double(W),
                                                     height: Double(H),
                                                     znear: 0,
                                                     zfar: 1))

                        enc2.setRenderPipelineState(pipelineUI1x)
                        enc2.setDepthStencilState(depthStateOverlayLines)
                        enc2.setCullMode(.none)

                        var u = UIUniforms(viewportSizePx: SIMD2<Float>(Float(W), Float(H)))
                        enc2.setVertexBytes(&u, length: MemoryLayout<UIUniforms>.stride, index: 1)

                        _ = bindDynamicUIVertices(ui.drawList.vertices, encoder: enc2, at: 0)
                        if let idx = bindDynamicUIIndices(ui.drawList.indices) {
                            enc2.setFragmentTexture(ui.atlasTexture, index: 0)
                            enc2.setFragmentSamplerState(samplerUI, index: 0)

                            let fullScissor = MTLScissorRect(
                                x: 0,
                                y: 0,
                                width: max(0, Int(W)),
                                height: max(0, Int(H))
                            )

                            for cmd in ui.drawList.cmds {
                                let scissor: MTLScissorRect = {
                                    guard let r = cmd.scissorRectPxTopLeft else { return fullScissor }
                                    let x0 = max(0, min(Int(floor(r.minX)), Int(W)))
                                    let y0 = max(0, min(Int(floor(r.minY)), Int(H)))
                                    let x1 = max(0, min(Int(ceil(r.maxX)), Int(W)))
                                    let y1 = max(0, min(Int(ceil(r.maxY)), Int(H)))
                                    let w = max(0, x1 - x0)
                                    let h = max(0, y1 - y0)
                                    if w == 0 || h == 0 { return MTLScissorRect(x: 0, y: 0, width: 0, height: 0) }
                                    return MTLScissorRect(x: x0, y: y0, width: w, height: h)
                                }()
                                enc2.setScissorRect(scissor)

                                let indexOffsetBytes = idx.offset + cmd.indexOffset * MemoryLayout<UInt32>.stride
                                enc2.drawIndexedPrimitives(type: .triangle,
                                                           indexCount: cmd.indexCount,
                                                           indexType: .uint32,
                                                           indexBuffer: idx.buffer,
                                                           indexBufferOffset: indexOffsetBytes)
                            }
                        }
                    }
                }

                enc2.endEncoding()
            }
        }

        cmd.present(drawable)
        cmd.commit()
    }

    // MARK: - Builders

    private static func makeVertexDescriptorPCN() -> MTLVertexDescriptor {
        let vd = MTLVertexDescriptor()
        vd.attributes[0].format = .float3
        vd.attributes[0].offset = 0
        vd.attributes[0].bufferIndex = 0
        vd.attributes[1].format = .float3
        vd.attributes[1].offset = MemoryLayout<SIMD3<Float>>.stride
        vd.attributes[1].bufferIndex = 0
        vd.attributes[2].format = .float3
        vd.attributes[2].offset = MemoryLayout<SIMD3<Float>>.stride * 2
        vd.attributes[2].bufferIndex = 0
        vd.layouts[0].stride = MemoryLayout<VertexPCN>.stride
        vd.layouts[0].stepFunction = .perVertex
        return vd
    }

    private static func makeVertexDescriptorSkinned() -> MTLVertexDescriptor {
        let vd = MTLVertexDescriptor()
        vd.attributes[0].format = .float3
        vd.attributes[0].offset = MemoryLayout<VertexSkinned>.offset(of: \.position) ?? 0
        vd.attributes[0].bufferIndex = 0

        vd.attributes[1].format = .float3
        vd.attributes[1].offset = MemoryLayout<VertexSkinned>.offset(of: \.color) ?? (MemoryLayout<SIMD3<Float>>.stride)
        vd.attributes[1].bufferIndex = 0

        vd.attributes[2].format = .float3
        vd.attributes[2].offset = MemoryLayout<VertexSkinned>.offset(of: \.normal) ?? (MemoryLayout<SIMD3<Float>>.stride * 2)
        vd.attributes[2].bufferIndex = 0

        vd.attributes[3].format = .uchar4
        vd.attributes[3].offset = MemoryLayout<VertexSkinned>.offset(of: \.joints0) ?? 0
        vd.attributes[3].bufferIndex = 0

        vd.attributes[4].format = .float4
        vd.attributes[4].offset = MemoryLayout<VertexSkinned>.offset(of: \.weights0) ?? 0
        vd.attributes[4].bufferIndex = 0

        vd.layouts[0].stride = MemoryLayout<VertexSkinned>.stride
        vd.layouts[0].stepFunction = .perVertex
        return vd
    }

    private static func makeVertexDescriptorUI() -> MTLVertexDescriptor {
        let vd = MTLVertexDescriptor()
        vd.attributes[0].format = .float2
        vd.attributes[0].offset = MemoryLayout<RenderUIVertex>.offset(of: \.posPx) ?? 0
        vd.attributes[0].bufferIndex = 0

        vd.attributes[1].format = .float2
        vd.attributes[1].offset = MemoryLayout<RenderUIVertex>.offset(of: \.uv) ?? MemoryLayout<SIMD2<Float>>.stride
        vd.attributes[1].bufferIndex = 0

        vd.attributes[2].format = .float4
        vd.attributes[2].offset = MemoryLayout<RenderUIVertex>.offset(of: \.color) ?? (MemoryLayout<SIMD2<Float>>.stride * 2)
        vd.attributes[2].bufferIndex = 0

        vd.layouts[0].stride = MemoryLayout<RenderUIVertex>.stride
        vd.layouts[0].stepFunction = .perVertex
        return vd
    }

    private static func makePipeline(
        device: MTLDevice,
        view: MTKView,
        vertexFnName: String,
        fragmentFnName: String,
        vertexDescriptor: MTLVertexDescriptor,
        label: String,
        /// Override MSAA sample count (defaults to `view.sampleCount`).
        sampleCount: Int? = nil
    ) -> MTLRenderPipelineState {
        guard let library = device.makeDefaultLibrary() else {
            fatalError("Failed to create default Metal library (missing .metal sources?)")
        }
        guard let vertexFn = library.makeFunction(name: vertexFnName),
              let fragFn = library.makeFunction(name: fragmentFnName) else {
            fatalError("Failed to find Metal shader functions (\(vertexFnName) / \(fragmentFnName))")
        }

        let desc = MTLRenderPipelineDescriptor()
        desc.label = label
        desc.vertexFunction = vertexFn
        desc.fragmentFunction = fragFn
        desc.vertexDescriptor = vertexDescriptor
        desc.colorAttachments[0].pixelFormat = view.colorPixelFormat
        desc.depthAttachmentPixelFormat = view.depthStencilPixelFormat
        desc.sampleCount = sampleCount ?? view.sampleCount

        do {
            return try device.makeRenderPipelineState(descriptor: desc)
        } catch {
            fatalError("Failed to create render pipeline state: \(error)")
        }
    }

    private static func makePipelineExplicit(
        device: MTLDevice,
        vertexFnName: String,
        fragmentFnName: String,
        vertexDescriptor: MTLVertexDescriptor,
        colorPixelFormat: MTLPixelFormat,
        depthPixelFormat: MTLPixelFormat,
        sampleCount: Int,
        label: String
    ) -> MTLRenderPipelineState {
        guard let library = device.makeDefaultLibrary() else {
            fatalError("Failed to create default Metal library (missing .metal sources?)")
        }
        guard let vertexFn = library.makeFunction(name: vertexFnName),
              let fragFn = library.makeFunction(name: fragmentFnName) else {
            fatalError("Failed to find Metal shader functions (\(vertexFnName) / \(fragmentFnName))")
        }

        let desc = MTLRenderPipelineDescriptor()
        desc.label = label
        desc.vertexFunction = vertexFn
        desc.fragmentFunction = fragFn
        desc.vertexDescriptor = vertexDescriptor
        desc.colorAttachments[0].pixelFormat = colorPixelFormat
        desc.depthAttachmentPixelFormat = depthPixelFormat
        desc.sampleCount = sampleCount

        do {
            return try device.makeRenderPipelineState(descriptor: desc)
        } catch {
            fatalError("Failed to create render pipeline state: \(error)")
        }
    }

    private static func makePipelineUI(
        device: MTLDevice,
        view: MTKView,
        vertexFnName: String,
        fragmentFnName: String,
        vertexDescriptor: MTLVertexDescriptor,
        label: String,
        /// Override MSAA sample count (defaults to `view.sampleCount`).
        sampleCount: Int? = nil
    ) -> MTLRenderPipelineState {
        guard let library = device.makeDefaultLibrary() else {
            fatalError("Failed to create default Metal library (missing .metal sources?)")
        }
        guard let vertexFn = library.makeFunction(name: vertexFnName),
              let fragFn = library.makeFunction(name: fragmentFnName) else {
            fatalError("Failed to find Metal shader functions (\(vertexFnName) / \(fragmentFnName))")
        }

        let desc = MTLRenderPipelineDescriptor()
        desc.label = label
        desc.vertexFunction = vertexFn
        desc.fragmentFunction = fragFn
        desc.vertexDescriptor = vertexDescriptor
        desc.colorAttachments[0].pixelFormat = view.colorPixelFormat
        desc.depthAttachmentPixelFormat = view.depthStencilPixelFormat
        desc.sampleCount = sampleCount ?? view.sampleCount

        // Straight-alpha blending.
        if let a = desc.colorAttachments[0] {
            a.isBlendingEnabled = true
            a.rgbBlendOperation = .add
            a.alphaBlendOperation = .add
            a.sourceRGBBlendFactor = .sourceAlpha
            a.destinationRGBBlendFactor = .oneMinusSourceAlpha
            a.sourceAlphaBlendFactor = .one
            a.destinationAlphaBlendFactor = .oneMinusSourceAlpha
        }

        do {
            return try device.makeRenderPipelineState(descriptor: desc)
        } catch {
            fatalError("Failed to create UI render pipeline state: \(error)")
        }
    }

    private static func makeDepthState(
        device: MTLDevice,
        compare: MTLCompareFunction = .less,
        writeEnabled: Bool = true
    ) -> MTLDepthStencilState {
        let desc = MTLDepthStencilDescriptor()
        desc.depthCompareFunction = compare
        desc.isDepthWriteEnabled = writeEnabled
        guard let state = device.makeDepthStencilState(descriptor: desc) else {
            fatalError("Failed to create depth state")
        }
        return state
    }

    private static func makeDefaultMatcapTexture(device: MTLDevice, size: Int = 256) -> MTLTexture {
        let dim = max(8, size)
        let desc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba8Unorm,
            width: dim,
            height: dim,
            mipmapped: false
        )
        desc.usage = [.shaderRead]
        guard let tex = device.makeTexture(descriptor: desc) else {
            fatalError("Failed to create default MatCap texture")
        }

        var rgba = [UInt8](repeating: 0, count: dim * dim * 4)
        let warm = SIMD3<Float>(0.92, 0.94, 1.00)
        let cool = SIMD3<Float>(0.24, 0.30, 0.40)
        let rim = SIMD3<Float>(0.86, 0.90, 0.98)

        for y in 0..<dim {
            let fy = (Float(y) / Float(dim - 1)) * 2.0 - 1.0
            for x in 0..<dim {
                let fx = (Float(x) / Float(dim - 1)) * 2.0 - 1.0
                let r2 = fx * fx + fy * fy
                let idx = (y * dim + x) * 4
                if r2 > 1.0 {
                    rgba[idx + 0] = 0
                    rgba[idx + 1] = 0
                    rgba[idx + 2] = 0
                    rgba[idx + 3] = 255
                    continue
                }

                let fz = sqrt(max(0.0, 1.0 - r2))
                let n = simd_normalize(SIMD3<Float>(fx, fy, fz))
                let hemi = max(0.0, n.z)
                let sky = max(0.0, n.y * 0.5 + 0.5)
                let rimMask = pow(max(0.0, 1.0 - hemi), 2.6)
                let spec = pow(max(0.0, simd_dot(n, simd_normalize(SIMD3<Float>(-0.25, 0.35, 0.90)))), 36.0)
                var rgb = cool + ((warm - cool) * sky)
                rgb *= (0.35 + 0.65 * hemi)
                rgb += rim * (0.20 * rimMask)
                rgb += SIMD3<Float>(repeating: spec * 0.65)
                rgb = simd_clamp(rgb, SIMD3<Float>(repeating: 0.0), SIMD3<Float>(repeating: 1.0))

                rgba[idx + 0] = UInt8(rgb.x * 255.0)
                rgba[idx + 1] = UInt8(rgb.y * 255.0)
                rgba[idx + 2] = UInt8(rgb.z * 255.0)
                rgba[idx + 3] = 255
            }
        }

        rgba.withUnsafeBytes { bytes in
            if let base = bytes.baseAddress {
                tex.replace(
                    region: MTLRegionMake2D(0, 0, dim, dim),
                    mipmapLevel: 0,
                    withBytes: base,
                    bytesPerRow: dim * 4
                )
            }
        }
        tex.label = "Default.MatCap"
        return tex
    }

    static func makeObjMesh(
        device: MTLDevice,
        resourceName: String,
        resourceExtension: String
    ) -> MeshGPU? {
        // Try bundle root first, then try the "GameEngine_Ver_1" subdirectory (Xcode may preserve folder structure).
        let url = Bundle.main.url(forResource: resourceName, withExtension: resourceExtension)
            ?? Bundle.main.url(forResource: resourceName, withExtension: resourceExtension, subdirectory: "GameEngine_Ver_1")

        guard let url else {
#if DEBUG
            print("[Renderer] OBJ resource not found in bundle: \(resourceName).\(resourceExtension)")
#endif
            return nil
        }

        do {
            let text = try String(contentsOf: url, encoding: .utf8)
            let parsed = Self.parseObjToFaceColoredMesh(text: text, importScale: 0.5)
            let built = Self.makeMeshBuffers(device: device, vertices: parsed.vertices, indices: parsed.indices,
                                             vertexLabel: "Mesh.OBJ.Vertices", indexLabel: "Mesh.OBJ.Indices")
            return MeshGPU(vertexBuffer: built.vertexBuffer, indexBuffer: built.indexBuffer, indexCount: built.indexCount)
        } catch {
#if DEBUG
            print("[Renderer] Failed to load OBJ \(resourceName).\(resourceExtension): \(error)")
#endif
            return nil
        }
    }

    static func makeStlMesh(
        device: MTLDevice,
        resourceName: String,
        resourceExtension: String
    ) -> MeshGPU? {
        // Try bundle root first, then try the "GameEngine_Ver_1" subdirectory (Xcode may preserve folder structure).
        let url = Bundle.main.url(forResource: resourceName, withExtension: resourceExtension)
            ?? Bundle.main.url(forResource: resourceName, withExtension: resourceExtension, subdirectory: "GameEngine_Ver_1")

        guard let url else {
#if DEBUG
            print("[Renderer] STL resource not found in bundle: \(resourceName).\(resourceExtension)")
#endif
            return nil
        }

        do {
            let data = try Data(contentsOf: url)
            guard let parsed = Self.parseBinaryStlToFaceColoredMesh(data: data, normalizeToMaxExtent: 2.0) else {
#if DEBUG
                print("[Renderer] Failed to parse STL (expected binary STL): \(resourceName).\(resourceExtension)")
#endif
                return nil
            }
            let built = Self.makeMeshBuffers(device: device, vertices: parsed.vertices, indices: parsed.indices,
                                             vertexLabel: "Mesh.STL.Vertices", indexLabel: "Mesh.STL.Indices")
            return MeshGPU(vertexBuffer: built.vertexBuffer, indexBuffer: built.indexBuffer, indexCount: built.indexCount)
        } catch {
#if DEBUG
            print("[Renderer] Failed to load STL \(resourceName).\(resourceExtension): \(error)")
#endif
            return nil
        }
    }

    private static func makeCubeMesh(device: MTLDevice) -> (vertexBuffer: MTLBuffer, indexBuffer: MTLBuffer, indexCount: Int) {
        let h: Float = 0.5

        // Face colors (pure colors).
        let cPosX = SIMD3<Float>(1, 0, 0) // +X red
        let cNegX = SIMD3<Float>(0, 1, 1) // -X cyan
        let cPosY = SIMD3<Float>(0, 1, 0) // +Y green
        let cNegY = SIMD3<Float>(1, 0, 1) // -Y magenta
        let cPosZ = SIMD3<Float>(0, 0, 1) // +Z blue
        let cNegZ = SIMD3<Float>(1, 1, 0) // -Z yellow

        let nPosX = SIMD3<Float>( 1, 0, 0)
        let nNegX = SIMD3<Float>(-1, 0, 0)
        let nPosY = SIMD3<Float>( 0, 1, 0)
        let nNegY = SIMD3<Float>( 0,-1, 0)
        let nPosZ = SIMD3<Float>( 0, 0, 1)
        let nNegZ = SIMD3<Float>( 0, 0,-1)

        var vertices: [VertexPCN] = []
        vertices.reserveCapacity(24)
        var indices: [UInt32] = []
        indices.reserveCapacity(36)

        @inline(__always)
        func addFace(
            _ v0: SIMD3<Float>,
            _ v1: SIMD3<Float>,
            _ v2: SIMD3<Float>,
            _ v3: SIMD3<Float>,
            color: SIMD3<Float>,
            normal: SIMD3<Float>
        ) {
            let base = UInt32(vertices.count)
            vertices.append(VertexPCN(position: v0, color: color, normal: normal))
            vertices.append(VertexPCN(position: v1, color: color, normal: normal))
            vertices.append(VertexPCN(position: v2, color: color, normal: normal))
            vertices.append(VertexPCN(position: v3, color: color, normal: normal))
            indices.append(contentsOf: [base, base + 1, base + 2, base, base + 2, base + 3])
        }

        // 6 faces, each with 4 unique vertices (solid face color).
        // Winding: counter-clockwise when viewed from outside of the cube.

        // +X
        addFace(SIMD3<Float>( h, -h, -h),
                SIMD3<Float>( h,  h, -h),
                SIMD3<Float>( h,  h,  h),
                SIMD3<Float>( h, -h,  h),
                color: cPosX,
                normal: nPosX)
        // -X
        addFace(SIMD3<Float>(-h, -h, -h),
                SIMD3<Float>(-h, -h,  h),
                SIMD3<Float>(-h,  h,  h),
                SIMD3<Float>(-h,  h, -h),
                color: cNegX,
                normal: nNegX)
        // +Y
        addFace(SIMD3<Float>(-h,  h, -h),
                SIMD3<Float>(-h,  h,  h),
                SIMD3<Float>( h,  h,  h),
                SIMD3<Float>( h,  h, -h),
                color: cPosY,
                normal: nPosY)
        // -Y
        addFace(SIMD3<Float>(-h, -h, -h),
                SIMD3<Float>( h, -h, -h),
                SIMD3<Float>( h, -h,  h),
                SIMD3<Float>(-h, -h,  h),
                color: cNegY,
                normal: nNegY)
        // +Z
        addFace(SIMD3<Float>(-h, -h,  h),
                SIMD3<Float>( h, -h,  h),
                SIMD3<Float>( h,  h,  h),
                SIMD3<Float>(-h,  h,  h),
                color: cPosZ,
                normal: nPosZ)
        // -Z
        addFace(SIMD3<Float>( h, -h, -h),
                SIMD3<Float>(-h, -h, -h),
                SIMD3<Float>(-h,  h, -h),
                SIMD3<Float>( h,  h, -h),
                color: cNegZ,
                normal: nNegZ)

        return Self.makeMeshBuffers(device: device, vertices: vertices, indices: indices,
                                    vertexLabel: "Mesh.Cube.Vertices", indexLabel: "Mesh.Cube.Indices")
    }

    // MARK: - Debug lines (axes + labels)

    private static func makeAxesAndLabelsLineVertices(cameraRightModel: SIMD3<Float>,
                                                      cameraUpModel: SIMD3<Float>) -> [VertexPCN] {
        var out: [VertexPCN] = []
        out.reserveCapacity(64)

        @inline(__always)
        func addLine(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>) {
            let n = SIMD3<Float>(0, 0, 1) // unused by unlit pipeline, but keeps vertex stride consistent
            out.append(VertexPCN(position: a, color: c, normal: n))
            out.append(VertexPCN(position: b, color: c, normal: n))
        }

        let origin = SIMD3<Float>(0, 0, 0)
        let axisLen: Float = 1.2

        let xColor = SIMD3<Float>(1, 0, 0)
        let yColor = SIMD3<Float>(0, 1, 0)
        let zColor = SIMD3<Float>(0, 0, 1)

        // Axes
        addLine(origin, SIMD3<Float>(axisLen, 0, 0), xColor)
        addLine(origin, SIMD3<Float>(0, axisLen, 0), yColor)
        addLine(origin, SIMD3<Float>(0, 0, axisLen), zColor)

        // Labels: billboarded in camera plane (using cameraRight/cameraUp in model space)
        let labelOffset: Float = 0.2
        let labelSize: Float = 0.22
        let r = simd_normalize(cameraRightModel)
        let u = simd_normalize(cameraUpModel)

        func addLetterX(at p: SIMD3<Float>, color: SIMD3<Float>) {
            let hr = r * (labelSize * 0.5)
            let hu = u * (labelSize * 0.5)
            addLine(p - hr - hu, p + hr + hu, color)
            addLine(p - hr + hu, p + hr - hu, color)
        }

        func addLetterY(at p: SIMD3<Float>, color: SIMD3<Float>) {
            let hr = r * (labelSize * 0.5)
            let hu = u * (labelSize * 0.5)
            let topL = p - hr + hu
            let topR = p + hr + hu
            let mid = p
            let bot = p - hu
            addLine(topL, mid, color)
            addLine(topR, mid, color)
            addLine(mid, bot, color)
        }

        func addLetterZ(at p: SIMD3<Float>, color: SIMD3<Float>) {
            let hr = r * (labelSize * 0.5)
            let hu = u * (labelSize * 0.5)
            let topL = p - hr + hu
            let topR = p + hr + hu
            let botL = p - hr - hu
            let botR = p + hr - hu
            addLine(topL, topR, color)
            addLine(topR, botL, color)
            addLine(botL, botR, color)
        }

        addLetterX(at: SIMD3<Float>(axisLen + labelOffset, 0, 0), color: xColor)
        addLetterY(at: SIMD3<Float>(0, axisLen + labelOffset, 0), color: yColor)
        addLetterZ(at: SIMD3<Float>(0, 0, axisLen + labelOffset), color: zColor)

        return out
    }

    private static func makeSkeletonLineVertices(
        skeleton: GltfSkeletonLoader.SkeletonLines,
        color: SIMD3<Float>,
        /// Optional skinning palette in MODEL space.
        ///
        /// If provided, we use it to draw the skeleton in the CURRENT pose by transforming the bind-pose
        /// joint positions: `p_current = jointMatrix[j] * p_bind`.
        ///
        /// This is useful when the mesh is driven by an explicit palette (ragdoll / animation), so the
        /// skeleton debug lines remain aligned with the skinned mesh.
        jointMatricesModel: [simd_float4x4]?
    ) -> [VertexPCN] {
        let n = SIMD3<Float>(0, 0, 1) // unused by unlit pipeline
        let parents = skeleton.jointParents
        let bindPos = skeleton.jointPositionsModel
        guard parents.count == bindPos.count, !bindPos.isEmpty else { return [] }

        let pos: [SIMD3<Float>] = {
            guard let jm = jointMatricesModel, jm.count == bindPos.count else { return bindPos }
            var out: [SIMD3<Float>] = []
            out.reserveCapacity(bindPos.count)
            for i in 0..<bindPos.count {
                let p = bindPos[i]
                let hp = simd_mul(jm[i], SIMD4<Float>(p.x, p.y, p.z, 1))
                out.append(SIMD3<Float>(hp.x, hp.y, hp.z))
            }
            return out
        }()

        var out: [VertexPCN] = []
        out.reserveCapacity(pos.count * 2)

        for i in 0..<pos.count {
            let p = parents[i]
            if p < 0 || p >= pos.count { continue }
            out.append(VertexPCN(position: pos[p], color: color, normal: n))
            out.append(VertexPCN(position: pos[i], color: color, normal: n))
        }
        return out
    }

    private static func makeSkeletonRotationGizmoRingTriangleVertices(
        skeleton: GltfSkeletonDebugLoader.SkeletonDebugData,
        /// Optional skinning palette in MODEL space.
        jointMatricesModel: [simd_float4x4]?,
        /// Selected joint index (child joint).
        jointIndex: Int,
        hotAxis: RenderGizmoAxis?,
        activeAxis: RenderGizmoAxis?,
        gizmoFacingMode: RenderGizmoFacingMode,
        fixedSizeEnabled: Bool,
        fixedDiameterPx: Float,
        fixedWorldRadiusEnabled: Bool,
        fixedWorldRadius: Float,
        /// Optional override basis in MODEL space (used for screen-facing/billboard gizmo).
        basisOverrideModel: (x: SIMD3<Float>, y: SIMD3<Float>, z: SIMD3<Float>)? = nil,
        /// View*Model matrix for this item, used for pixel-scale estimation.
        viewModel: simd_float4x4,
        /// Projection matrix for this pass, used for pixel-scale estimation.
        proj: simd_float4x4,
        /// Viewport rect in TOP-LEFT pixel space for this pass.
        viewportRectPxTopLeft: CGRect,
        ringSegments: Int = 64,
        tubeSides: Int = 12,
        desiredTubeRadiusPx: Float = 4.0
    ) -> [VertexPCN] {
        let parents = skeleton.jointParents
        let bindGlobals = skeleton.jointBindGlobalsModel
        let invBind = skeleton.inverseBindMatrices
        guard jointIndex >= 0,
              jointIndex < parents.count,
              parents.count == bindGlobals.count,
              bindGlobals.count == invBind.count
        else {
            return []
        }

        @inline(__always)
        func jointGlobalCurrent(_ j: Int) -> simd_float4x4 {
            guard let jm = jointMatricesModel, jm.count == bindGlobals.count else {
                return bindGlobals[j]
            }
            // jointMatrix = jointGlobal * inverseBind  =>  jointGlobal = jointMatrix * bindGlobal
            return jm[j] * bindGlobals[j]
        }

        @inline(__always)
        func approxUniformScale(_ m: simd_float4x4) -> Float {
            let x = SIMD3<Float>(m.columns.0.x, m.columns.0.y, m.columns.0.z)
            let y = SIMD3<Float>(m.columns.1.x, m.columns.1.y, m.columns.1.z)
            let z = SIMD3<Float>(m.columns.2.x, m.columns.2.y, m.columns.2.z)
            let sx = simd_length(x)
            let sy = simd_length(y)
            let sz = simd_length(z)
            return max(1e-4, (sx + sy + sz) / 3)
        }

        let j = jointIndex
        let p = parents[j]

        let gj = jointGlobalCurrent(j)
        let gp: simd_float4x4? = (p >= 0 && p < parents.count) ? jointGlobalCurrent(p) : nil

        let posJ = SIMD3<Float>(gj.columns.3.x, gj.columns.3.y, gj.columns.3.z)
        let posP = gp.map { SIMD3<Float>($0.columns.3.x, $0.columns.3.y, $0.columns.3.z) } ?? posJ
        // Gizmo anchor: joint connection point (not bone segment midpoint).
        let center = posJ

        // Extract orthonormal basis from joint global (removes scale/shear).
        var x = SIMD3<Float>(gj.columns.0.x, gj.columns.0.y, gj.columns.0.z)
        var y = SIMD3<Float>(gj.columns.1.x, gj.columns.1.y, gj.columns.1.z)
        let xLen2 = simd_length_squared(x)
        if xLen2 > 1e-12 { x /= sqrt(xLen2) } else { x = SIMD3<Float>(1, 0, 0) }
        y -= x * simd_dot(x, y)
        let yLen2 = simd_length_squared(y)
        if yLen2 > 1e-12 { y /= sqrt(yLen2) } else { y = SIMD3<Float>(0, 1, 0) }
        var z = simd_cross(x, y)
        let zLen2 = simd_length_squared(z)
        if zLen2 > 1e-12 { z /= sqrt(zLen2) } else { z = SIMD3<Float>(0, 0, 1) }

        if let b = basisOverrideModel {
            // Orthonormalize override basis (removes scale/shear).
            x = b.x
            y = b.y
            let xLen2 = simd_length_squared(x)
            if xLen2 > 1e-12 { x /= sqrt(xLen2) } else { x = SIMD3<Float>(1, 0, 0) }
            y -= x * simd_dot(x, y)
            let yLen2 = simd_length_squared(y)
            if yLen2 > 1e-12 { y /= sqrt(yLen2) } else { y = SIMD3<Float>(0, 1, 0) }
            z = simd_cross(x, y)
            let zLen2 = simd_length_squared(z)
            if zLen2 > 1e-12 { z /= sqrt(zLen2) } else { z = SIMD3<Float>(0, 0, 1) }
        }

        let radius: Float = {
            if fixedSizeEnabled {
                if let r = GizmoSizing.modelRadiusForScreenDiameterPx(
                    centerModel: center,
                    diameterPx: fixedDiameterPx,
                    viewModel: viewModel,
                    proj: proj,
                    viewportRectPxTopLeft: viewportRectPxTopLeft,
                    clampRadiusModel: 0.03...0.60
                ) {
                    return r
                }
            }
            if fixedWorldRadiusEnabled {
                return max(0, fixedWorldRadius / approxUniformScale(viewModel))
            }
            let minR: Float = 0.06
            let maxR: Float = 0.18
            let boneLen = simd_length(posJ - posP)
            let r = boneLen * 0.35
            return min(maxR, max(minR, r.isFinite ? r : minR))
        }()

        let segs = max(12, ringSegments)
        let sides = max(6, tubeSides)
        let twoPi = Float.pi * 2

        let n = SIMD3<Float>(0, 0, 1) // unused by unlit pipeline
        // Highlight rules:
        // - If dragging (activeAxis != nil): highlight active axis, dim others.
        // - Else if hovering (hotAxis != nil): highlight hot axis slightly, dim others slightly.
        // - Else: default colors.
        let dim: SIMD3<Float> = SIMD3<Float>(0.30, 0.30, 0.30)
        let boostHover: Float = 1.35
        let boostActive: Float = 1.85
        func colorFor(_ axis: RenderGizmoAxis, base: SIMD3<Float>) -> SIMD3<Float> {
            if let a = activeAxis {
                if a == axis { return min(SIMD3<Float>(1, 1, 1), base * boostActive) }
                return dim
            }
            if let h = hotAxis {
                if h == axis { return min(SIMD3<Float>(1, 1, 1), base * boostHover) }
                return base * 0.70
            }
            return base
        }

        let colX = colorFor(.x, base: SIMD3<Float>(1, 0, 0))
        let colY = colorFor(.y, base: SIMD3<Float>(0, 1, 0))
        let colZ = colorFor(.z, base: SIMD3<Float>(0, 0.5, 1))

        // Torus tube radius in MODEL space, estimated from desired screen-space thickness.
        // We approximate pixels-per-model-unit at gizmo center by projecting a 1-unit offset along camera right.
        let tubeRadiusModel: Float = {
            let W = Float(viewportRectPxTopLeft.width)
            let H = Float(viewportRectPxTopLeft.height)
            if W <= 1 || H <= 1 { return 0.02 }

            let mvp = proj * viewModel
            let invViewModel = simd_inverse(viewModel)
            var rightModel = SIMD3<Float>(invViewModel.columns.0.x, invViewModel.columns.0.y, invViewModel.columns.0.z)
            let r2 = simd_length_squared(rightModel)
            if r2 > 1e-12 { rightModel /= sqrt(r2) } else { rightModel = SIMD3<Float>(1, 0, 0) }

            @inline(__always)
            func projectPxTopLeft(_ p: SIMD3<Float>) -> SIMD2<Float>? {
                let hp = simd_mul(mvp, SIMD4<Float>(p.x, p.y, p.z, 1))
                if hp.w <= 1e-6 { return nil }
                let ndc = hp / hp.w
                if !ndc.x.isFinite || !ndc.y.isFinite { return nil }
                let x01 = ndc.x * 0.5 + 0.5
                let y01 = ndc.y * 0.5 + 0.5
                let xPx = Float(viewportRectPxTopLeft.minX) + x01 * W
                let yPx = Float(viewportRectPxTopLeft.minY) + (1.0 - y01) * H
                return SIMD2<Float>(xPx, yPx)
            }

            guard let c0 = projectPxTopLeft(center),
                  let c1 = projectPxTopLeft(center + rightModel) else {
                return 0.02
            }
            let d = c1 - c0
            let pxPerModel = max(1e-4, simd_length(d))
            let raw = desiredTubeRadiusPx / pxPerModel
            // Clamp to avoid extreme sizes.
            let minR: Float = 0.006
            let maxR: Float = 0.05
            return min(maxR, max(minR, raw.isFinite ? raw : minR))
        }()

        var out: [VertexPCN] = []
        // Per quad: 2 triangles * 3 verts = 6.
        out.reserveCapacity(segs * sides * 6 * 3)

        // Blender-style visibility:
        // - When NOT dragging: show only the camera-facing half ring (reduces occlusion).
        // - When dragging (activeAxis != nil): show only the active axis as a full ring, hide others.
        //
        // Our default half-ring split uses view-space Z:
        // - View space (RH): points in front have negative z.
        // - For "camera-facing / nearer" half, we keep points that are CLOSER to the camera than the center.
        //   In this convention, that means z is greater (closer to 0): z >= centerViewZ.
        //
        // When the ring plane is nearly face-on to the camera, this split becomes ill-conditioned (viewZ varies very
        // little around the ring). In that face-on case, we show a FULL ring to avoid flicker/discontinuities.
        let centerViewZ: Float = {
            let c4 = simd_mul(viewModel, SIMD4<Float>(center.x, center.y, center.z, 1))
            return c4.z
        }()
        let faceOnThreshold: Float = 0.95
        let view3 = simd_float3x3(columns: (
            SIMD3<Float>(viewModel.columns.0.x, viewModel.columns.0.y, viewModel.columns.0.z),
            SIMD3<Float>(viewModel.columns.1.x, viewModel.columns.1.y, viewModel.columns.1.z),
            SIMD3<Float>(viewModel.columns.2.x, viewModel.columns.2.y, viewModel.columns.2.z)
        ))

        @inline(__always)
        func clipSegmentToFrontHalf(p0: SIMD3<Float>, p1: SIMD3<Float>) -> (SIMD3<Float>, SIMD3<Float>)? {
            let z0 = simd_mul(viewModel, SIMD4<Float>(p0.x, p0.y, p0.z, 1)).z
            let z1 = simd_mul(viewModel, SIMD4<Float>(p1.x, p1.y, p1.z, 1)).z
            let f0 = z0 >= centerViewZ
            let f1 = z1 >= centerViewZ
            if f0 && f1 { return (p0, p1) }
            if !f0 && !f1 { return nil }
            let dz = z1 - z0
            if abs(dz) < 1e-8 {
                // Degenerate along viewZ; keep whichever endpoint is front.
                return f0 ? (p0, p0) : (p1, p1)
            }
            let t = (centerViewZ - z0) / dz // [0,1] ideally
            let alpha = max(0, min(1, t))
            let pc = p0 + (p1 - p0) * alpha
            return f0 ? (p0, pc) : (pc, p1)
        }

        @inline(__always)
        func addTorus(color: SIMD3<Float>, u: SIMD3<Float>, v: SIMD3<Float>, halfRingOnly: Bool, backDashedWhenVisible: Bool) {
            // Orthonormalize u,v to reduce distortion if caller basis has drift.
            var uu = u
            var vv = v
            let u2 = simd_length_squared(uu)
            if u2 > 1e-12 { uu /= sqrt(u2) } else { uu = SIMD3<Float>(1, 0, 0) }
            vv -= uu * simd_dot(uu, vv)
            let v2 = simd_length_squared(vv)
            if v2 > 1e-12 { vv /= sqrt(v2) } else { vv = SIMD3<Float>(0, 1, 0) }
            var normal = simd_cross(uu, vv)
            let n2 = simd_length_squared(normal)
            if n2 > 1e-12 { normal /= sqrt(n2) } else { normal = SIMD3<Float>(0, 0, 1) }
            let normalView: SIMD3<Float> = {
                var nv = simd_mul(view3, normal)
                let l2 = simd_length_squared(nv)
                if l2 > 1e-12 { nv /= sqrt(l2) } else { nv = SIMD3<Float>(0, 0, 1) }
                return nv
            }()
            let faceOn = abs(normalView.z) >= faceOnThreshold
            let effectiveHalfRingOnly = halfRingOnly && !faceOn

            // Local-mode back-half style (used only when we are NOT half-ring-only).
            // We keep this in RGB-only space (no alpha in the unlit shader), so we implement:
            // - back half: dimmed color + dashed by skipping segments.
            let backDimFactor: Float = 0.35
            let backDashStride: Int = 2 // keep in sync with hit-test

            @inline(__always)
            func emitSegment(p0: SIMD3<Float>, p1: SIMD3<Float>, r0: SIMD3<Float>, r1: SIMD3<Float>, segColor: SIMD3<Float>) {
                for j in 0..<sides {
                    let s0 = (Float(j) / Float(sides)) * twoPi
                    let s1 = (Float(j + 1) / Float(sides)) * twoPi
                    let cs0 = cosf(s0), ss0 = sinf(s0)
                    let cs1 = cosf(s1), ss1 = sinf(s1)

                    let off00 = (r0 * cs0 + normal * ss0) * tubeRadiusModel
                    let off01 = (r0 * cs1 + normal * ss1) * tubeRadiusModel
                    let off10 = (r1 * cs0 + normal * ss0) * tubeRadiusModel
                    let off11 = (r1 * cs1 + normal * ss1) * tubeRadiusModel

                    let q00 = p0 + off00
                    let q01 = p0 + off01
                    let q10 = p1 + off10
                    let q11 = p1 + off11

                    out.append(VertexPCN(position: q00, color: segColor, normal: n))
                    out.append(VertexPCN(position: q10, color: segColor, normal: n))
                    out.append(VertexPCN(position: q11, color: segColor, normal: n))

                    out.append(VertexPCN(position: q00, color: segColor, normal: n))
                    out.append(VertexPCN(position: q11, color: segColor, normal: n))
                    out.append(VertexPCN(position: q01, color: segColor, normal: n))
                }
            }

            for i in 0..<segs {
                let t0 = (Float(i) / Float(segs)) * twoPi
                let t1 = (Float(i + 1) / Float(segs)) * twoPi

                let ct0 = cosf(t0), st0 = sinf(t0)
                let ct1 = cosf(t1), st1 = sinf(t1)

                // Radial directions in ring plane.
                let rDir0 = simd_normalize(uu * ct0 + vv * st0)
                let rDir1 = simd_normalize(uu * ct1 + vv * st1)

                let base0 = center + rDir0 * radius
                let base1 = center + rDir1 * radius

                // Half-ring culling in MODEL space, based on view-space z.
                if effectiveHalfRingOnly {
                    guard let clipped = clipSegmentToFrontHalf(p0: base0, p1: base1) else { continue }
                    let p0 = clipped.0
                    let p1 = clipped.1
                    // If the segment is degenerate after clipping, skip to avoid tiny triangles.
                    if simd_length_squared(p1 - p0) < 1e-10 { continue }

                    // Recompute radial dirs from clipped endpoints (they remain in ring plane).
                    let r0 = simd_normalize(p0 - center)
                    let r1 = simd_normalize(p1 - center)
                    emitSegment(p0: p0, p1: p1, r0: r0, r1: r1, segColor: color)
                    continue
                }

                // Full ring path. Optionally style the back half as dim+dashed (Local mode only).
                if backDashedWhenVisible && !faceOn {
                    let z0 = simd_mul(viewModel, SIMD4<Float>(base0.x, base0.y, base0.z, 1)).z
                    let z1 = simd_mul(viewModel, SIMD4<Float>(base1.x, base1.y, base1.z, 1)).z
                    let front0 = z0 >= centerViewZ
                    let front1 = z1 >= centerViewZ

                    @inline(__always)
                    func emitBackIfDashed(p0: SIMD3<Float>, p1: SIMD3<Float>) {
                        if backDashStride > 0, (i % backDashStride) != 0 { return }
                        if simd_length_squared(p1 - p0) < 1e-10 { return }
                        let r0 = simd_normalize(p0 - center)
                        let r1 = simd_normalize(p1 - center)
                        emitSegment(p0: p0, p1: p1, r0: r0, r1: r1, segColor: color * backDimFactor)
                    }

                    if front0 && front1 {
                        emitSegment(p0: base0, p1: base1, r0: rDir0, r1: rDir1, segColor: color)
                    } else if !front0 && !front1 {
                        emitBackIfDashed(p0: base0, p1: base1)
                    } else {
                        let dz = z1 - z0
                        if abs(dz) < 1e-8 {
                            // Degenerate around the split; treat as whichever endpoint is front.
                            if front0 { emitSegment(p0: base0, p1: base0, r0: rDir0, r1: rDir0, segColor: color) }
                            else { emitBackIfDashed(p0: base0, p1: base0) }
                        } else {
                            let t = (centerViewZ - z0) / dz
                            let alpha = max(0, min(1, t))
                            let pc = base0 + (base1 - base0) * alpha
                            if front0 {
                                if simd_length_squared(pc - base0) >= 1e-10 {
                                    emitSegment(p0: base0, p1: pc, r0: rDir0, r1: simd_normalize(pc - center), segColor: color)
                                }
                                emitBackIfDashed(p0: pc, p1: base1)
                            } else {
                                emitBackIfDashed(p0: base0, p1: pc)
                                if simd_length_squared(base1 - pc) >= 1e-10 {
                                    emitSegment(p0: pc, p1: base1, r0: simd_normalize(pc - center), r1: rDir1, segColor: color)
                                }
                            }
                        }
                    }
                    continue
                }

                emitSegment(p0: base0, p1: base1, r0: rDir0, r1: rDir1, segColor: color)
            }
        }

        if let a = activeAxis {
            // Dragging: draw only active axis as a full ring.
            switch a {
            case .x: addTorus(color: colX, u: y, v: z, halfRingOnly: false, backDashedWhenVisible: false)
            case .y: addTorus(color: colY, u: x, v: z, halfRingOnly: false, backDashedWhenVisible: false)
            case .z: addTorus(color: colZ, u: x, v: y, halfRingOnly: false, backDashedWhenVisible: false)
            }
        } else {
            if gizmoFacingMode == .local {
                // Hover/idle in LOCAL mode: show back half as dim + dashed (to reduce “gizmo rotates with camera” illusion).
                addTorus(color: colX, u: y, v: z, halfRingOnly: false, backDashedWhenVisible: true)
                addTorus(color: colY, u: x, v: z, halfRingOnly: false, backDashedWhenVisible: true)
                addTorus(color: colZ, u: x, v: y, halfRingOnly: false, backDashedWhenVisible: true)
            } else {
                // Hover/idle in SCREEN mode: keep Blender-style front-half only.
                addTorus(color: colX, u: y, v: z, halfRingOnly: true, backDashedWhenVisible: false)
                addTorus(color: colY, u: x, v: z, halfRingOnly: true, backDashedWhenVisible: false)
                addTorus(color: colZ, u: x, v: y, halfRingOnly: true, backDashedWhenVisible: false)
            }
        }

        return out
    }

    private static func makeSkeletonRodTriangleVertices(
        skeleton: GltfSkeletonLoader.SkeletonLines,
        color: SIMD3<Float>,
        /// Optional skinning palette in MODEL space.
        jointMatricesModel: [simd_float4x4]?,
        /// Rod radius in MODEL space.
        radiusModel: Float,
        /// Number of sides around the rod (>= 3).
        sides: Int,
        /// Whether to draw flat end caps.
        capped: Bool
    ) -> [VertexPCN] {
        let pos = makeSkeletonJointPositions(skeleton: skeleton, jointMatricesModel: jointMatricesModel)
        return makeSkeletonRodTriangleVertices(
            jointParents: skeleton.jointParents,
            jointPositions: pos,
            radius: radiusModel,
            sides: sides,
            capped: capped,
            color: color
        )
    }

    private static func makeSkeletonRodTriangleVerticesColored(
        skeleton: GltfSkeletonLoader.SkeletonLines,
        /// Optional skinning palette in MODEL space.
        jointMatricesModel: [simd_float4x4]?,
        /// Rod radius in MODEL space.
        radiusModel: Float,
        /// Number of sides around the rod (>= 3).
        sides: Int,
        /// Whether to draw flat end caps.
        capped: Bool,
        /// Color per segment (child joint index = i in parent->child).
        colorForChildJoint: (Int) -> SIMD3<Float>
    ) -> [VertexPCN] {
        let pos = makeSkeletonJointPositions(skeleton: skeleton, jointMatricesModel: jointMatricesModel)
        return makeSkeletonRodTriangleVerticesColored(
            jointParents: skeleton.jointParents,
            jointPositions: pos,
            radius: radiusModel,
            sides: sides,
            capped: capped,
            colorForChildJoint: colorForChildJoint
        )
    }

    private static func makeSkeletonJointSphereTriangleVertices(
        skeleton: GltfSkeletonLoader.SkeletonLines,
        /// Optional skinning palette in MODEL space.
        jointMatricesModel: [simd_float4x4]?,
        /// Sphere radius in MODEL space.
        radiusModel: Float,
        /// Longitude divisions (>= 3).
        slices: Int,
        /// Latitude divisions (>= 2).
        stacks: Int,
        colorForJoint: (Int) -> SIMD3<Float>
    ) -> [VertexPCN] {
        let pos = makeSkeletonJointPositions(skeleton: skeleton, jointMatricesModel: jointMatricesModel)
        return makeSkeletonJointSphereTriangleVertices(
            jointPositions: pos,
            radius: radiusModel,
            slices: slices,
            stacks: stacks,
            colorForJoint: colorForJoint
        )
    }

    private static func makeSkeletonJointPositions(
        skeleton: GltfSkeletonLoader.SkeletonLines,
        jointMatricesModel: [simd_float4x4]?
    ) -> [SIMD3<Float>] {
        let bindPos = skeleton.jointPositionsModel
        guard let jm = jointMatricesModel, jm.count == bindPos.count else { return bindPos }
        var out: [SIMD3<Float>] = []
        out.reserveCapacity(bindPos.count)
        for i in 0..<bindPos.count {
            let p = bindPos[i]
            let hp = simd_mul(jm[i], SIMD4<Float>(p.x, p.y, p.z, 1))
            out.append(SIMD3<Float>(hp.x, hp.y, hp.z))
        }
        return out
    }

    private static func makeSkeletonJointPositions(
        skeleton: GltfSkeletonLoader.SkeletonLines,
        jointMatricesModel: [simd_float4x4]?,
        objectToWorld: simd_float4x4
    ) -> [SIMD3<Float>] {
        let posModel = makeSkeletonJointPositions(skeleton: skeleton, jointMatricesModel: jointMatricesModel)
        var out: [SIMD3<Float>] = []
        out.reserveCapacity(posModel.count)
        for p in posModel {
            let hp = simd_mul(objectToWorld, SIMD4<Float>(p.x, p.y, p.z, 1))
            out.append(SIMD3<Float>(hp.x, hp.y, hp.z))
        }
        return out
    }

    private static func makeSkeletonRodTriangleVertices(
        jointParents: [Int],
        jointPositions: [SIMD3<Float>],
        radius: Float,
        sides: Int,
        capped: Bool,
        color: SIMD3<Float>
    ) -> [VertexPCN] {
        makeSkeletonRodTriangleVerticesColored(
            jointParents: jointParents,
            jointPositions: jointPositions,
            radius: radius,
            sides: sides,
            capped: capped,
            colorForChildJoint: { _ in color }
        )
    }

    private static func makeSkeletonRodTriangleVerticesColored(
        jointParents: [Int],
        jointPositions: [SIMD3<Float>],
        radius: Float,
        sides: Int,
        capped: Bool,
        colorForChildJoint: (Int) -> SIMD3<Float>
    ) -> [VertexPCN] {
        guard jointParents.count == jointPositions.count, !jointPositions.isEmpty else { return [] }

        let segs = max(3, sides)
        let baseRadius = max(0, radius)
        if baseRadius <= 0 { return [] }

        let twoPi: Float = Float.pi * 2

        var out: [VertexPCN] = []
        out.reserveCapacity(jointPositions.count * segs * (capped ? 12 : 6))

        for i in 0..<jointPositions.count {
            let pIdx = jointParents[i]
            if pIdx < 0 || pIdx >= jointPositions.count { continue }

            let a = jointPositions[pIdx]
            let b = jointPositions[i]
            let ab = b - a
            let len2 = simd_length_squared(ab)
            if len2 < 1e-10 { continue }
            let len = sqrt(len2)
            let w = ab / len

            let r = min(baseRadius, len * 0.45)
            if r <= 0 { continue }

            var ref = SIMD3<Float>(0, 0, 1)
            if Swift.abs(w.z) > 0.999 { ref = SIMD3<Float>(0, 1, 0) }
            var u = simd_cross(ref, w)
            if simd_length_squared(u) < 1e-10 {
                ref = SIMD3<Float>(1, 0, 0)
                u = simd_cross(ref, w)
            }
            if simd_length_squared(u) < 1e-10 { continue }
            u = simd_normalize(u)
            let v = simd_cross(w, u)

            let color = colorForChildJoint(i)

            for s in 0..<segs {
                let t0 = (Float(s) / Float(segs)) * twoPi
                let t1 = (Float(s + 1) / Float(segs)) * twoPi

                let c0 = cosf(t0), s0 = sinf(t0)
                let c1 = cosf(t1), s1 = sinf(t1)

                let n0 = u * c0 + v * s0
                let n1 = u * c1 + v * s1

                let o0 = n0 * r
                let o1 = n1 * r

                let a0 = a + o0
                let a1 = a + o1
                let b0 = b + o0
                let b1 = b + o1

                out.append(VertexPCN(position: a0, color: color, normal: n0))
                out.append(VertexPCN(position: b0, color: color, normal: n0))
                out.append(VertexPCN(position: b1, color: color, normal: n1))

                out.append(VertexPCN(position: a0, color: color, normal: n0))
                out.append(VertexPCN(position: b1, color: color, normal: n1))
                out.append(VertexPCN(position: a1, color: color, normal: n1))

                if capped {
                    let nStart = -w
                    out.append(VertexPCN(position: a, color: color, normal: nStart))
                    out.append(VertexPCN(position: a1, color: color, normal: nStart))
                    out.append(VertexPCN(position: a0, color: color, normal: nStart))

                    let nEnd = w
                    out.append(VertexPCN(position: b, color: color, normal: nEnd))
                    out.append(VertexPCN(position: b0, color: color, normal: nEnd))
                    out.append(VertexPCN(position: b1, color: color, normal: nEnd))
                }
            }
        }

        return out
    }

    private static func makeSkeletonJointSphereTriangleVertices(
        jointPositions: [SIMD3<Float>],
        radius: Float,
        slices: Int,
        stacks: Int,
        colorForJoint: (Int) -> SIMD3<Float>
    ) -> [VertexPCN] {
        guard !jointPositions.isEmpty else { return [] }

        let r = max(0, radius)
        if r <= 0 { return [] }

        let sl = max(3, slices)
        let st = max(2, stacks)
        let twoPi: Float = Float.pi * 2

        var out: [VertexPCN] = []
        out.reserveCapacity(jointPositions.count * sl * st * 6)

        for j in 0..<jointPositions.count {
            let c = jointPositions[j]
            let color = colorForJoint(j)

            for si in 0..<st {
                let t0 = (Float(si) / Float(st)) * Float.pi
                let t1 = (Float(si + 1) / Float(st)) * Float.pi

                let y0 = cosf(t0)
                let y1 = cosf(t1)
                let sr0 = sinf(t0)
                let sr1 = sinf(t1)

                for li in 0..<sl {
                    let p0 = (Float(li) / Float(sl)) * twoPi
                    let p1 = (Float(li + 1) / Float(sl)) * twoPi

                    let cx0 = cosf(p0), sx0 = sinf(p0)
                    let cx1 = cosf(p1), sx1 = sinf(p1)

                    let n00 = SIMD3<Float>(sr0 * cx0, y0, sr0 * sx0)
                    let n10 = SIMD3<Float>(sr1 * cx0, y1, sr1 * sx0)
                    let n11 = SIMD3<Float>(sr1 * cx1, y1, sr1 * sx1)
                    let n01 = SIMD3<Float>(sr0 * cx1, y0, sr0 * sx1)

                    let v00 = c + n00 * r
                    let v10 = c + n10 * r
                    let v11 = c + n11 * r
                    let v01 = c + n01 * r

                    out.append(VertexPCN(position: v00, color: color, normal: n00))
                    out.append(VertexPCN(position: v10, color: color, normal: n10))
                    out.append(VertexPCN(position: v11, color: color, normal: n11))

                    out.append(VertexPCN(position: v00, color: color, normal: n00))
                    out.append(VertexPCN(position: v11, color: color, normal: n11))
                    out.append(VertexPCN(position: v01, color: color, normal: n01))
                }
            }
        }

        return out
    }

    private static func makeSkeletonRodTriangleVerticesPicking(
        skeleton: GltfSkeletonLoader.SkeletonLines,
        /// Optional skinning palette in MODEL space.
        jointMatricesModel: [simd_float4x4]?,
        /// Rod radius in MODEL space.
        radiusModel: Float,
        /// Number of sides around the rod (>= 3).
        sides: Int,
        /// Whether to draw flat end caps.
        capped: Bool,
        /// Color is encoded as RGB bytes (RGBA8) and MUST be constant per child joint index.
        colorForChildJoint: (Int) -> SIMD3<Float>
    ) -> [VertexPCN] {
        let parents = skeleton.jointParents
        let bindPos = skeleton.jointPositionsModel
        guard parents.count == bindPos.count, !bindPos.isEmpty else { return [] }

        let pos: [SIMD3<Float>] = {
            guard let jm = jointMatricesModel, jm.count == bindPos.count else { return bindPos }
            var out: [SIMD3<Float>] = []
            out.reserveCapacity(bindPos.count)
            for i in 0..<bindPos.count {
                let p = bindPos[i]
                let hp = simd_mul(jm[i], SIMD4<Float>(p.x, p.y, p.z, 1))
                out.append(SIMD3<Float>(hp.x, hp.y, hp.z))
            }
            return out
        }()

        let segs = max(3, sides)
        let baseRadius = max(0, radiusModel)
        if baseRadius <= 0 { return [] }

        let twoPi: Float = Float.pi * 2
        let n = SIMD3<Float>(0, 0, 1) // unused by unlit pick pipeline

        var out: [VertexPCN] = []
        out.reserveCapacity(pos.count * segs * (capped ? 12 : 6))

        for i in 0..<pos.count {
            let pIdx = parents[i]
            if pIdx < 0 || pIdx >= pos.count { continue }

            let a = pos[pIdx]
            let b = pos[i]
            let ab = b - a
            let len2 = simd_length_squared(ab)
            if len2 < 1e-10 { continue }
            let len = sqrt(len2)
            let w = ab / len // axis (unit)

            let r = min(baseRadius, len * 0.45)
            if r <= 0 { continue }

            var ref = SIMD3<Float>(0, 0, 1)
            if Swift.abs(w.z) > 0.999 { ref = SIMD3<Float>(0, 1, 0) }
            var u = simd_cross(ref, w)
            if simd_length_squared(u) < 1e-10 {
                ref = SIMD3<Float>(1, 0, 0)
                u = simd_cross(ref, w)
            }
            if simd_length_squared(u) < 1e-10 { continue }
            u = simd_normalize(u)
            let v = simd_cross(w, u)

            let color = colorForChildJoint(i)

            for s in 0..<segs {
                let t0 = (Float(s) / Float(segs)) * twoPi
                let t1 = (Float(s + 1) / Float(segs)) * twoPi

                let c0 = cosf(t0), s0 = sinf(t0)
                let c1 = cosf(t1), s1 = sinf(t1)

                let n0 = u * c0 + v * s0 // unit (MODEL)
                let n1 = u * c1 + v * s1 // unit (MODEL)

                let o0 = n0 * r
                let o1 = n1 * r

                let a0 = a + o0
                let a1 = a + o1
                let b0 = b + o0
                let b1 = b + o1

                out.append(VertexPCN(position: a0, color: color, normal: n))
                out.append(VertexPCN(position: b0, color: color, normal: n))
                out.append(VertexPCN(position: b1, color: color, normal: n))

                out.append(VertexPCN(position: a0, color: color, normal: n))
                out.append(VertexPCN(position: b1, color: color, normal: n))
                out.append(VertexPCN(position: a1, color: color, normal: n))

                if capped {
                    out.append(VertexPCN(position: a, color: color, normal: n))
                    out.append(VertexPCN(position: a1, color: color, normal: n))
                    out.append(VertexPCN(position: a0, color: color, normal: n))

                    out.append(VertexPCN(position: b, color: color, normal: n))
                    out.append(VertexPCN(position: b0, color: color, normal: n))
                    out.append(VertexPCN(position: b1, color: color, normal: n))
                }
            }
        }

        return out
    }

    private static func makeSkeletonOctahedralTriangleVertices(
        skeleton: GltfSkeletonDebugLoader.SkeletonDebugData,
        color: SIMD3<Float>,
        /// Optional skinning palette in MODEL space.
        jointMatricesModel: [simd_float4x4]?,
        /// Octahedral radius in MODEL space (square corners distance to bone centerline).
        radiusModel: Float
    ) -> [VertexPCN] {
        let parents = skeleton.jointParents
        let bindPos = skeleton.jointBindPositionsModel
        guard parents.count == bindPos.count, !bindPos.isEmpty else { return [] }

        let pos: [SIMD3<Float>] = {
            guard let jm = jointMatricesModel, jm.count == bindPos.count else { return bindPos }
            var out: [SIMD3<Float>] = []
            out.reserveCapacity(bindPos.count)
            for i in 0..<bindPos.count {
                let p = bindPos[i]
                let hp = simd_mul(jm[i], SIMD4<Float>(p.x, p.y, p.z, 1))
                out.append(SIMD3<Float>(hp.x, hp.y, hp.z))
            }
            return out
        }()

        let baseRadius = max(0, radiusModel)
        if baseRadius <= 0 { return [] }

        // Build joint global matrices for extracting stable basis/roll:
        // - If we have a skinning palette (jointGlobal * inverseBind), reconstruct jointGlobal:
        //   jointGlobal = jointMatrix * inverse(inverseBind)
        // - Otherwise, use bind-pose globals from glb.
        let globals: [simd_float4x4] = {
            guard let jm = jointMatricesModel,
                  jm.count == bindPos.count,
                  skeleton.inverseBindMatrices.count == bindPos.count
            else {
                return skeleton.jointBindGlobalsModel
            }
            var out: [simd_float4x4] = []
            out.reserveCapacity(bindPos.count)
            for j in 0..<bindPos.count {
                out.append(jm[j] * simd_inverse(skeleton.inverseBindMatrices[j]))
            }
            return out
        }()

        // Precompute reference axes (x/y) per joint, orthonormalized to remove scale.
        var axisX: [SIMD3<Float>] = []
        var axisY: [SIMD3<Float>] = []
        axisX.reserveCapacity(bindPos.count)
        axisY.reserveCapacity(bindPos.count)
        for j in 0..<bindPos.count {
            let m = globals[j]
            var x = SIMD3<Float>(m.columns.0.x, m.columns.0.y, m.columns.0.z)
            var y = SIMD3<Float>(m.columns.1.x, m.columns.1.y, m.columns.1.z)

            let xLen2 = simd_length_squared(x)
            if xLen2 > 1e-20 {
                x = x / sqrt(xLen2)
            } else {
                x = SIMD3<Float>(1, 0, 0)
            }

            y = y - x * simd_dot(y, x)
            let yLen2 = simd_length_squared(y)
            if yLen2 > 1e-20 {
                y = y / sqrt(yLen2)
            } else {
                // Fallback: choose any axis orthogonal to x.
                y = (Swift.abs(x.z) < 0.999) ? simd_normalize(simd_cross(x, SIMD3<Float>(0, 0, 1)))
                                             : simd_normalize(simd_cross(x, SIMD3<Float>(0, 1, 0)))
            }

            axisX.append(x)
            axisY.append(y)
        }

        @inline(__always)
        func emitTri(_ p0: SIMD3<Float>, _ p1: SIMD3<Float>, _ p2: SIMD3<Float>, center: SIMD3<Float>, into out: inout [VertexPCN]) {
            var a = p0, b = p1, c = p2
            var n = simd_cross(b - a, c - a)
            let n2 = simd_length_squared(n)
            if n2 < 1e-20 { return }
            n = n / sqrt(n2)

            // Ensure outward-facing normal (relative to the bone center).
            let centroid = (a + b + c) * (1.0 / 3.0)
            if simd_dot(n, centroid - center) < 0 {
                swap(&b, &c)
                n = -n
            }

            out.append(VertexPCN(position: a, color: color, normal: n))
            out.append(VertexPCN(position: b, color: color, normal: n))
            out.append(VertexPCN(position: c, color: color, normal: n))
        }

        let invSqrt2: Float = 0.70710678 // 1 / sqrt(2)

        var out: [VertexPCN] = []
        out.reserveCapacity(pos.count * 24) // 8 tris per bone * 3 verts

        for i in 0..<pos.count {
            let pIdx = parents[i]
            if pIdx < 0 || pIdx >= pos.count { continue }

            let a = pos[pIdx]
            let b = pos[i]
            let ab = b - a
            let len2 = simd_length_squared(ab)
            if len2 < 1e-10 { continue }
            let len = sqrt(len2)
            let w = ab / len // axis (unit)

            // Clamp radius for very short bones to avoid degenerate pyramids.
            let r = min(baseRadius, len * 0.45)
            if r <= 0 { continue }

            // Use child joint basis as roll reference; fallback to parent if needed.
            func basisU(forJoint j: Int) -> SIMD3<Float>? {
                let x = axisX[j]
                let y = axisY[j]
                var u = x - w * simd_dot(x, w)
                if simd_length_squared(u) < 1e-10 {
                    u = y - w * simd_dot(y, w)
                }
                let u2 = simd_length_squared(u)
                if u2 < 1e-10 { return nil }
                return u / sqrt(u2)
            }

            let u: SIMD3<Float> = basisU(forJoint: i) ?? basisU(forJoint: pIdx) ?? {
                // Last-resort: build a stable basis from a fixed reference axis.
                var ref = SIMD3<Float>(0, 0, 1)
                if Swift.abs(w.z) > 0.999 { ref = SIMD3<Float>(0, 1, 0) }
                var uu = simd_cross(ref, w)
                if simd_length_squared(uu) < 1e-10 {
                    ref = SIMD3<Float>(1, 0, 0)
                    uu = simd_cross(ref, w)
                }
                let uu2 = simd_length_squared(uu)
                return (uu2 > 1e-10) ? (uu / sqrt(uu2)) : SIMD3<Float>(1, 0, 0)
            }()

            let v = simd_normalize(simd_cross(w, u))

            let m = (a + b) * 0.5
            let k = r * invSqrt2

            let p0 = m + (u + v) * k
            let p1 = m + (u - v) * k
            let p2 = m + (-u - v) * k
            let p3 = m + (-u + v) * k

            // Top pyramid (apex=a)
            emitTri(a, p0, p1, center: m, into: &out)
            emitTri(a, p1, p2, center: m, into: &out)
            emitTri(a, p2, p3, center: m, into: &out)
            emitTri(a, p3, p0, center: m, into: &out)

            // Bottom pyramid (apex=b)
            emitTri(b, p1, p0, center: m, into: &out)
            emitTri(b, p2, p1, center: m, into: &out)
            emitTri(b, p3, p2, center: m, into: &out)
            emitTri(b, p0, p3, center: m, into: &out)
        }

        return out
    }

    // MARK: - Mesh helpers / OBJ parsing

    private static func makeMeshBuffers(
        device: MTLDevice,
        vertices: [VertexPCN],
        indices: [UInt32],
        vertexLabel: String,
        indexLabel: String
    ) -> (vertexBuffer: MTLBuffer, indexBuffer: MTLBuffer, indexCount: Int) {
        guard let vb = device.makeBuffer(bytes: vertices,
                                         length: MemoryLayout<VertexPCN>.stride * vertices.count,
                                         options: []) else {
            fatalError("Failed to create mesh vertex buffer")
        }
        vb.label = vertexLabel

        guard let ib = device.makeBuffer(bytes: indices,
                                         length: MemoryLayout<UInt32>.stride * indices.count,
                                         options: []) else {
            fatalError("Failed to create mesh index buffer")
        }
        ib.label = indexLabel

        return (vb, ib, indices.count)
    }

    private static func makeMeshBuffersSkinned(
        device: MTLDevice,
        vertices: [VertexSkinned],
        indices: [UInt32],
        vertexLabel: String,
        indexLabel: String
    ) -> (vertexBuffer: MTLBuffer, indexBuffer: MTLBuffer, indexCount: Int)? {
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

        return (vb, ib, indices.count)
    }

    private static func parseObjToFaceColoredMesh(text: String, importScale: Float) -> (vertices: [VertexPCN], indices: [UInt32]) {
        struct FaceRef {
            let posRaw: Int
            let normalRaw: Int?
        }

        var positions: [SIMD3<Float>] = []
        var normals: [SIMD3<Float>] = []

        var vertices: [VertexPCN] = []
        var indices: [UInt32] = []

        func resolveIndex(raw: Int, count: Int) -> Int? {
            if raw > 0 {
                let i = raw - 1
                return (i >= 0 && i < count) ? i : nil
            }
            if raw < 0 {
                let i = count + raw
                return (i >= 0 && i < count) ? i : nil
            }
            return nil
        }

        func faceColor(fromNormal n: SIMD3<Float>) -> SIMD3<Float> {
            let len2 = simd_length_squared(n)
            if len2 < 1e-8 { return SIMD3<Float>(1, 1, 1) } // fallback: white

            let nn = n / sqrt(len2)
            let ax = abs(nn.x), ay = abs(nn.y), az = abs(nn.z)

            // Match the procedural cube palette used elsewhere:
            // +X red, -X cyan, +Y green, -Y magenta, +Z blue, -Z yellow.
            if ax >= ay && ax >= az {
                return (nn.x >= 0) ? SIMD3<Float>(1, 0, 0) : SIMD3<Float>(0, 1, 1)
            } else if ay >= ax && ay >= az {
                return (nn.y >= 0) ? SIMD3<Float>(0, 1, 0) : SIMD3<Float>(1, 0, 1)
            } else {
                return (nn.z >= 0) ? SIMD3<Float>(0, 0, 1) : SIMD3<Float>(1, 1, 0)
            }
        }

        func parseFaceToken(_ tok: Substring) -> FaceRef? {
            // Supports: v, v/vt, v//vn, v/vt/vn
            let parts = tok.split(separator: "/", omittingEmptySubsequences: false)
            guard let v = Int(parts[0]) else { return nil }

            var vn: Int? = nil
            if parts.count >= 3, !parts[2].isEmpty {
                vn = Int(parts[2])
            }
            return FaceRef(posRaw: v, normalRaw: vn)
        }

        // Parse line by line.
        for rawLine in text.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty || line.hasPrefix("#") { continue }

            let parts = line.split(whereSeparator: { $0 == " " || $0 == "\t" })
            if parts.isEmpty { continue }

            switch parts[0] {
            case "v":
                if parts.count >= 4,
                   let x = Float(String(parts[1])),
                   let y = Float(String(parts[2])),
                   let z = Float(String(parts[3])) {
                    positions.append(SIMD3<Float>(x, y, z))
                }

            case "vn":
                if parts.count >= 4,
                   let x = Float(String(parts[1])),
                   let y = Float(String(parts[2])),
                   let z = Float(String(parts[3])) {
                    normals.append(SIMD3<Float>(x, y, z))
                }

            case "f":
                // Build face refs.
                var refs: [FaceRef] = []
                refs.reserveCapacity(max(0, parts.count - 1))
                for tok in parts.dropFirst() {
                    if let r = parseFaceToken(tok) {
                        refs.append(r)
                    }
                }
                guard refs.count >= 3 else { continue }

                // Resolve position indices.
                var resolvedPos: [Int] = []
                resolvedPos.reserveCapacity(refs.count)
                var resolvedNormalPerVertex: [Int?] = []
                resolvedNormalPerVertex.reserveCapacity(refs.count)

                for r in refs {
                    guard let pi = resolveIndex(raw: r.posRaw, count: positions.count) else { resolvedPos.removeAll(); break }
                    resolvedPos.append(pi)

                    if let nr = r.normalRaw, let ni = resolveIndex(raw: nr, count: normals.count) {
                        resolvedNormalPerVertex.append(ni)
                    } else {
                        resolvedNormalPerVertex.append(nil)
                    }
                }
                guard resolvedPos.count == refs.count else { continue }

                // Face normal fallback (geometry).
                let p0g = positions[resolvedPos[0]]
                let p1g = positions[resolvedPos[1]]
                let p2g = positions[resolvedPos[2]]
                let faceNGeom = simd_cross(p1g - p0g, p2g - p0g)

                // Determine face color (debug palette, based on face normal).
                let c = faceColor(fromNormal: faceNGeom)

                // Emit per-face vertices (duplicate to keep pure face color).
                let base = vertices.count
                for (localIdx, pi) in resolvedPos.enumerated() {
                    let p = positions[pi] * importScale
                    let nRaw: SIMD3<Float> = {
                        if let ni = resolvedNormalPerVertex[localIdx] {
                            return normals[ni]
                        }
                        return faceNGeom
                    }()
                    let nLen2 = simd_length_squared(nRaw)
                    let nn = (nLen2 > 1e-10) ? (nRaw / sqrt(nLen2)) : SIMD3<Float>(0, 1, 0)
                    vertices.append(VertexPCN(position: p, color: c, normal: nn))
                }

                // Triangulate using a fan: (0, i, i+1)
                let b = UInt32(base)
                for i in 1..<(resolvedPos.count - 1) {
                    indices.append(b)
                    indices.append(b + UInt32(i))
                    indices.append(b + UInt32(i + 1))
                }

            default:
                continue
            }
        }

        return (vertices, indices)
    }

    private static func parseBinaryStlToFaceColoredMesh(
        data: Data,
        normalizeToMaxExtent targetMaxExtent: Float
    ) -> (vertices: [VertexPCN], indices: [UInt32])? {
        // Binary STL layout:
        // - 80 bytes header
        // - UInt32 triangle count (LE)
        // - N triangles, each 50 bytes:
        //   - normal: 3x Float32 LE
        //   - v0,v1,v2: 9x Float32 LE
        //   - attribute byte count: UInt16
        guard data.count >= 84 else { return nil }

        let triCount: UInt32 = {
            var v: UInt32 = 0
            _ = withUnsafeMutableBytes(of: &v) { dst in
                data.copyBytes(to: dst, from: 80..<84)
            }
            return UInt32(littleEndian: v)
        }()

        let expectedSize = 84 + Int(triCount) * 50
        guard data.count >= expectedSize else { return nil }

        var vertices: [VertexPCN] = []
        vertices.reserveCapacity(Int(triCount) * 3)
        var indices: [UInt32] = []
        indices.reserveCapacity(Int(triCount) * 3)

        var minV = SIMD3<Float>(repeating: .greatestFiniteMagnitude)
        var maxV = SIMD3<Float>(repeating: -.greatestFiniteMagnitude)

        @inline(__always)
        func readFloatLE(_ offset: Int) -> Float {
            var raw: UInt32 = 0
            _ = withUnsafeMutableBytes(of: &raw) { dst in
                data.copyBytes(to: dst, from: offset..<(offset + 4))
            }
            raw = UInt32(littleEndian: raw)
            return Float(bitPattern: raw)
        }

        let albedo = SIMD3<Float>(0.78, 0.78, 0.82) // neutral (use lighting to show form)

        for i in 0..<Int(triCount) {
            let baseOff = 84 + i * 50

            let nx = readFloatLE(baseOff + 0)
            let ny = readFloatLE(baseOff + 4)
            let nz = readFloatLE(baseOff + 8)
            let n = SIMD3<Float>(nx, ny, nz)

            let v0 = SIMD3<Float>(readFloatLE(baseOff + 12),
                                  readFloatLE(baseOff + 16),
                                  readFloatLE(baseOff + 20))
            let v1 = SIMD3<Float>(readFloatLE(baseOff + 24),
                                  readFloatLE(baseOff + 28),
                                  readFloatLE(baseOff + 32))
            let v2 = SIMD3<Float>(readFloatLE(baseOff + 36),
                                  readFloatLE(baseOff + 40),
                                  readFloatLE(baseOff + 44))

            minV = simd_min(minV, simd_min(v0, simd_min(v1, v2)))
            maxV = simd_max(maxV, simd_max(v0, simd_max(v1, v2)))

            // Normal: prefer STL-provided; fallback to geometric face normal if missing/degenerate.
            let geomN = simd_cross(v1 - v0, v2 - v0)
            let chosenN: SIMD3<Float> = {
                let nLen2 = simd_length_squared(n)
                if nLen2 > 1e-10 { return n }
                return geomN
            }()
            let chosenLen2 = simd_length_squared(chosenN)
            let nn = (chosenLen2 > 1e-10) ? (chosenN / sqrt(chosenLen2)) : SIMD3<Float>(0, 1, 0)

            let baseIndex = UInt32(vertices.count)
            vertices.append(VertexPCN(position: v0, color: albedo, normal: nn))
            vertices.append(VertexPCN(position: v1, color: albedo, normal: nn))
            vertices.append(VertexPCN(position: v2, color: albedo, normal: nn))

            indices.append(baseIndex)
            indices.append(baseIndex + 1)
            indices.append(baseIndex + 2)
        }

        // Normalize mesh to be centered at origin and fit within a predictable extent.
        let center = (minV + maxV) * 0.5
        let ext = maxV - minV
        let maxExtent = max(ext.x, max(ext.y, ext.z))
        if maxExtent > 1e-10 {
            let scale = targetMaxExtent / maxExtent
            for idx in vertices.indices {
                vertices[idx].position = (vertices[idx].position - center) * scale
            }
        }

        // Smooth normals (Phong-like shading) for STL triangle soup.
        //
        // Why:
        // - STL usually stores per-triangle normals. If we feed the same normal to all 3 vertices,
        //   lighting becomes flat per triangle (faceted look).
        // - To make surfaces look smoother, we compute per-vertex normals by averaging adjacent
        //   triangle normals at shared vertex positions, with an optional crease-angle to preserve hard edges.
        Self.applySmoothNormalsForTriSoup(
            vertices: &vertices,
            indices: indices,
            positionQuantizeEps: 1e-4,
            creaseAngleDeg: 60
        )

        return (vertices, indices)
    }

    // MARK: - Normal processing

    private struct QuantizedPosKey: Hashable {
        let x: Int32
        let y: Int32
        let z: Int32
    }

    /// Compute smooth vertex normals for a triangle soup mesh.
    ///
    /// - Parameters:
    ///   - positionQuantizeEps: Position quantization step used to detect "shared vertices" in float space.
    ///   - creaseAngleDeg: Angle threshold for preserving hard edges. 180 = fully smooth.
    private static func applySmoothNormalsForTriSoup(
        vertices: inout [VertexPCN],
        indices: [UInt32],
        positionQuantizeEps: Float,
        creaseAngleDeg: Float
    ) {
        guard vertices.count >= 3, indices.count >= 3 else { return }

        let eps = max(positionQuantizeEps, 1e-9)
        let creaseCos: Float = {
            let deg = max(0, min(180, creaseAngleDeg))
            return cos((deg * .pi) / 180.0)
        }()

        // For each vertex index, store its triangle's (area-weighted) face normal.
        // (STL path currently generates unique vertices per triangle, but we keep this generic.)
        var faceNByVertex = Array(repeating: SIMD3<Float>(0, 0, 0), count: vertices.count)

        let triCount = indices.count / 3
        if triCount == 0 { return }

        for t in 0..<triCount {
            let i0 = Int(indices[t * 3 + 0])
            let i1 = Int(indices[t * 3 + 1])
            let i2 = Int(indices[t * 3 + 2])
            if i0 < 0 || i0 >= vertices.count || i1 < 0 || i1 >= vertices.count || i2 < 0 || i2 >= vertices.count {
                continue
            }

            let p0 = vertices[i0].position
            let p1 = vertices[i1].position
            let p2 = vertices[i2].position

            var fn = simd_cross(p1 - p0, p2 - p0) // area-weighted
            let fnLen2 = simd_length_squared(fn)
            if fnLen2 < 1e-16 { continue }

            // Orientation fix: align geometric face normal with the stored (STL-provided) normal
            // to reduce cancellation when averaging (some STL files have inconsistent winding).
            let ref = vertices[i0].normal
            if simd_dot(fn, ref) < 0 { fn = -fn }

            faceNByVertex[i0] = fn
            faceNByVertex[i1] = fn
            faceNByVertex[i2] = fn
        }

        // Group vertex indices by quantized position key.
        var groups: [QuantizedPosKey: [Int]] = [:]
        groups.reserveCapacity(vertices.count / 3)

        @inline(__always)
        func key(for p: SIMD3<Float>) -> QuantizedPosKey {
            let qx = Int32((p.x / eps).rounded())
            let qy = Int32((p.y / eps).rounded())
            let qz = Int32((p.z / eps).rounded())
            return QuantizedPosKey(x: qx, y: qy, z: qz)
        }

        for i in vertices.indices {
            groups[key(for: vertices[i].position), default: []].append(i)
        }

        struct Cluster {
            var sum: SIMD3<Float>           // accumulated (area-weighted) normal
            var repUnit: SIMD3<Float>       // representative unit direction for crease test
            var indices: [Int]              // vertex indices in this cluster
        }

        // For each group, optionally split by crease angle and write averaged normals.
        for (_, idxs) in groups {
            if idxs.count <= 1 { continue }

            var clusters: [Cluster] = []
            clusters.reserveCapacity(min(4, idxs.count))

            for vi in idxs {
                let fn = faceNByVertex[vi]
                let fnLen2 = simd_length_squared(fn)
                if fnLen2 < 1e-16 { continue }
                let unit = fn / sqrt(fnLen2)

                var matched = false
                for ci in clusters.indices {
                    // If close enough in angle, merge into this cluster.
                    if simd_dot(unit, clusters[ci].repUnit) >= creaseCos {
                        clusters[ci].sum += fn
                        let sLen2 = simd_length_squared(clusters[ci].sum)
                        if sLen2 > 1e-16 {
                            clusters[ci].repUnit = clusters[ci].sum / sqrt(sLen2)
                        }
                        clusters[ci].indices.append(vi)
                        matched = true
                        break
                    }
                }

                if !matched {
                    clusters.append(Cluster(sum: fn, repUnit: unit, indices: [vi]))
                }
            }

            for c in clusters {
                let sLen2 = simd_length_squared(c.sum)
                if sLen2 < 1e-16 { continue }
                let n = c.sum / sqrt(sLen2)
                for vi in c.indices {
                    vertices[vi].normal = n
                }
            }
        }
    }
}
