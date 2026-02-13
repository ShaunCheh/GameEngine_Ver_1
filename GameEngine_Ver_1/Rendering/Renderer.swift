import Foundation
import MetalKit
import simd

final class Renderer {
    // MARK: - Types

    private struct VertexPC {
        var position: SIMD3<Float>
        var color: SIMD3<Float>
    }

    private struct Uniforms {
        var mvp: simd_float4x4
    }

    // MARK: - Core

    private let device: MTLDevice
    private let queue: MTLCommandQueue
    private weak var view: MTKView?
    private let viewports: ViewportSystem

    // MARK: - GPU resources

    private let pipeline: MTLRenderPipelineState
    private let depthState: MTLDepthStencilState

    private let cubeVertexBuffer: MTLBuffer
    private let cubeIndexBuffer: MTLBuffer
    private let cubeIndexCount: Int

    // MARK: - Camera params

    private let fovYRadians: Float = (60.0 * .pi) / 180.0
    private let nearZ: Float = 0.1
    private let farZ: Float = 100.0

    init(mtkView: MTKView, viewports: ViewportSystem) {
        self.view = mtkView
        self.viewports = viewports
        guard let device = mtkView.device else {
            fatalError("MTKView.device must be set before creating Renderer")
        }
        self.device = device
        guard let q = device.makeCommandQueue() else {
            fatalError("Failed to create MTLCommandQueue")
        }
        self.queue = q

        // Build GPU resources.
        let mesh = Self.makeCubeMesh(device: device)
        self.cubeVertexBuffer = mesh.vertexBuffer
        self.cubeIndexBuffer = mesh.indexBuffer
        self.cubeIndexCount = mesh.indexCount

        self.depthState = Self.makeDepthState(device: device)
        self.pipeline = Self.makePipeline(device: device, view: mtkView)
    }

    func drawFrame(viewMatrix: simd_float4x4, modelMatrix: simd_float4x4) {
        guard let v = view,
              let drawable = v.currentDrawable,
              let rpd = v.currentRenderPassDescriptor,
              let cmd = queue.makeCommandBuffer(),
              let enc = cmd.makeRenderCommandEncoder(descriptor: rpd) else { return }

        // Ensure depth is cleared when depth attachment is present.
        if let depth = rpd.depthAttachment {
            depth.loadAction = .clear
            depth.storeAction = .dontCare
            depth.clearDepth = 1.0
        }

        enc.setRenderPipelineState(pipeline)
        enc.setDepthStencilState(depthState)
        enc.setCullMode(.back)
        enc.setFrontFacing(.counterClockwise)

        let viewModel = viewMatrix * modelMatrix

        // Camera basis in MODEL space (for billboard labels).
        let invViewModel = simd_inverse(viewModel)
        var camRight = SIMD3<Float>(invViewModel.columns.0.x, invViewModel.columns.0.y, invViewModel.columns.0.z)
        var camUp = SIMD3<Float>(invViewModel.columns.1.x, invViewModel.columns.1.y, invViewModel.columns.1.z)
        camRight = simd_normalize(camRight)
        camUp = simd_normalize(camUp)
        let axisLineVertices = Self.makeAxesAndLabelsLineVertices(cameraRightModel: camRight,
                                                                  cameraUpModel: camUp)

        let layout = viewports.layout
        let windowPxH = layout.windowPixelSize.height

        for vp in layout.viewports {
            let r = vp.rectPxTopLeft
            if r.size.width <= 0 || r.size.height <= 0 { continue }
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
            let proj = simd_float4x4.perspectiveRH_ZO(
                fovyRadians: fovYRadians,
                aspect: aspect,
                nearZ: nearZ,
                farZ: farZ
            )
            var uniforms = Uniforms(mvp: proj * viewModel)
            enc.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)

            // 1) Solid-color cube (triangles)
            enc.setVertexBuffer(cubeVertexBuffer, offset: 0, index: 0)
            enc.drawIndexedPrimitives(
                type: .triangle,
                indexCount: cubeIndexCount,
                indexType: .uint16,
                indexBuffer: cubeIndexBuffer,
                indexBufferOffset: 0
            )

            // 2) XYZ axes + labels (lines)
            axisLineVertices.withUnsafeBufferPointer { buf in
                guard let base = buf.baseAddress, buf.count > 0 else { return }
                enc.setVertexBytes(base, length: buf.count * MemoryLayout<VertexPC>.stride, index: 0)
                enc.drawPrimitives(type: .line, vertexStart: 0, vertexCount: buf.count)
            }
        }

