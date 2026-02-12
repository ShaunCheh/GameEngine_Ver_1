20260212_131737_metal_cube_orbit_camera

## 目的

- **实现最小 3D 可见渲染**：用 Metal 绘制一个彩色立方体（含深度测试），用于验证引擎 `Rendering` 层已具备基本 3D pipeline 能力。
- **实现跨平台相机交互（Orbit Camera）**：
  - **iOS**：单指拖动旋转观察角度（camera yaw/pitch）；双指捏合缩放（camera distance）。
  - **macOS**：按住鼠标左键拖动旋转；触摸板双指缩放（magnify）缩放。
- **保持架构边界清晰**：平台层只做“输入采集/转发”，相机状态与矩阵计算放在 `Runtime`，绘制放在 `Rendering`。

## 时间戳来源（系统 date）

```bash
# File: (timestamp)
# Command: date +%Y%m%d_%H%M%S
20260212_131737
```

## 基于 git 的变更范围

### 1) `git diff --stat`（已跟踪文件的修改）

```bash
# File: (git diff --stat)
# Command: git diff --stat
 GameEngine_Ver_1/Input/InputSystem.swift           |  18 +++
 .../Platforms/iOS/iOSContentView.swift             |  22 +++
 .../Platforms/iOS/iOSViewController.swift          |   3 +
 .../Platforms/macOS/macOSViewController.swift      |   8 ++
 GameEngine_Ver_1/Rendering/Renderer.swift          | 159 ++++++++++++++++++++-
 GameEngine_Ver_1/Runtime/EngineRuntime.swift       |   6 +-
 6 files changed, 213 insertions(+), 3 deletions(-)
```

### 2) `git status --porcelain=v1`（包含未跟踪的新文件）

```bash
# File: (git status --porcelain=v1)
# Command: git status --porcelain=v1
 M GameEngine_Ver_1/Input/InputSystem.swift
 M GameEngine_Ver_1/Platforms/iOS/iOSContentView.swift
 M GameEngine_Ver_1/Platforms/iOS/iOSViewController.swift
 M GameEngine_Ver_1/Platforms/macOS/macOSViewController.swift
 M GameEngine_Ver_1/Rendering/Renderer.swift
 M GameEngine_Ver_1/Runtime/EngineRuntime.swift
?? GameEngine_Ver_1/Math/
?? GameEngine_Ver_1/Rendering/CubeShaders.metal
?? GameEngine_Ver_1/Runtime/CubeDemoScene.swift
```

### 3) 新增文件清单（未跟踪）

```bash
# File: (git ls-files --others --exclude-standard)
# Command: git ls-files --others --exclude-standard
GameEngine_Ver_1/Math/SimdMath.swift
GameEngine_Ver_1/Rendering/CubeShaders.metal
GameEngine_Ver_1/Runtime/CubeDemoScene.swift
```

## 修改点（Before vs After）

### 1) `Rendering`：`Renderer` 从“清屏 + present”升级为“绘制立方体 + 深度测试”

#### Before：仅清屏（无 draw call）

```swift
// File: GameEngine_Ver_1/Rendering/Renderer.swift
// Function: drawFrame()
// Purpose: 仅建立 commandBuffer/encoder；按 Viewport 设置 viewport；不绘制任何几何内容
import Foundation
import MetalKit

final class Renderer {
    private let queue: MTLCommandQueue
    private weak var view: MTKView?
    private let viewports: ViewportSystem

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
    }

    func drawFrame() {
        guard let v = view,
              let drawable = v.currentDrawable,
              let rpd = v.currentRenderPassDescriptor,
              let cmd = queue.makeCommandBuffer(),
              let enc = cmd.makeRenderCommandEncoder(descriptor: rpd) else { return }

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

            // draw content for vp.id ...
        }

        enc.endEncoding()
        cmd.present(drawable)
        cmd.commit()
    }
}
```

#### After：建立 pipeline + depth state，绘制彩色立方体

```swift
// File: GameEngine_Ver_1/Rendering/Renderer.swift
// Function: init(mtkView:viewports:) / drawFrame(viewMatrix:modelMatrix:)
// Purpose: 使用 `.metal` shader 创建 pipeline；开启 depth test；按 ViewportLayout 绘制彩色立方体（完整实现如下）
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
```

