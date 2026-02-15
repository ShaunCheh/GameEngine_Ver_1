20260215_172638_scheme3_drawitems_meshcache_object_controls

## Summary

- **方案3落地**：由 **Scene 输出 draw list**（`[RenderItem]`），由 **Renderer 管理 MeshCache 并按 item 绘制**（支持 per-item `modelMatrix`/`shading`/可选 xyz 轴与标签）。
- **Runtime 接线**：`EngineRuntime.tickRenderFrame()` 改为传 `demoScene.renderItems` 给 `Renderer.drawFrame(...)`。
- **Nier2BScene 最小可操控对象**（macOS）：新增对象的 `position + orientation`，并支持 **右键拖拽旋转对象**、**Shift+右键拖拽平移对象**（不影响现有相机手势；iOS 仍仅操控相机）。
- **数学工具补齐**：在 `SimdMath.swift` 增加 `simd_float4x4.translation/rotation(quat)` 用于构建 `modelMatrix`。

## 1) Renderer：从“单 mesh 固定加载”到“MeshCache + DrawItems”

### Before（Renderer init 固定加载一个 mesh；drawFrame 只吃 modelMatrix）

```swift
// Path: GameEngine_Ver_1/Rendering/Renderer.swift
// Function: init(...) / drawFrame(...)
// Purpose (before):
// - Renderer 在 init 时，根据 meshResource 一次性加载 STL/OBJ 并创建 vertex/index buffer（单 mesh）。
// - drawFrame(camera:lighting:modelMatrix:) 只接收一个 modelMatrix，然后按 meshShadingMode 绘制这一个 mesh。
init(
    mtkView: MTKView,
    viewports: ViewportSystem,
    meshResource: RenderMeshResource = .obj(name: "cube"),
    meshShadingMode: MeshShadingMode = .unlitVertexColor
) {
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
}

func drawFrame(camera: RenderCamera, lighting: RenderLightingRig, modelMatrix: simd_float4x4) {
    let viewModel = camera.viewMatrix * modelMatrix
    // ... meshShadingMode 分支绘制（pipelineUnlit/pipelineLit） ...
}
```

### After（Scene 提供 items；Renderer 负责 MeshCache + per-item 绘制）

```swift
// Path: GameEngine_Ver_1/Rendering/Renderer.swift
// Types: RenderMeshResource / RenderItem / MeshGPU
// Purpose (after):
// - RenderMeshResource 改为 Hashable，用作 MeshCache key。
// - RenderItem：Scene 输出的“每帧渲染列表元素”（mesh + shading + modelMatrix + debugDrawAxes）。
enum RenderMeshResource: Hashable {
    case obj(name: String)
    case stl(name: String)
}

struct RenderItem: Equatable {
    var mesh: RenderMeshResource
    var shading: MeshShadingMode
    var modelMatrix: simd_float4x4
    var debugDrawAxes: Bool
}

private struct MeshGPU {
    let vertexBuffer: MTLBuffer
    let indexBuffer: MTLBuffer
    let indexCount: Int
}
```

