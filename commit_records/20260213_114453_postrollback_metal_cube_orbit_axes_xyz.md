20260213_114453_postrollback_metal_cube_orbit_axes_xyz

## 基线（回退点）

- **基线 commit**: `716e6eafc8ad01ddb87dc9f072454f4126777eb5`（`20260212_115333_ios_touch_log_and_clearColor`）
- **目标**: 在回退后的工程上，真正渲染一个立方体；实现“屏幕坐标系两轴驱动”的 orbit camera；并在场景中绘制 XYZ 轴且标注 X/Y/Z；立方体每一面使用纯色填充。

## 变更清单（相对基线）

```text
# git status -sb（当前工作区）
## main
 M GameEngine_Ver_1/Input/InputSystem.swift
 M GameEngine_Ver_1/Rendering/Renderer.swift
 M GameEngine_Ver_1/Runtime/EngineRuntime.swift
?? GameEngine_Ver_1/Rendering/Shaders.metal
?? GameEngine_Ver_1/Runtime/CubeDemoScene.swift
?? GameEngine_Ver_1/SimdMath.swift

# git diff --stat
GameEngine_Ver_1/Input/InputSystem.swift     |   9 +-
GameEngine_Ver_1/Rendering/Renderer.swift    | 291 ++++++++++++++++++++++++++-
GameEngine_Ver_1/Runtime/EngineRuntime.swift |  10 +-
3 files changed, 306 insertions(+), 4 deletions(-)
```

## `GameEngine_Ver_1/Rendering/Renderer.swift`

### 修改前（基线）

```swift
// Path: GameEngine_Ver_1/Rendering/Renderer.swift
// Function: Renderer.drawFrame()
// Purpose: 仅设置 viewport + present；没有任何 draw call，因此“只能看到清屏色/背景色”。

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

### 修改后（当前）

要点：
- **新增 Metal 渲染管线**：默认 shader library（`Shaders.metal`），`MTLRenderPipelineState` + `MTLDepthStencilState`
- **新增立方体网格**：24 顶点 + 36 索引，确保每一面可使用纯色（无渐变插值）
- **新增 debug 线段绘制**：XYZ 三轴 + billboard 的 X/Y/Z 字母标注（无需字体/贴图）
- **drawFrame 签名改造**：由 runtime/scene 提供 `viewMatrix` / `modelMatrix`

```swift
// Path: GameEngine_Ver_1/Rendering/Renderer.swift
// Function: Renderer.drawFrame(viewMatrix:modelMatrix:)
// Purpose:
// - Pass 1: triangles 绘制纯色立方体（带深度测试）
// - Pass 2: lines 绘制 XYZ 轴及 X/Y/Z 标注（同一 MVP / 同一 shader）

func drawFrame(viewMatrix: simd_float4x4, modelMatrix: simd_float4x4) {
    // ... 省略 encoder 创建 ...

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

    for vp in layout.viewports {
        // ... setViewport ...

        let proj = simd_float4x4.perspectiveRH_ZO(/* fovy/aspect/near/far */)
        var uniforms = Uniforms(mvp: proj * viewModel)
        enc.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)

        // 1) Solid-color cube (triangles)
        enc.setVertexBuffer(cubeVertexBuffer, offset: 0, index: 0)
        enc.drawIndexedPrimitives(type: .triangle, indexCount: cubeIndexCount, indexType: .uint16,
                                  indexBuffer: cubeIndexBuffer, indexBufferOffset: 0)

        // 2) XYZ axes + labels (lines)
        axisLineVertices.withUnsafeBufferPointer { buf in
            guard let base = buf.baseAddress, buf.count > 0 else { return }
            enc.setVertexBytes(base, length: buf.count * MemoryLayout<VertexPC>.stride, index: 0)
            enc.drawPrimitives(type: .line, vertexStart: 0, vertexCount: buf.count)
        }
    }

    // ... endEncoding + present + commit ...
}
```

```swift
// Path: GameEngine_Ver_1/Rendering/Renderer.swift
// Function: Renderer.makeCubeMesh(device:)
// Purpose: 用 24 顶点（每面 4 顶点）保证每个面纯色；索引 36（12 个三角形）。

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

    func addFace(_ v0: SIMD3<Float>, _ v1: SIMD3<Float>, _ v2: SIMD3<Float>, _ v3: SIMD3<Float>, color: SIMD3<Float>) {
        let base = UInt16(vertices.count)
        vertices.append(VertexPC(position: v0, color: color))
        vertices.append(VertexPC(position: v1, color: color))
        vertices.append(VertexPC(position: v2, color: color))
        vertices.append(VertexPC(position: v3, color: color))
        indices.append(contentsOf: [base, base + 1, base + 2, base, base + 2, base + 3])
    }

    // +X / -X / +Y / -Y / +Z / -Z 六个面（CCW 外侧朝向）
    // ... 省略 addFace(...) 调用 ...

    // ... create vb/ib ...
    return (vb, ib, indices.count)
}
```

```swift
// Path: GameEngine_Ver_1/Rendering/Renderer.swift
// Function: Renderer.makeAxesAndLabelsLineVertices(cameraRightModel:cameraUpModel:)
// Purpose:
// - 绘制 RGB 三轴线段
// - 在轴末端用“面向相机的线段”画出 X/Y/Z 字母（billboard），避免引入字体系统。