### 2) `Rendering`：新增 Metal Shader（MVP + 颜色输出）

```metal
// File: GameEngine_Ver_1/Rendering/CubeShaders.metal
// Function: cube_vertex_main / cube_fragment_main
// Purpose: 顶点做 MVP 变换；像素直接输出 vertex color（便于快速验证 draw call 在跑）
#include <metal_stdlib>
using namespace metal;

struct CubeVertexIn {
    float3 position [[attribute(0)]];
    float4 color    [[attribute(1)]];
};

struct CubeVertexOut {
    float4 position [[position]];
    float4 color;
};

struct CubeUniforms {
    float4x4 mvp;
};

vertex CubeVertexOut cube_vertex_main(CubeVertexIn in                 [[stage_in]],
                                      constant CubeUniforms& uniforms [[buffer(1)]])
{
    CubeVertexOut out;
    out.position = uniforms.mvp * float4(in.position, 1.0);
    out.color = in.color;
    return out;
}

fragment float4 cube_fragment_main(CubeVertexOut in [[stage_in]]) {
    return in.color;
}
```

### 3) `Runtime`：`EngineRuntime` 驱动 Demo Scene，并将 view/model matrix 传给 `Renderer`

#### Before：直接 `renderer.drawFrame()`

```swift
// File: GameEngine_Ver_1/Runtime/EngineRuntime.swift
// Function: tickRenderFrame()
// Purpose: drain -> flush commands -> draw（当时 draw 只有清屏）
func tickRenderFrame() {
    events.drain()
    presentation.flushControlCommands()
    renderer.drawFrame()
}
```

#### After：`demoScene.update(input:)` -> `renderer.drawFrame(viewMatrix:modelMatrix:)`

```swift
// File: GameEngine_Ver_1/Runtime/EngineRuntime.swift
// Function: tickRenderFrame()
// Purpose: 每帧用输入更新 orbit camera，再把矩阵交给 Renderer 绘制立方体
private let demoScene = CubeDemoScene()

func tickRenderFrame() {
    events.drain()
    presentation.flushControlCommands()
    demoScene.update(input: input.current)
    renderer.drawFrame(viewMatrix: demoScene.frameState.viewMatrix,
                       modelMatrix: demoScene.frameState.modelMatrix)
}
```

### 4) `Runtime`：新增 `CubeDemoScene`（Orbit Camera：旋转 + 缩放）