```swift
// Path: GameEngine_Ver_1/Rendering/Renderer.swift
// Function: init(...) / getOrLoadMesh(...) / drawFrame(camera:lighting:items:)
// Purpose (after):
// - Renderer.init 只做 pipeline/depth/uniform buffer 初始化，并准备一个 fallback cube mesh。
// - meshCache：按 RenderMeshResource 懒加载 STL/OBJ 到 GPU buffer。
// - drawFrame(camera:lighting:items:)：逐 item 计算 viewModel/mvp，按 item.shading 选择 pipeline 并绘制。
private var meshCache: [RenderMeshResource: MeshGPU] = [:]
private let fallbackMesh: MeshGPU

init(mtkView: MTKView, viewports: ViewportSystem) {
    let fallback = Self.makeCubeMesh(device: device)
    self.fallbackMesh = MeshGPU(vertexBuffer: fallback.vertexBuffer,
                                indexBuffer: fallback.indexBuffer,
                                indexCount: fallback.indexCount)
    // ... pipelines + depth states ...
}

private func getOrLoadMesh(_ resource: RenderMeshResource) -> MeshGPU {
    if let cached = meshCache[resource] { return cached }
    let built: (vertexBuffer: MTLBuffer, indexBuffer: MTLBuffer, indexCount: Int)? = {
        switch resource {
        case .obj(let name): return Self.makeObjMesh(device: device, resourceName: name, resourceExtension: "obj")
        case .stl(let name): return Self.makeStlMesh(device: device, resourceName: name, resourceExtension: "stl")
        }
    }()
    let mesh = built.map { MeshGPU(vertexBuffer: $0.vertexBuffer, indexBuffer: $0.indexBuffer, indexCount: $0.indexCount) }
        ?? fallbackMesh
    meshCache[resource] = mesh
    return mesh
}

func drawFrame(camera: RenderCamera, lighting: RenderLightingRig, items: [RenderItem]) {
    // Lighting buffer：只要存在 litLambert item 就写一次（fragment buffer(2)）。
    let needsLighting = items.contains(where: { $0.shading == .litLambert })
    if needsLighting {
        LightingSystem.writeGPUUniforms(rig: lighting, viewMatrix: camera.viewMatrix, into: lightingUniformsBuffer)
    }

    // ... per viewport ...
    for item in items {
        let viewModel = camera.viewMatrix * item.modelMatrix
        let mvp = proj * viewModel
        let mesh = getOrLoadMesh(item.mesh)
        switch item.shading { /* unlit / lit */ }
        if item.debugDrawAxes { /* per-item xyz + billboard labels */ }
    }
}
```

## 2) EngineRuntime：改为传 renderItems（不再硬编码 meshResource）

### Before（Runtime 指定 `.stl(name:"nier_2b")` 给 Renderer）

```swift
// Path: GameEngine_Ver_1/Runtime/EngineRuntime.swift
// Function: init(...) / tickRenderFrame()
// Purpose (before):
// - meshResource + meshShadingMode 在 Renderer.init 固定；Scene 只提供 modelMatrix。
self.renderer = Renderer(
    mtkView: mtkView,
    viewports: viewports,
    meshResource: .stl(name: "nier_2b"),
    meshShadingMode: .litLambert
)

renderer.drawFrame(camera: demoScene.renderCamera,
                   lighting: demoScene.renderLighting,
                   modelMatrix: demoScene.frameState.modelMatrix)
```

### After（Runtime 只创建 Renderer；每帧传 Scene 的 items）

```swift
// Path: GameEngine_Ver_1/Runtime/EngineRuntime.swift
// Function: init(...) / tickRenderFrame()
// Purpose (after):
// - Renderer 不再拥有“当前场景 mesh”；改为 Scene 每帧输出 renderItems（draw list）。
self.renderer = Renderer(
    mtkView: mtkView,
    viewports: viewports
)

renderer.drawFrame(camera: demoScene.renderCamera,
                   lighting: demoScene.renderLighting,
                   items: demoScene.renderItems)
```

## 3) Nier2BScene：Scene 持有对象 transform，并输出 RenderItem

### Before（modelMatrix 恒为 identity；Scene 只操控相机）

```swift
// Path: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Function: updateViewMatrix()
// Purpose (before): Scene 仅输出 camera.viewMatrix；modelMatrix 固定为 identity（不可操控对象）。
private func updateViewMatrix() {
    frameState.viewMatrix = camera.viewMatrix
    frameState.modelMatrix = matrix_identity_float4x4
}
```

### After（新增 objectPosition/objectOrientation -> objectModelMatrix；Scene 输出 renderItems）

```swift
// Path: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Purpose (after): Scene 拥有“可操控对象”的最小状态，并把它映射成 RenderItem（Scheme 3）。
private var objectPosition = SIMD3<Float>(0, 0, 0)
private var objectOrientation = simd_quatf(angle: 0, axis: SIMD3<Float>(0, 1, 0))
private let objectMesh: RenderMeshResource = .stl(name: "nier_2b")
private let objectShading: MeshShadingMode = .litLambert

private var objectModelMatrix: simd_float4x4 {
    simd_float4x4.translation(objectPosition) * simd_float4x4.rotation(objectOrientation)
}

private func updateViewMatrix() {
    frameState.viewMatrix = camera.viewMatrix
    frameState.modelMatrix = objectModelMatrix
}

var renderItems: [RenderItem] {
    [
        RenderItem(mesh: objectMesh,
                   shading: objectShading,
                   modelMatrix: objectModelMatrix,
                   debugDrawAxes: true)
    ]
}
```