private static func makeAxesAndLabelsLineVertices(cameraRightModel: SIMD3<Float>,
                                                  cameraUpModel: SIMD3<Float>) -> [VertexPC] {
    let origin = SIMD3<Float>(0, 0, 0)
    let axisLen: Float = 1.2

    // Axes: X(red), Y(green), Z(blue)
    addLine(origin, SIMD3<Float>(axisLen, 0, 0), SIMD3<Float>(1, 0, 0))
    addLine(origin, SIMD3<Float>(0, axisLen, 0), SIMD3<Float>(0, 1, 0))
    addLine(origin, SIMD3<Float>(0, 0, axisLen), SIMD3<Float>(0, 0, 1))

    // Labels: use cameraRight/cameraUp in model space for billboard plane
    // - X: two crossing diagonals
    // - Y: V + stem
    // - Z: top + diagonal + bottom
    // ... 省略字母线段细节 ...
}
```

## `GameEngine_Ver_1/Rendering/Shaders.metal`（新增）

基线无 `.metal` 源文件；当前新增最小 shader（位置 + 颜色），用于 triangles 与 lines 共用。

```metal
// Path: GameEngine_Ver_1/Rendering/Shaders.metal
// Function: vertex_main / fragment_main
// Purpose: 将 position/color 变换到裁剪空间并输出颜色；统一用于 cube + axes/labels。

#include <metal_stdlib>
using namespace metal;

struct VertexIn {
    float3 position [[attribute(0)]];
    float3 color    [[attribute(1)]];
};

struct Uniforms {
    float4x4 mvp;
};

struct VertexOut {
    float4 position [[position]];
    float3 color;
};

vertex VertexOut vertex_main(VertexIn in [[stage_in]],
                             constant Uniforms& u [[buffer(1)]])
{
    VertexOut out;
    out.position = u.mvp * float4(in.position, 1.0);
    out.color = in.color;
    return out;
}

fragment float4 fragment_main(VertexOut in [[stage_in]])
{
    return float4(in.color, 1.0);
}
```

## `GameEngine_Ver_1/Runtime/EngineRuntime.swift`

### 修改前（基线）

```swift
// Path: GameEngine_Ver_1/Runtime/EngineRuntime.swift
// Function: EngineRuntime.tickRenderFrame()
// Purpose: 只 drain event + flush command + Renderer.drawFrame()（无场景、无相机矩阵）。

func tickRenderFrame() {
    events.drain()
    presentation.flushControlCommands()
    renderer.drawFrame()
}
```

### 修改后（当前）

```swift
// Path: GameEngine_Ver_1/Runtime/EngineRuntime.swift
// Function: EngineRuntime.init(...)
// Purpose: 开启 depth buffer（否则 depthAttachment 为空，3D 会出现遮挡错误）。

