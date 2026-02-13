20260213_170000_nier2b_stl_scene_default

## 目标

- 新增一个 **`Nier2BScene`**，用于渲染工程里的 `nier_2b.stl`。
- 新场景的 **相机交互与立方体场景（`CubeDemoScene`）完全一致**（drag yaw/pitch、双指捏合 zoom、双指旋转 roll，含 iOS/macOS 符号处理）。
- 将新场景设为 **默认场景**。

## 修改文件清单

- 新增：`GameEngine_Ver_1/Runtime/Nier2BScene.swift`
- 修改：`GameEngine_Ver_1/Runtime/EngineRuntime.swift`
- 修改：`GameEngine_Ver_1/Rendering/Renderer.swift`

> 资源：`GameEngine_Ver_1/nier_2b.stl`（已存在于工程中；渲染器会从 bundle 读取该资源）

---

## 1) 新增场景：`Nier2BScene`（相机交互与 `CubeDemoScene` 一致）

### 修改前

无（文件不存在）。

### 修改后

```swift
// Path: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Type: Nier2BScene
// Purpose:
// - 渲染 `nier_2b.stl` 的专用场景
// - 相机交互逻辑与 `CubeDemoScene` 保持一模一样（参数、符号、消费顺序完全一致）

final class Nier2BScene {
    private let camera = OrbitCamera(target: SIMD3<Float>(0, 0, 0), distance: 3.0)
    private let lens = PerspectiveLens()

    func update(input: InputSystem.InputSnapshot) {
        // 1) Zoom (pinch / magnify)
        // 2) Rotation (drag): yaw/pitch（touch vs mouse pitchSign 与 CubeDemoScene 一致）
        // 3) Roll (Z axis): two-finger rotate gesture / trackpad rotate（与 CubeDemoScene 一致）
    }

    var renderCamera: RenderCamera {
        RenderCamera(viewMatrix: frameState.viewMatrix, lens: lens)
    }
}
```

---

## 2) 设为默认场景：`EngineRuntime` 使用 `Nier2BScene`

### 修改前（默认 `CubeDemoScene`，Renderer 默认加载 cube.obj）

```swift
// Path: GameEngine_Ver_1/Runtime/EngineRuntime.swift
// Type: EngineRuntime
// Purpose (before): 默认 demo scene 为 CubeDemoScene；Renderer 初始化不指定 mesh 资源。

private let demoScene = CubeDemoScene()

// ...
self.renderer = Renderer(mtkView: mtkView, viewports: viewports)
```

### 修改后（默认 `Nier2BScene`，Renderer 默认加载 nier_2b.stl）

```swift
// Path: GameEngine_Ver_1/Runtime/EngineRuntime.swift
// Type: EngineRuntime
// Purpose (after): 默认 demo scene 为 Nier2BScene；Renderer 初始化指定 .stl(name:"nier_2b")。

private let demoScene = Nier2BScene()

// ...
self.renderer = Renderer(mtkView: mtkView,
                         viewports: viewports,
                         meshResource: .stl(name: "nier_2b"))
```

---

## 3) `Renderer`：支持加载并绘制 STL（并升级索引为 UInt32）

### 3.1 增加 meshResource 选择（OBJ / STL）

#### 修改前（固定加载 cube.obj，失败则 fallback 立方体）

```swift
// Path: GameEngine_Ver_1/Rendering/Renderer.swift
// Type: Renderer
// Function: init(mtkView:viewports:)
// Purpose (before): Mesh 固定走 OBJ("cube")；初始化签名不支持切换 mesh 资源。

init(mtkView: MTKView, viewports: ViewportSystem) {
    let mesh = Self.makeObjMesh(device: device, resourceName: "cube", resourceExtension: "obj")
        ?? Self.makeCubeMesh(device: device)
    // ...
}
```

#### 修改后（新增 RenderMeshResource + init 参数）

