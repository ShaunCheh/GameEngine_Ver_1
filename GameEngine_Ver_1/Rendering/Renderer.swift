import Foundation
import MetalKit
import simd

final class Renderer {
    private let queue: MTLCommandQueue
    private weak var view: MTKView?
    private let viewports: ViewportSystem

    private let pipeline: MTLRenderPipelineState
    private let depthState: MTLDepthStencilState

    private let vertexBuffer: MTLBuffer
    private let indexBuffer: MTLBuffer
    private let indexCount: Int

    private let fovYRadians: Float = 65 * (.pi / 180)
    private let nearZ: Float = 0.1
    private let farZ: Float = 100

    init(mtkView: MTKView, viewports: ViewportSystem) {
        self.view = mtkView
        self.viewports = viewports
        guard let device = mtkView.device else {
            fatalError("MTKView.device must be set before creating Renderer")
        }
        guard let q = device.makeCommandQueue() else {
            fatalError("Failed to create MTLCommandQueue")
        }
        self.queue = q

        // MARK: - Pipeline

        guard let library = device.makeDefaultLibrary() else {
            fatalError("Failed to create default Metal library. Make sure .metal files are included in the target.")
        }
        guard let vs = library.makeFunction(name: "cube_vertex_main"),
              let fs = library.makeFunction(name: "cube_fragment_main") else {
            fatalError("Missing Metal shader functions: cube_vertex_main / cube_fragment_main")
        }

        let vertexDescriptor = MTLVertexDescriptor()
        vertexDescriptor.attributes[0].format = .float3
        vertexDescriptor.attributes[0].offset = 0
        vertexDescriptor.attributes[0].bufferIndex = 0
        vertexDescriptor.attributes[1].format = .float4
        vertexDescriptor.attributes[1].offset = MemoryLayout<CubeVertex>.offset(of: \.color) ?? 0
        vertexDescriptor.attributes[1].bufferIndex = 0
        vertexDescriptor.layouts[0].stride = MemoryLayout<CubeVertex>.stride
        vertexDescriptor.layouts[0].stepFunction = .perVertex

        let rpDesc = MTLRenderPipelineDescriptor()
        rpDesc.label = "CubePipeline"
        rpDesc.vertexFunction = vs
        rpDesc.fragmentFunction = fs
        rpDesc.vertexDescriptor = vertexDescriptor
        rpDesc.colorAttachments[0].pixelFormat = mtkView.colorPixelFormat
        rpDesc.depthAttachmentPixelFormat = mtkView.depthStencilPixelFormat
        rpDesc.sampleCount = mtkView.sampleCount

        do {
            self.pipeline = try device.makeRenderPipelineState(descriptor: rpDesc)
        } catch {
            fatalError("Failed to create render pipeline state: \(error)")
        }

        let dsDesc = MTLDepthStencilDescriptor()
        dsDesc.depthCompareFunction = .less
        dsDesc.isDepthWriteEnabled = true
        guard let ds = device.makeDepthStencilState(descriptor: dsDesc) else {
            fatalError("Failed to create depth stencil state")
        }
        self.depthState = ds

        // MARK: - Mesh

        let mesh = Self.makeCubeMesh()
        self.indexCount = mesh.indices.count

        guard let vb = device.makeBuffer(bytes: mesh.vertices,
                                         length: mesh.vertices.count * MemoryLayout<CubeVertex>.stride,
                                         options: .storageModeShared),
              let ib = device.makeBuffer(bytes: mesh.indices,
                                         length: mesh.indices.count * MemoryLayout<UInt16>.stride,
                                         options: .storageModeShared) else {
            fatalError("Failed to create mesh buffers")
        }
        self.vertexBuffer = vb
        self.indexBuffer = ib
    }