```swift
// File: GameEngine_Ver_1/Runtime/CubeDemoScene.swift
// Function: update(input:)
// Purpose: iOS 单指拖动 / macOS 左键拖动 -> yaw/pitch；pinch/magnify -> distance（完整实现如下）
import Foundation
import CoreGraphics
import simd

/// Demo scene: render a cube with an orbit camera.
///
/// Controls:
/// - iOS: single-finger drag rotates camera; pinch zoom changes distance.
/// - macOS: left-mouse drag rotates camera; trackpad magnify zoom changes distance.
final class CubeDemoScene {
    struct FrameState {
        var viewMatrix: simd_float4x4
        var modelMatrix: simd_float4x4
    }

    private(set) var frameState: FrameState

    // MARK: Orbit camera state

    private var yaw: Float = 0
    private var pitch: Float = 0.25
    private var distance: Float = 3.0

    private let minDistance: Float = 1.2
    private let maxDistance: Float = 12.0

    private let rotationSpeedRadPerPx: Float = 0.005
    private let zoomSpeedUnitsPerDelta: Float = 6.0

    // MARK: Touch tracking (in px)

    private var touchPositionsPx: [Int: CGPoint] = [:]

    init() {
        self.frameState = .init(viewMatrix: matrix_identity_float4x4,
                                modelMatrix: matrix_identity_float4x4)
        updateViewMatrix()
    }

    func update(input: InputSystem.InputSnapshot) {
        // 1) Zoom (pinch / magnify)
        if input.zoomDelta != 0 {
            let dz = Float(input.zoomDelta)
            // Positive dz means "zoom in" -> reduce distance.
            distance -= dz * zoomSpeedUnitsPerDelta
            distance = max(minDistance, min(maxDistance, distance))
        }

        // 2) Rotation (drag)
        var rotateDeltaPx = CGPoint.zero

        // iOS: single touch move rotates (ignore when multi-touch active)
        if !input.touches.isEmpty {
            rotateDeltaPx = consumeSingleTouchRotateDeltaPx(from: input.touches)
        }

        // macOS: left mouse drag rotates
        if input.pressedMouseButtons.contains(.left) {
            rotateDeltaPx.x += input.pointerDeltaPx.x
            rotateDeltaPx.y += input.pointerDeltaPx.y
        }

        if rotateDeltaPx.x != 0 || rotateDeltaPx.y != 0 {
            let dx = Float(rotateDeltaPx.x)
            let dy = Float(rotateDeltaPx.y)

            yaw += dx * rotationSpeedRadPerPx
            // screen y is down; dragging up should pitch up => subtract dy.
            pitch -= dy * rotationSpeedRadPerPx
            pitch = max(-1.4, min(1.4, pitch))
        }

        updateViewMatrix()
    }

    private func consumeSingleTouchRotateDeltaPx(from events: [InputSystem.TouchPoint]) -> CGPoint {
        var delta = CGPoint.zero

        for e in events {
            switch e.phase {
            case .began:
                touchPositionsPx[e.id] = e.positionPx

            case .moved:
                // Only rotate if exactly 1 active touch; ignore when pinching.
                if touchPositionsPx.count == 1, let prev = touchPositionsPx[e.id] {
                    delta.x += e.positionPx.x - prev.x
                    delta.y += e.positionPx.y - prev.y
                }
                touchPositionsPx[e.id] = e.positionPx

            case .ended, .cancelled:
                touchPositionsPx.removeValue(forKey: e.id)
            }
        }

        // If multi-touch is active, suppress rotation completely.
        if touchPositionsPx.count != 1 {
            return .zero
        }
        return delta
    }

    private func updateViewMatrix() {
        let target = SIMD3<Float>(0, 0, 0)
        let eye = computeEyePosition()
        frameState.viewMatrix = simd_float4x4.lookAtRH(eye: eye, center: target, up: SIMD3<Float>(0, 1, 0))
        frameState.modelMatrix = matrix_identity_float4x4
    }

    private func computeEyePosition() -> SIMD3<Float> {
        let cosPitch = Float(cos(Double(pitch)))
        let sinPitch = Float(sin(Double(pitch)))
        let cosYaw = Float(cos(Double(yaw)))
        let sinYaw = Float(sin(Double(yaw)))

        return SIMD3<Float>(
            distance * cosPitch * sinYaw,
            distance * sinPitch,
            distance * cosPitch * cosYaw
        )
    }
}
```

### 5) `Math`：新增 `simd_float4x4` 工具（lookAt + perspective）

```swift
// File: GameEngine_Ver_1/Math/SimdMath.swift
// Function: lookAtRH(eye:center:up:) / perspectiveRH_ZO(fovYRadians:aspect:nearZ:farZ:)
// Purpose: 为 orbit camera 与 3D 投影提供最小矩阵工具（Metal: Z in [0,1]）
extension simd_float4x4 {
    static func lookAtRH(eye: SIMD3<Float>, center: SIMD3<Float>, up: SIMD3<Float>) -> simd_float4x4 {
        let f = simd_normalize(center - eye)
        let s = simd_normalize(simd_cross(f, up))
        let u = simd_cross(s, f)

        let col0 = SIMD4<Float>(s.x, s.y, s.z, 0)
        let col1 = SIMD4<Float>(u.x, u.y, u.z, 0)
        let col2 = SIMD4<Float>(-f.x, -f.y, -f.z, 0)
        let col3 = SIMD4<Float>(-simd_dot(s, eye), -simd_dot(u, eye), simd_dot(f, eye), 1)
        return simd_float4x4(columns: (col0, col1, col2, col3))
    }

    static func perspectiveRH_ZO(fovYRadians: Float, aspect: Float, nearZ: Float, farZ: Float) -> simd_float4x4 {
        let yScale = 1 / tan(fovYRadians * 0.5)
        let xScale = yScale / aspect
        let zScale = farZ / (nearZ - farZ)
        let wzScale = (farZ * nearZ) / (nearZ - farZ)

        let col0 = SIMD4<Float>(xScale, 0, 0, 0)
        let col1 = SIMD4<Float>(0, yScale, 0, 0)
        let col2 = SIMD4<Float>(0, 0, zScale, -1)
        let col3 = SIMD4<Float>(0, 0, wzScale, 0)
        return simd_float4x4(columns: (col0, col1, col2, col3))
    }
}
```

