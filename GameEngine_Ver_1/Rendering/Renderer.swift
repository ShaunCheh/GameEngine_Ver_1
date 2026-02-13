import Foundation
import MetalKit
import simd

/// Which mesh resource `Renderer` should load and draw.
enum RenderMeshResource: Equatable {
    case obj(name: String)
    case stl(name: String)
}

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

    private let meshVertexBuffer: MTLBuffer
    private let meshIndexBuffer: MTLBuffer
    private let meshIndexCount: Int

    init(mtkView: MTKView, viewports: ViewportSystem, meshResource: RenderMeshResource = .obj(name: "cube")) {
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
        let mesh: (vertexBuffer: MTLBuffer, indexBuffer: MTLBuffer, indexCount: Int) = {
            switch meshResource {
            case .stl(let name):
                return Self.makeStlMesh(device: device, resourceName: name, resourceExtension: "stl")
                    ?? Self.makeObjMesh(device: device, resourceName: "cube", resourceExtension: "obj")
                    ?? Self.makeCubeMesh(device: device)
            case .obj(let name):
                return Self.makeObjMesh(device: device, resourceName: name, resourceExtension: "obj")
                    ?? Self.makeCubeMesh(device: device)
            }
        }()
        self.meshVertexBuffer = mesh.vertexBuffer
        self.meshIndexBuffer = mesh.indexBuffer
        self.meshIndexCount = mesh.indexCount

        self.depthState = Self.makeDepthState(device: device)
        self.pipeline = Self.makePipeline(device: device, view: mtkView)
    }

    func drawFrame(camera: RenderCamera, modelMatrix: simd_float4x4) {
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

        let viewModel = camera.viewMatrix * modelMatrix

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
            let proj = camera.projectionMatrix(aspect: aspect)
            var uniforms = Uniforms(mvp: proj * viewModel)
            enc.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)

            // 1) Solid-color mesh (triangles)
            enc.setVertexBuffer(meshVertexBuffer, offset: 0, index: 0)
            enc.drawIndexedPrimitives(
                type: .triangle,
                indexCount: meshIndexCount,
                indexType: .uint32,
                indexBuffer: meshIndexBuffer,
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

    private static func makeObjMesh(
        device: MTLDevice,
        resourceName: String,
        resourceExtension: String
    ) -> (vertexBuffer: MTLBuffer, indexBuffer: MTLBuffer, indexCount: Int)? {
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
            return Self.makeMeshBuffers(device: device, vertices: parsed.vertices, indices: parsed.indices,
                                        vertexLabel: "Mesh.OBJ.Vertices", indexLabel: "Mesh.OBJ.Indices")
        } catch {
#if DEBUG
            print("[Renderer] Failed to load OBJ \(resourceName).\(resourceExtension): \(error)")
#endif
            return nil
        }
    }

    private static func makeStlMesh(
        device: MTLDevice,
        resourceName: String,
        resourceExtension: String
    ) -> (vertexBuffer: MTLBuffer, indexBuffer: MTLBuffer, indexCount: Int)? {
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
            return Self.makeMeshBuffers(device: device, vertices: parsed.vertices, indices: parsed.indices,
                                        vertexLabel: "Mesh.STL.Vertices", indexLabel: "Mesh.STL.Indices")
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

        var vertices: [VertexPC] = []
        vertices.reserveCapacity(24)
        var indices: [UInt32] = []
        indices.reserveCapacity(36)

        @inline(__always)
        func addFace(_ v0: SIMD3<Float>, _ v1: SIMD3<Float>, _ v2: SIMD3<Float>, _ v3: SIMD3<Float>, color: SIMD3<Float>) {
            let base = UInt32(vertices.count)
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

        return Self.makeMeshBuffers(device: device, vertices: vertices, indices: indices,
                                    vertexLabel: "Mesh.Cube.Vertices", indexLabel: "Mesh.Cube.Indices")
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

    // MARK: - Mesh helpers / OBJ parsing

    private static func makeMeshBuffers(
        device: MTLDevice,
        vertices: [VertexPC],
        indices: [UInt32],
        vertexLabel: String,
        indexLabel: String
    ) -> (vertexBuffer: MTLBuffer, indexBuffer: MTLBuffer, indexCount: Int) {
        guard let vb = device.makeBuffer(bytes: vertices,
                                         length: MemoryLayout<VertexPC>.stride * vertices.count,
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

    private static func parseObjToFaceColoredMesh(text: String, importScale: Float) -> (vertices: [VertexPC], indices: [UInt32]) {
        struct FaceRef {
            let posRaw: Int
            let normalRaw: Int?
        }

        var positions: [SIMD3<Float>] = []
        var normals: [SIMD3<Float>] = []

        var vertices: [VertexPC] = []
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
                var resolvedNormal: Int? = nil

                for r in refs {
                    guard let pi = resolveIndex(raw: r.posRaw, count: positions.count) else { resolvedPos.removeAll(); break }
                    resolvedPos.append(pi)

                    if resolvedNormal == nil, let nr = r.normalRaw, let ni = resolveIndex(raw: nr, count: normals.count) {
                        resolvedNormal = ni
                    }
                }
                guard resolvedPos.count == refs.count else { continue }

                // Determine face color.
                let n: SIMD3<Float> = {
                    if let ni = resolvedNormal {
                        return normals[ni]
                    }
                    // Fallback normal from geometry (first 3 vertices).
                    let p0 = positions[resolvedPos[0]]
                    let p1 = positions[resolvedPos[1]]
                    let p2 = positions[resolvedPos[2]]
                    return simd_cross(p1 - p0, p2 - p0)
                }()
                let c = faceColor(fromNormal: n)

                // Emit per-face vertices (duplicate to keep pure face color).
                let base = vertices.count
                for pi in resolvedPos {
                    let p = positions[pi] * importScale
                    vertices.append(VertexPC(position: p, color: c))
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
    ) -> (vertices: [VertexPC], indices: [UInt32])? {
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

        var vertices: [VertexPC] = []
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

        @inline(__always)
        func clamp01(_ x: Float) -> Float { max(0, min(1, x)) }

        for i in 0..<Int(triCount) {
            let baseOff = 84 + i * 50

            let nx = readFloatLE(baseOff + 0)
            let ny = readFloatLE(baseOff + 4)
            let nz = readFloatLE(baseOff + 8)
            let n = SIMD3<Float>(nx, ny, nz)

            // Cheap “pseudo lighting” color from normal direction.
            let nLen2 = simd_length_squared(n)
            let nn = (nLen2 > 1e-10) ? (n / sqrt(nLen2)) : SIMD3<Float>(0, 1, 0)
            let c = SIMD3<Float>(clamp01(abs(nn.x)), clamp01(abs(nn.y)), clamp01(abs(nn.z)))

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

            let baseIndex = UInt32(vertices.count)
            vertices.append(VertexPC(position: v0, color: c))
            vertices.append(VertexPC(position: v1, color: c))
            vertices.append(VertexPC(position: v2, color: c))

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

        return (vertices, indices)
    }
}