mtkView.depthStencilPixelFormat = .depth32Float
mtkView.clearDepth = 1.0
```

```swift
// Path: GameEngine_Ver_1/Runtime/EngineRuntime.swift
// Function: EngineRuntime.tickRenderFrame()
// Purpose: 每帧更新 demoScene（orbit camera），把 view/model 矩阵传给 Renderer 进行绘制。

func tickRenderFrame() {
    events.drain()
    presentation.flushControlCommands()
    demoScene.update(input: input.current)
    renderer.drawFrame(viewMatrix: demoScene.frameState.viewMatrix,
                       modelMatrix: demoScene.frameState.modelMatrix)
}
```

## `GameEngine_Ver_1/Runtime/CubeDemoScene.swift`（新增）

基线时 `Runtime/` 目录只有 `EngineLoop.swift` 与 `EngineRuntime.swift`；当前新增 `CubeDemoScene` 用于：
- 维护 orbit camera 状态（四元数 + pitch clamp + distance）
- 将输入（触摸/鼠标拖拽、滚动）转换为屏幕空间 orbit 行为
- 输出 `viewMatrix` / `modelMatrix` 给渲染器

```swift
// Path: GameEngine_Ver_1/Runtime/CubeDemoScene.swift
// Function: CubeDemoScene.update(input:)
// Purpose:
// - consume-once: 通过 InputSnapshot.serial 避免同一帧输入 delta 被重复消费
// - drag: 水平绕屏幕 Y（camera local up）旋转；垂直绕屏幕 X（camera local right）旋转
// - zoom: 通过 scrollDelta.y 调整 distance（目前用于 macOS 滚轮/触控板）

func update(input: InputSystem.InputSnapshot) {
    guard input.serial != lastConsumedInputSerial else { return }
    lastConsumedInputSerial = input.serial

    if input.scrollDelta.y != 0 {
        distance -= Float(input.scrollDelta.y) * zoomSpeedUnitsPerScrollPx
        distance = max(minDistance, min(maxDistance, distance))
    }

    var rotateDeltaPx = CGPoint.zero
    if !input.touches.isEmpty {
        rotateDeltaPx = consumeSingleTouchRotateDeltaPx(from: input.touches)
    }
    if input.pressedMouseButtons.contains(.left) {
        rotateDeltaPx.x += input.pointerDeltaPx.x
        rotateDeltaPx.y += input.pointerDeltaPx.y
    }
    if rotateDeltaPx != .zero {
        applyScreenSpaceOrbitDrag(dxPx: Float(rotateDeltaPx.x), dyPx: Float(rotateDeltaPx.y))
    }
    updateViewMatrix()
}
```

```swift
// Path: GameEngine_Ver_1/Runtime/CubeDemoScene.swift
// Function: CubeDemoScene.applyScreenSpaceOrbitDrag(dxPx:dyPx:)
// Purpose: 实现“屏幕坐标系两轴驱动”的 orbit（不固定绕世界 Y）。

private func applyScreenSpaceOrbitDrag(dxPx: Float, dyPx: Float) {
    let yawRad = dxPx * rotationSpeedRadPerPx
    let pitchDeltaRad = -dyPx * rotationSpeedRadPerPx // y down-positive; drag up -> pitch up

    // Yaw around camera-local +Y (screen up)
    q = simd_normalize(q * simd_quatf(angle: yawRad, axis: SIMD3<Float>(0, 1, 0)))

    // Pitch around camera-local +X (screen right), with clamp
    let newPitch = max(-pitchLimit, min(pitchLimit, pitch + pitchDeltaRad))
    let dp = newPitch - pitch
    pitch = newPitch
    if dp != 0 {
        q = simd_normalize(q * simd_quatf(angle: dp, axis: SIMD3<Float>(1, 0, 0)))
    }
}
```

## `GameEngine_Ver_1/Input/InputSystem.swift`

### 修改前（基线）

问题背景：`InputAccumulatorStore.drainSnapshot()` 会把 `pointerDeltaPx` 清零；但在 “engine tick 与 render tick 组织方式变化/多处消费” 时，缺少“消费一次”的标识，容易出现同一份 delta 被重复使用的风险。

```swift
// Path: GameEngine_Ver_1/Input/InputSystem.swift
// Type: InputSystem.InputSnapshot
// Purpose: 基线没有 serial 字段。