        enc.endEncoding()
        cmd.present(drawable)
        cmd.commit()
    }

    // MARK: - Builders

    private static func makePipeline(device: MTLDevice, view: MTKView) -> MTLRenderPipelineState {
        guard let library = device.makeDefaultLibrary() else {
            fatalError("Failed to create default Metal library (missing .metal sources?)")
        }
        guard let vertexFn = library.makeFunction(name: "vertex_main"),
              let fragFn = library.makeFunction(name: "fragment_main") else {
            fatalError("Failed to find Metal shader functions (vertex_main / fragment_main)")
        }

        let vd = MTLVertexDescriptor()
        vd.attributes[0].format = .float3
        vd.attributes[0].offset = 0
        vd.attributes[0].bufferIndex = 0
        vd.attributes[1].format = .float3
        vd.attributes[1].offset = MemoryLayout<SIMD3<Float>>.stride
        vd.attributes[1].bufferIndex = 0
        vd.layouts[0].stride = MemoryLayout<VertexPC>.stride
        vd.layouts[0].stepFunction = .perVertex

        let desc = MTLRenderPipelineDescriptor()
        desc.label = "Pipeline.BasicVertexColor"
        desc.vertexFunction = vertexFn
        desc.fragmentFunction = fragFn
        desc.vertexDescriptor = vd
        desc.colorAttachments[0].pixelFormat = view.colorPixelFormat
        desc.depthAttachmentPixelFormat = view.depthStencilPixelFormat

        do {
            return try device.makeRenderPipelineState(descriptor: desc)
        } catch {
            fatalError("Failed to create render pipeline state: \(error)")
        }
    }

    private static func makeDepthState(device: MTLDevice) -> MTLDepthStencilState {
        let desc = MTLDepthStencilDescriptor()
        desc.depthCompareFunction = .less
        desc.isDepthWriteEnabled = true
        guard let state = device.makeDepthStencilState(descriptor: desc) else {
            fatalError("Failed to create depth state")
        }
        return state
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

        var vertices: [VertexPC] = []
        vertices.reserveCapacity(24)
        var indices: [UInt16] = []
        indices.reserveCapacity(36)

        @inline(__always)
        func addFace(_ v0: SIMD3<Float>, _ v1: SIMD3<Float>, _ v2: SIMD3<Float>, _ v3: SIMD3<Float>, color: SIMD3<Float>) {
            let base = UInt16(vertices.count)
            vertices.append(VertexPC(position: v0, color: color))
            vertices.append(VertexPC(position: v1, color: color))
            vertices.append(VertexPC(position: v2, color: color))
            vertices.append(VertexPC(position: v3, color: color))
            indices.append(contentsOf: [base, base + 1, base + 2, base, base + 2, base + 3])
        }

        // 6 faces, each with 4 unique vertices (solid face color).
        // Winding: counter-clockwise when viewed from outside of the cube.

        // +X
        addFace(SIMD3<Float>( h, -h, -h),
                SIMD3<Float>( h,  h, -h),
                SIMD3<Float>( h,  h,  h),
                SIMD3<Float>( h, -h,  h),
                color: cPosX)
        // -X
        addFace(SIMD3<Float>(-h, -h, -h),
                SIMD3<Float>(-h, -h,  h),
                SIMD3<Float>(-h,  h,  h),
                SIMD3<Float>(-h,  h, -h),
                color: cNegX)
        // +Y
        addFace(SIMD3<Float>(-h,  h, -h),
                SIMD3<Float>(-h,  h,  h),
                SIMD3<Float>( h,  h,  h),
                SIMD3<Float>( h,  h, -h),
                color: cPosY)
        // -Y
        addFace(SIMD3<Float>(-h, -h, -h),
                SIMD3<Float>( h, -h, -h),
                SIMD3<Float>( h, -h,  h),
                SIMD3<Float>(-h, -h,  h),
                color: cNegY)
        // +Z
        addFace(SIMD3<Float>(-h, -h,  h),
                SIMD3<Float>( h, -h,  h),
                SIMD3<Float>( h,  h,  h),
                SIMD3<Float>(-h,  h,  h),
                color: cPosZ)
        // -Z
        addFace(SIMD3<Float>( h, -h, -h),
                SIMD3<Float>(-h, -h, -h),
                SIMD3<Float>(-h,  h, -h),
                SIMD3<Float>( h,  h, -h),
                color: cNegZ)

        guard let vb = device.makeBuffer(bytes: vertices,
                                         length: MemoryLayout<VertexPC>.stride * vertices.count,
                                         options: []) else {
            fatalError("Failed to create cube vertex buffer")
        }
        vb.label = "Mesh.Cube.Vertices"

        guard let ib = device.makeBuffer(bytes: indices,
                                         length: MemoryLayout<UInt16>.stride * indices.count,
                                         options: []) else {
            fatalError("Failed to create cube index buffer")
        }
        ib.label = "Mesh.Cube.Indices"

        return (vb, ib, indices.count)
    }

    // MARK: - Debug lines (axes + labels)

    private static func makeAxesAndLabelsLineVertices(cameraRightModel: SIMD3<Float>,
                                                      cameraUpModel: SIMD3<Float>) -> [VertexPC] {
        var out: [VertexPC] = []
        out.reserveCapacity(64)

        @inline(__always)
        func addLine(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>) {
            out.append(VertexPC(position: a, color: c))
            out.append(VertexPC(position: b, color: c))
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
}