```swift
// Path: GameEngine_Ver_1/Rendering/Renderer.swift
// Types: RenderMeshResource
// Function: Renderer.init(mtkView:viewports:meshResource:)
// Purpose (after):
// - 允许选择 .stl(name:) 或 .obj(name:)
// - 仍保留旧行为：默认 meshResource = .obj(name:"cube")

enum RenderMeshResource: Equatable {
    case obj(name: String)
    case stl(name: String)
}

init(mtkView: MTKView, viewports: ViewportSystem, meshResource: RenderMeshResource = .obj(name: "cube")) {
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
    // ...
}
```

### 3.2 draw call：索引类型从 UInt16 -> UInt32（支持更大 STL）

#### 修改前

```swift
// Path: GameEngine_Ver_1/Rendering/Renderer.swift
// Function: Renderer.drawFrame(camera:modelMatrix:)
// Purpose (before): indexType 使用 .uint16（最多 65535 index/vertex 规模）。

enc.drawIndexedPrimitives(
    type: .triangle,
    indexCount: meshIndexCount,
    indexType: .uint16,
    indexBuffer: meshIndexBuffer,
    indexBufferOffset: 0
)
```

#### 修改后

```swift
// Path: GameEngine_Ver_1/Rendering/Renderer.swift
// Function: Renderer.drawFrame(camera:modelMatrix:)
// Purpose (after): indexType 改为 .uint32，配合 STL/OBJ 的更大网格规模。

enc.drawIndexedPrimitives(
    type: .triangle,
    indexCount: meshIndexCount,
    indexType: .uint32,
    indexBuffer: meshIndexBuffer,
    indexBufferOffset: 0
)
```

### 3.3 新增：二进制 STL 读取与解析

#### 修改前

无（不支持 STL）。

#### 修改后

```swift
// Path: GameEngine_Ver_1/Rendering/Renderer.swift
// Function: Renderer.makeStlMesh(device:resourceName:resourceExtension:)
// Purpose:
// - 从 Bundle 读取 `*.stl`（先根目录，再尝试 subdirectory:"GameEngine_Ver_1"）
// - 解析为 triangles（每个三角形 3 顶点、3 indices）

private static func makeStlMesh(
    device: MTLDevice,
    resourceName: String,
    resourceExtension: String
) -> (vertexBuffer: MTLBuffer, indexBuffer: MTLBuffer, indexCount: Int)? {
    let url = Bundle.main.url(forResource: resourceName, withExtension: resourceExtension)
        ?? Bundle.main.url(forResource: resourceName, withExtension: resourceExtension, subdirectory: "GameEngine_Ver_1")
    // ... Data(contentsOf:) + parseBinaryStlToFaceColoredMesh ...
}
```

```swift
// Path: GameEngine_Ver_1/Rendering/Renderer.swift
// Function: Renderer.parseBinaryStlToFaceColoredMesh(data:normalizeToMaxExtent:)
// Purpose:
// - 解析 binary STL：80B header + UInt32 triCount + N * 50B triangles
// - 颜色：用 normal 的 abs 分量做伪彩色（便于可视化）
// - 归一化：居中并按包围盒最大边缩放到 targetMaxExtent（避免默认相机看不到模型）

private static func parseBinaryStlToFaceColoredMesh(
    data: Data,
    normalizeToMaxExtent targetMaxExtent: Float
) -> (vertices: [VertexPC], indices: [UInt32])? {
    // ... parse triangles ...
}
```

---

## 备注

- **资源是否进 Bundle**：`Renderer.makeStlMesh` 依赖 `Bundle.main.url(forResource: "nier_2b", withExtension: "stl")`。\n
  若运行时打印 “[Renderer] STL resource not found in bundle...”，请检查 `nier_2b.stl` 的 Target Membership / Copy Bundle Resources 是否已包含。\n
- **STL 格式**：当前解析器按 **binary STL** 实现；若未来遇到 ASCII STL，需要另加 ASCII 解析分支。\n