    func drawFrame(viewMatrix: simd_float4x4, modelMatrix: simd_float4x4) {
        guard let v = view,
              let drawable = v.currentDrawable,
              let rpd = v.currentRenderPassDescriptor,
              let cmd = queue.makeCommandBuffer(),
              let enc = cmd.makeRenderCommandEncoder(descriptor: rpd) else { return }

        // Ensure depth is cleared if enabled on the view.
        if let depth = rpd.depthAttachment {
            depth.loadAction = .clear
            depth.storeAction = .dontCare
            depth.clearDepth = 1.0
        }

        enc.setRenderPipelineState(pipeline)
        enc.setDepthStencilState(depthState)
        // Note: Demo mesh winding may vary by face; disable culling for robustness.
        enc.setCullMode(.none)
        enc.setFrontFacing(.counterClockwise)

        enc.setVertexBuffer(vertexBuffer, offset: 0, index: 0)

        let layout = viewports.layout
        let windowPxH = layout.windowPixelSize.height

        for vp in layout.viewports {
            let r = vp.rectPxTopLeft
            let metalY = Double(windowPxH - (r.origin.y + r.size.height))
            enc.setViewport(MTLViewport(
                originX: Double(r.origin.x),
                originY: metalY,
                width: Double(r.size.width),
                height: Double(r.size.height),
                znear: 0,
                zfar: 1
            ))

            let w = max(1, Float(r.size.width))
            let h = max(1, Float(r.size.height))
            let aspect = w / h
            let proj = simd_float4x4.perspectiveRH_ZO(fovYRadians: fovYRadians,
                                                      aspect: aspect,
                                                      nearZ: nearZ,
                                                      farZ: farZ)

            var uniforms = CubeUniforms(mvp: proj * viewMatrix * modelMatrix)
            enc.setVertexBytes(&uniforms, length: MemoryLayout<CubeUniforms>.stride, index: 1)

            enc.drawIndexedPrimitives(type: .triangle,
                                      indexCount: indexCount,
                                      indexType: .uint16,
                                      indexBuffer: indexBuffer,
                                      indexBufferOffset: 0)
        }

        enc.endEncoding()
        cmd.present(drawable)
        cmd.commit()
    }
}

private struct CubeVertex {
    var position: SIMD3<Float>
    var color: SIMD4<Float>
}

private struct CubeUniforms {
    var mvp: simd_float4x4
}

private extension Renderer {
    static func makeCubeMesh() -> (vertices: [CubeVertex], indices: [UInt16]) {
        let p: Float = 0.5

        func v(_ x: Float, _ y: Float, _ z: Float, _ c: SIMD4<Float>) -> CubeVertex {
            .init(position: .init(x, y, z), color: c)
        }

        let red     = SIMD4<Float>(1, 0, 0, 1)
        let green   = SIMD4<Float>(0, 1, 0, 1)
        let blue    = SIMD4<Float>(0, 0, 1, 1)
        let yellow  = SIMD4<Float>(1, 1, 0, 1)
        let cyan    = SIMD4<Float>(0, 1, 1, 1)
        let magenta = SIMD4<Float>(1, 0, 1, 1)

        // 24 vertices (4 per face)
        let vertices: [CubeVertex] = [
            // +X (right)
            v(+p, -p, -p, red),    v(+p, +p, -p, red),    v(+p, +p, +p, red),    v(+p, -p, +p, red),
            // -X (left)
            v(-p, -p, +p, green),  v(-p, +p, +p, green),  v(-p, +p, -p, green),  v(-p, -p, -p, green),
            // +Y (top)
            v(-p, +p, -p, blue),   v(-p, +p, +p, blue),   v(+p, +p, +p, blue),   v(+p, +p, -p, blue),
            // -Y (bottom)
            v(-p, -p, +p, yellow), v(-p, -p, -p, yellow), v(+p, -p, -p, yellow), v(+p, -p, +p, yellow),
            // +Z (front)
            v(+p, -p, +p, cyan),   v(+p, +p, +p, cyan),   v(-p, +p, +p, cyan),   v(-p, -p, +p, cyan),
            // -Z (back)
            v(-p, -p, -p, magenta),v(-p, +p, -p, magenta),v(+p, +p, -p, magenta),v(+p, -p, -p, magenta),
        ]

        // 36 indices (6 per face)
        let indices: [UInt16] = [
            0, 1, 2, 2, 3, 0,       // +X
            4, 5, 6, 6, 7, 4,       // -X
            8, 9, 10, 10, 11, 8,    // +Y
            12, 13, 14, 14, 15, 12, // -Y
            16, 17, 18, 18, 19, 16, // +Z
            20, 21, 22, 22, 23, 20, // -Z
        ]

        return (vertices, indices)
    }
}
