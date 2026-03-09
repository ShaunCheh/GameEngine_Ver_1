import Metal
import simd

/// Scene-provided lighting description (world-space lights + optional camera-attached headlight).
///
/// Design goals:
/// - Scene owns lighting intent.
/// - Renderer consumes lighting, converts to VIEW-space GPU structs, and uploads to a buffer.
/// - Shaders only read VIEW-space lights (simplifies math & enables camera headlight easily).
struct RenderLightingRig: Equatable {
    /// Ambient intensity in [0, +inf). Typical: 0.05 ~ 0.25.
    var ambientIntensity: Float = 0.12

    /// World-space lights (directional / point).
    var worldLights: [RenderLight] = []

    /// Camera-attached light (headlight). Converted directly in VIEW space.
    var headlight: HeadlightConfig? = .point(color: SIMD3<Float>(1, 1, 1), intensity: 1.8, range: 12.0)

    static func headlightPoint(
        ambient: Float = 0.12,
        color: SIMD3<Float> = SIMD3<Float>(1, 1, 1),
        intensity: Float = 1.8,
        range: Float = 12.0
    ) -> RenderLightingRig {
        RenderLightingRig(
            ambientIntensity: ambient,
            worldLights: [],
            headlight: .point(color: color, intensity: intensity, range: range)
        )
    }

    static func boostedPreviewHeadlight() -> RenderLightingRig {
        RenderLightingRig(
            ambientIntensity: 0.48,
            worldLights: [],
            headlight: .point(color: SIMD3<Float>(1, 1, 1), intensity: 2.8, range: 24.0)
        )
    }

    static func threePointPreview() -> RenderLightingRig {
        RenderLightingRig(
            ambientIntensity: 0.28,
            worldLights: [
                .directional(directionWorld: simd_normalize(SIMD3<Float>(0.45, -0.25, 0.86)),
                             color: SIMD3<Float>(1.00, 0.98, 0.94),
                             intensity: 1.60),
                .directional(directionWorld: simd_normalize(SIMD3<Float>(-0.35, 0.40, 0.85)),
                             color: SIMD3<Float>(0.86, 0.92, 1.00),
                             intensity: 0.70),
                .directional(directionWorld: simd_normalize(SIMD3<Float>(-0.15, -0.95, 0.25)),
                             color: SIMD3<Float>(1.00, 1.00, 1.00),
                             intensity: 0.45),
            ],
            headlight: nil
        )
    }
}

enum RenderLight: Equatable {
    /// Directional light with a WORLD-space to-light direction.
    ///
    /// Convention: `directionWorld` is the direction from a shaded point towards the light source
    /// (used directly as `L` in Lambert dot(N,L) after converting to view space).
    case directional(directionWorld: SIMD3<Float>, color: SIMD3<Float>, intensity: Float)

    /// Point light with a WORLD-space position.
    case point(positionWorld: SIMD3<Float>, color: SIMD3<Float>, intensity: Float, range: Float)
}

enum HeadlightConfig: Equatable {
    /// A directional headlight in VIEW space (constant to-light direction).
    case directional(color: SIMD3<Float>, intensity: Float, directionVS: SIMD3<Float>)

    /// A point headlight located at the camera (VIEW space origin).
    case point(color: SIMD3<Float>, intensity: Float, range: Float)
}

/// CPU-side utilities for packing lighting into a GPU buffer.
enum LightingSystem {
    /// Must match `kMaxLights` in `Shaders.metal`.
    static let maxLights: Int = 8

    // MARK: GPU structs (layout must match Metal)

    /// GPU light packed as 3 float4s (16-byte aligned, easy to share between Swift/MSL).
    ///
    /// - `posVS_type`: xyz = position in VIEW space (for point), w = type (0=directional, 1=point)
    /// - `dirVS_range`: xyz = to-light direction in VIEW space (for directional), w = range (for point)
    /// - `color_intensity`: rgb = light color, w = intensity
    struct LightGPU: Equatable {
        var posVS_type: SIMD4<Float> = SIMD4<Float>(0, 0, 0, 0)
        var dirVS_range: SIMD4<Float> = SIMD4<Float>(0, 0, 1, 0)
        var color_intensity: SIMD4<Float> = SIMD4<Float>(1, 1, 1, 1)
    }

    /// Header for the lighting buffer (16 bytes).
    struct LightingHeaderGPU: Equatable {
        var lightCount: UInt32 = 0
        var ambient: Float = 0.12
        var _pad0: SIMD2<Float> = .zero
    }

    static var gpuBufferLength: Int {
        MemoryLayout<LightingHeaderGPU>.stride + maxLights * MemoryLayout<LightGPU>.stride
    }