struct InputSnapshot: Equatable {
    var pointerDeltaPx: CGPoint = .zero
    var scrollDelta: CGPoint = .zero
    var pressedMouseButtons: Set<MouseButton> = []
    var pressedKeys: Set<KeyCode> = []
    var touches: [TouchPoint] = []
}

// Function: InputSystem.init(store:events:)
events.subscribe(InputDirty.self) { [weak self] _ in
    guard let self else { return }
    self.current = self.store.drainSnapshot()
}
```

### 修改后（当前）

```swift
// Path: GameEngine_Ver_1/Input/InputSystem.swift
// Type: InputSystem.InputSnapshot
// Purpose: 增加 serial，用于“每次 drain 的快照编号”。

struct InputSnapshot: Equatable {
    /// Monotonic serial that changes whenever a new snapshot is drained.
    /// Use this to consume pointer/touch deltas exactly once.
    var serial: UInt64 = 0
    // ...
}

// Function: InputSystem.init(store:events:)
// Purpose: drainSnapshot 后递增 serialCounter 并写入 snap.serial。
events.subscribe(InputDirty.self) { [weak self] _ in
    guard let self else { return }
    var snap = self.store.drainSnapshot()
    self.serialCounter &+= 1
    snap.serial = self.serialCounter
    self.current = snap
}
```

## `GameEngine_Ver_1/SimdMath.swift`（新增）

基线没有项目内的 `lookAtRH/perspective` 实现；当前新增用于相机/投影：

```swift
// Path: GameEngine_Ver_1/SimdMath.swift
// Function: simd_float4x4.lookAtRH / perspectiveRH_ZO
// Purpose:
// - lookAtRH: RH 视图矩阵（view space 前方为 -Z）
// - perspectiveRH_ZO: RH 投影矩阵（depth range 为 [0,1]，匹配 Metal）

extension simd_float4x4 {
    static func lookAtRH(eye: SIMD3<Float>, center: SIMD3<Float>, up: SIMD3<Float>) -> simd_float4x4 {
        let f = simd_normalize(center - eye)
        let s = simd_normalize(simd_cross(f, up))
        let u = simd_cross(s, f)

        // Column-major (simd_float4x4 stores columns).
        let col0 = SIMD4<Float>(s.x, s.y, s.z, 0)
        let col1 = SIMD4<Float>(u.x, u.y, u.z, 0)
        let col2 = SIMD4<Float>(-f.x, -f.y, -f.z, 0)
        let col3 = SIMD4<Float>(-simd_dot(s, eye), -simd_dot(u, eye), simd_dot(f, eye), 1)
        return simd_float4x4(col0, col1, col2, col3)
    }

    static func perspectiveRH_ZO(fovyRadians: Float, aspect: Float, nearZ: Float, farZ: Float) -> simd_float4x4 {
        let yScale = 1 / tan(fovyRadians * 0.5)
        let xScale = yScale / aspect
        let zScale = farZ / (nearZ - farZ)
        let wzScale = (nearZ * farZ) / (nearZ - farZ)
        // ... columns ...
        return simd_float4x4(col0, col1, col2, col3)
    }
}
```

## 备注 / 使用注意

- **关于 `.metal` 文件加入 target**：`Renderer.makePipeline()` 使用 `device.makeDefaultLibrary()`，要求 `Shaders.metal` 被编进目标；若运行时报 “missing .metal sources / 找不到 vertex_main”，需在 Xcode 的 Target Membership 勾选 `Shaders.metal`。
- **坐标与拖拽方向**：工程里指针/触摸输入采用常见 UI 约定（x 向右、y 向下），因此 orbit 的 pitch 使用 `-dy` 以保证“手指上拖 = 抬头”。