### 6) `Input`：新增 `zoomDelta`（pinch/magnify）并贯通到 `InputIngressPort`

#### Before：无 zoom 概念

```swift
// File: GameEngine_Ver_1/Input/InputSystem.swift
// Type: InputSystem.InputSnapshot / InputIngressPort
// Purpose: 只有 pointerDelta/scroll/touches；无法表达 pinch/magnify 的“缩放”
struct InputSnapshot: Equatable {
    var pointerDeltaPx: CGPoint = .zero
    var scrollDelta: CGPoint = .zero
    var pressedMouseButtons: Set<MouseButton> = []
    var pressedKeys: Set<KeyCode> = []
    var touches: [TouchPoint] = []
}

protocol InputIngressPort: AnyObject {
    func onPointerDeltaLogical(_ d: CGPoint)
    func onScrollLogical(_ d: CGPoint)
    func onMouseButton(_ b: InputSystem.MouseButton, isDown: Bool)
    func onKey(_ k: InputSystem.KeyCode, isDown: Bool)
    func onTouch(id: Int, locationLogical: CGPoint, phase: InputSystem.TouchPhase)
}
```

#### After：`zoomDelta` + `onZoomDelta(_:)`（统一语义：正值为 zoom in）

```swift
// File: GameEngine_Ver_1/Input/InputSystem.swift
// Type: InputSystem.InputSnapshot / InputIngressPort / InputIngress
// Purpose: iOS pinch / macOS magnify -> zoomDelta；每帧 drainSnapshot 后清零（delta 语义）
struct InputSnapshot: Equatable {
    var pointerDeltaPx: CGPoint = .zero
    var scrollDelta: CGPoint = .zero
    /// Positive means "zoom in" (pinch out / magnify).
    var zoomDelta: CGFloat = 0
    var pressedMouseButtons: Set<MouseButton> = []
    var pressedKeys: Set<KeyCode> = []
    var touches: [TouchPoint] = []
}

protocol InputIngressPort: AnyObject {
    func onPointerDeltaLogical(_ d: CGPoint)
    func onScrollLogical(_ d: CGPoint)
    func onZoomDelta(_ d: CGFloat)
    func onMouseButton(_ b: InputSystem.MouseButton, isDown: Bool)
    func onKey(_ k: InputSystem.KeyCode, isDown: Bool)
    func onTouch(id: Int, locationLogical: CGPoint, phase: InputSystem.TouchPhase)
}

final class InputIngress: InputIngressPort {
    func onZoomDelta(_ d: CGFloat) {
        store.recordZoomDelta(d)
        events.publish(InputSystem.InputDirty())
    }
}
```

### 7) `iOS`：用 `UIPinchGestureRecognizer` 采集双指缩放，并转发到 `onZoomDelta`

#### Before：只转发 touches（无 pinch/magnify）

```swift
// File: GameEngine_Ver_1/Platforms/iOS/iOSContentView.swift
// Function: init(frame:device:)
// Purpose: 仅开启多点触控；没有 pinch 手势入口
override init(frame: CGRect, device: MTLDevice?) {
    super.init(frame: frame, device: device)
    isMultipleTouchEnabled = true
}
```

#### After：新增 pinch 手势；以“增量 delta”形式上报