## 4) macOS：最小对象操控（右键旋转；Shift+右键平移）

```swift
// Path: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Function: update(input:viewportRectPxTopLeft:)
// Purpose:
// - 不改变原有相机交互（左键 orbit、scroll pan、pinch zoom、rotate roll）。
// - macOS only：右键拖拽操控对象 transform。
//   - right-drag：绕 camera.up / camera.right 旋转对象（direct manipulation）。
//   - Shift + right-drag：在相机平面内平移对象（grab-pan，锚点为对象深度）。
// Note:
// - pressedKeys 的 shift keyCode：56/60（L/R Shift），来自 macOS flagsChanged 事件路径。
#if os(macOS)
if input.pressedMouseButtons.contains(.right), input.pointerDeltaPx != .zero {
    let shiftDown = input.pressedKeys.contains(56) || input.pressedKeys.contains(60)
    if shiftDown {
        if let r = computeGrabPanDelta(prevPx: prevPx,
                                       currPx: currPx,
                                       viewportRectPxTopLeft: viewportRectPxTopLeft,
                                       anchorWorld: objectPosition) {
            // 对象需要“跟随鼠标”方向，因此取反号（相对相机 target 的 pan 方向）。
            objectPosition -= r.deltaWorld
        }
    } else {
        let yawRad = Float(input.pointerDeltaPx.x) * rotationSpeedRadPerPx
        let pitchRad = -Float(input.pointerDeltaPx.y) * rotationSpeedRadPerPx
        rotateObject(yawRadians: yawRad, pitchRadians: pitchRad)
    }
}
#endif
```

## 5) Grab-pan 复用：抽出 computeGrabPanDelta(anchorWorld)

```swift
// Path: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Function: computeGrabPanDelta(...) / applyGrabPan(...)
// Purpose (after):
// - 原先 applyGrabPan 内部固定使用 camera.target 的 zPlane。
// - 现在抽成 computeGrabPanDelta(anchorWorld:) 返回 deltaWorld：
//   - 相机 pan：anchorWorld = camera.target
//   - 对象平移：anchorWorld = objectPosition
// - 保持同一套“射线与 zPlane 求交”的算法，避免复制粘贴两份。
private func computeGrabPanDelta(
    prevPx: CGPoint,
    currPx: CGPoint,
    viewportRectPxTopLeft vp: CGRect,
    anchorWorld: SIMD3<Float>
) -> (deltaVS: SIMD3<Float>, deltaWorld: SIMD3<Float>, zPlaneVS: Float)? {
    // ... rayDirVS + zPlane from (view * anchorWorld) ...
    return (deltaVS, deltaWorld, zPlane)
}

private func applyGrabPan(prevPx: CGPoint, currPx: CGPoint, viewportRectPxTopLeft vp: CGRect) {
    guard let r = computeGrabPanDelta(prevPx: prevPx,
                                      currPx: currPx,
                                      viewportRectPxTopLeft: vp,
                                      anchorWorld: camera.target) else { return }
    camera.target += r.deltaWorld
}
```

## 6) CubeDemoScene：补齐 renderItems 以适配新 Renderer API

```swift
// Path: GameEngine_Ver_1/Runtime/CubeDemoScene.swift
// Purpose (after): 旧 cube 场景也提供 renderItems，便于随时切回调试且保证编译通过。
var renderItems: [RenderItem] {
    [
        RenderItem(mesh: .obj(name: "cube"),
                   shading: .unlitVertexColor,
                   modelMatrix: frameState.modelMatrix,
                   debugDrawAxes: true)
    ]
}
```

## 7) SimdMath：新增 translation / rotation(quat) 矩阵构建

```swift
// Path: GameEngine_Ver_1/SimdMath.swift
// Purpose (after):
// - 给 SceneObject/RenderItem 的 modelMatrix 构建提供基础工具（column-major）。
static func translation(_ t: SIMD3<Float>) -> simd_float4x4 { /* ... */ }
static func rotation(_ q: simd_quatf) -> simd_float4x4 { /* ... */ }
```