    /// Create a reusable GPU buffer for lighting uniforms.
    static func makeLightingBuffer(device: MTLDevice, label: String = "Uniforms.Lighting") -> MTLBuffer {
        guard let buf = device.makeBuffer(length: gpuBufferLength, options: []) else {
            fatalError("Failed to create lighting uniforms buffer")
        }
        buf.label = label
        return buf
    }

    /// Write lighting data into an existing `MTLBuffer`.
    ///
    /// - Parameters:
    ///   - rig: Scene-provided lighting rig (world lights + optional headlight).
    ///   - viewMatrix: Current camera view matrix (WORLD->VIEW).
    ///   - buffer: Must be at least `byteOffset + gpuBufferLength` bytes.
    ///   - byteOffset: Destination offset inside `buffer` (use aligned offsets for safety).
    static func writeGPUUniforms(
        rig: RenderLightingRig,
        viewMatrix: simd_float4x4,
        into buffer: MTLBuffer,
        byteOffset: Int = 0
    ) {
        precondition(byteOffset >= 0, "byteOffset must be non-negative")
        precondition(buffer.length >= byteOffset + gpuBufferLength, "Lighting buffer too small")

        // Build VIEW-space lights in stable order:
        // 1) worldLights (converted to VS)
        // 2) headlight (already VS)
        var gpuLights: [LightGPU] = []
        gpuLights.reserveCapacity(maxLights)

        @inline(__always)
        func addDirectional(dirVS: SIMD3<Float>, color: SIMD3<Float>, intensity: Float) {
            guard gpuLights.count < maxLights else { return }
            let d = simd_normalize(dirVS)
            var l = LightGPU()
            l.posVS_type = SIMD4<Float>(0, 0, 0, 0) // type=0 (directional)
            l.dirVS_range = SIMD4<Float>(d.x, d.y, d.z, 0)
            l.color_intensity = SIMD4<Float>(color.x, color.y, color.z, intensity)
            gpuLights.append(l)
        }

        @inline(__always)
        func addPoint(posVS: SIMD3<Float>, color: SIMD3<Float>, intensity: Float, range: Float) {
            guard gpuLights.count < maxLights else { return }
            var l = LightGPU()
            l.posVS_type = SIMD4<Float>(posVS.x, posVS.y, posVS.z, 1) // type=1 (point)
            l.dirVS_range = SIMD4<Float>(0, 0, 0, max(0, range))
            l.color_intensity = SIMD4<Float>(color.x, color.y, color.z, intensity)
            gpuLights.append(l)
        }

        // 1) World lights -> view space
        for w in rig.worldLights {
            if gpuLights.count >= maxLights { break }
            switch w {
            case .directional(let dirWorld, let color, let intensity):
                let d4 = viewMatrix * SIMD4<Float>(dirWorld.x, dirWorld.y, dirWorld.z, 0)
                let dVS = SIMD3<Float>(d4.x, d4.y, d4.z)
                addDirectional(dirVS: dVS, color: color, intensity: intensity)

            case .point(let posWorld, let color, let intensity, let range):
                let p4 = viewMatrix * SIMD4<Float>(posWorld.x, posWorld.y, posWorld.z, 1)
                let pVS = SIMD3<Float>(p4.x, p4.y, p4.z)
                addPoint(posVS: pVS, color: color, intensity: intensity, range: range)
            }
        }

        // 2) Headlight (camera-attached, view space)
        if gpuLights.count < maxLights, let head = rig.headlight {
            switch head {
            case .directional(let color, let intensity, let directionVS):
                addDirectional(dirVS: directionVS, color: color, intensity: intensity)

            case .point(let color, let intensity, let range):
                addPoint(posVS: SIMD3<Float>(0, 0, 0), color: color, intensity: intensity, range: range)
            }
        }

        // Header
        var header = LightingHeaderGPU()
        header.lightCount = UInt32(gpuLights.count)
        header.ambient = max(0, rig.ambientIntensity)

        // Write to buffer (header + fixed-size lights array).
        let base = buffer.contents().advanced(by: byteOffset)
        base.storeBytes(of: header, as: LightingHeaderGPU.self)

        let lightsBase = base.advanced(by: MemoryLayout<LightingHeaderGPU>.stride)
        let lightsPtr = lightsBase.bindMemory(to: LightGPU.self, capacity: maxLights)

        // Fill used lights then zero the rest.
        var i = 0
        for l in gpuLights {
            lightsPtr[i] = l
            i += 1
        }
        while i < maxLights {
            lightsPtr[i] = LightGPU(
                posVS_type: SIMD4<Float>(0, 0, 0, 0),
                dirVS_range: SIMD4<Float>(0, 0, 1, 0),
                color_intensity: SIMD4<Float>(0, 0, 0, 0)
            )
            i += 1
        }
    }
}