```swift
// File: GameEngine_Ver_1/Platforms/iOS/iOSContentView.swift
// Function: init(frame:device:) / handlePinch(_:)
// Purpose: 双指捏合缩放 -> zoomDelta（增量）；保持平台层只做采集/转发
override init(frame: CGRect, device: MTLDevice?) {
    super.init(frame: frame, device: device)
    isMultipleTouchEnabled = true

    let pinch = UIPinchGestureRecognizer(target: self, action: #selector(handlePinch(_:)))
    addGestureRecognizer(pinch)
}

@objc private func handlePinch(_ gr: UIPinchGestureRecognizer) {
    guard let ingress else { return }
    guard gr.state == .changed else {
        if gr.state == .ended || gr.state == .cancelled || gr.state == .failed {
            gr.scale = 1
        }
        return
    }

    let delta = gr.scale - 1
    if delta != 0 { ingress.onZoomDelta(delta) }
    gr.scale = 1
}
```

### 8) `iOS`：开启 `MTKView` 深度缓冲（立方体遮挡关系）

#### Before：未设置 depth

```swift
// File: GameEngine_Ver_1/Platforms/iOS/iOSViewController.swift
// Function: mtkView init closure
// Purpose: 之前 Renderer 只有清屏；未显式配置 depthStencilPixelFormat
private let mtkView: iOSMTKContentView = {
    let v = iOSMTKContentView(frame: .zero, device: MTLCreateSystemDefaultDevice())
    v.isUserInteractionEnabled = true
    v.clearColor = .init(red: 0.95, green: 0.96, blue: 0.98, alpha: 1.0)
    v.backgroundColor = .white
    v.isPaused = false
    v.enableSetNeedsDisplay = false
    return v
}()
```

#### After：`depthStencilPixelFormat = .depth32Float` + `clearDepth = 1.0`

```swift
// File: GameEngine_Ver_1/Platforms/iOS/iOSViewController.swift
// Function: mtkView init closure
// Purpose: 3D 渲染需要深度缓冲；否则立方体面之间遮挡关系不正确
private let mtkView: iOSMTKContentView = {
    let v = iOSMTKContentView(frame: .zero, device: MTLCreateSystemDefaultDevice())
    v.isUserInteractionEnabled = true
    v.clearColor = .init(red: 0.95, green: 0.96, blue: 0.98, alpha: 1.0)
    v.backgroundColor = .white
    v.depthStencilPixelFormat = .depth32Float
    v.clearDepth = 1.0
    v.isPaused = false
    v.enableSetNeedsDisplay = false
    return v
}()
```

### 9) `macOS`：触摸板缩放（magnify）-> zoom；并开启深度缓冲

#### Before：无 magnify；未设置 depth

```swift
// File: GameEngine_Ver_1/Platforms/macOS/macOSViewController.swift
// Function: scrollWheel(with:)
// Purpose: 只有 scrollWheel；无 magnify 入口
override func scrollWheel(with event: NSEvent) {
    ingress?.onScrollLogical(.init(x: event.scrollingDeltaX, y: event.scrollingDeltaY))
}
```

#### After：新增 `magnify(with:)`，并配置 `depthStencilPixelFormat`

```swift
// File: GameEngine_Ver_1/Platforms/macOS/macOSViewController.swift
// Function: magnify(with:) / mtkView init closure
// Purpose: 触摸板双指缩放 -> zoomDelta；并开启深度缓冲用于立方体遮挡
override func magnify(with event: NSEvent) {
    ingress?.onZoomDelta(event.magnification)
}

private let mtkView: macOSMTKContentView = {
    let v = macOSMTKContentView(frame: .init(x: 0, y: 0, width: 960, height: 540),
                                device: MTLCreateSystemDefaultDevice())
    v.clearColor = .init(red: 0.95, green: 0.96, blue: 0.98, alpha: 1.0)
    v.depthStencilPixelFormat = .depth32Float
    v.clearDepth = 1.0
    v.isPaused = false
    v.enableSetNeedsDisplay = false
    return v
}()
```

## 构建注意（新增 `.metal` 文件）

本次新增 `CubeShaders.metal`，若出现类似报错：

```bash
# File: (build note)
# Purpose: metal compiler 缺失时的典型错误提示
error: cannot execute tool 'metal' due to missing Metal Toolchain; use: xcodebuild -downloadComponent MetalToolchain
```

可用如下系统命令安装组件（仅记录命令，不自动执行）：

```bash
# File: (build note)
# Command: xcodebuild -downloadComponent MetalToolchain
xcodebuild -downloadComponent MetalToolchain
```

