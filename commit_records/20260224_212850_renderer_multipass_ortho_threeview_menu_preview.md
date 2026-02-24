20260224_212850_renderer_multipass_ortho_threeview_menu_preview

## Summary

- **Goal**:
  - 为“全屏菜单里的 3D 预览栏目（例如模型三视图）”提供底层能力：**同一帧渲染多个 3D 子区域，每个子区域可用不同 camera**。
  - 支持严格三视图：引入 **正交投影**（Orthographic）。
  - 在现有 Debug 菜单里落地一个示例页面：`预览 / Preview -> 模型三视图 / 3-View`。
- **Result**:
  - `RenderFrame` 新增 `RenderPass` / `extraPasses`：表达多相机子矩形渲染。
  - `RenderCamera` lens 从单一 `PerspectiveLens` 升级为 `CameraLens`（perspective/orthographic），新增 `OrthographicLens` 与 `simd_float4x4.orthographicRH_ZO(...)`。
  - `Renderer` 支持 `extraPasses` 并修复多 pass 光照 uniforms 覆盖问题：用 **per-frame ring + per-pass offset** 方式上传 lighting。
  - `EngineRuntime` 在进入三视图页面时：不渲染主场景 items，仅渲染 3 个正交预览 pass + 左侧菜单 UI。

## Motivation

全屏菜单如果需要一个栏目显示 3D（例如模型三视图/预览窗），就不能只靠 UI overlay（当前 UI 只支持字体 atlas 贴图）。更合理的方式是：**在同一帧里额外编码几个 3D 渲染 pass**，再继续走 UI overlay 叠加按钮/文字。

## Change

### 1) Math：新增正交投影矩阵（RH + ZO）

- **File**: `GameEngine_Ver_1/SimdMath.swift`
- **Function**: `simd_float4x4.orthographicRH_ZO(...)`

#### Before

```swift
// File: GameEngine_Ver_1/SimdMath.swift  Function: simd_float4x4.perspectiveRH_ZO(...)
// Before: 只有透视投影（Perspective），无法做严格三视图（无透视缩小）。
static func perspectiveRH_ZO(fovyRadians: Float, aspect: Float, nearZ: Float, farZ: Float) -> simd_float4x4
```

#### After

```swift
// File: GameEngine_Ver_1/SimdMath.swift  Function: simd_float4x4.orthographicRH_ZO(...)
// After: 新增正交投影（Right-handed + depth [0,1]），供 OrthographicLens 使用。
static func orthographicRH_ZO(
    left: Float, right: Float,
    bottom: Float, top: Float,
    nearZ: Float, farZ: Float
) -> simd_float4x4
```

### 2) Camera：RenderCamera 支持透视/正交两种 lens

- **File**: `GameEngine_Ver_1/Camera/PerspectiveLens.swift`
- **Types**: `CameraLens`, `RenderCamera`
- **New File**: `GameEngine_Ver_1/Camera/OrthographicLens.swift`

#### Before（单一 PerspectiveLens）

```swift
// File: GameEngine_Ver_1/Camera/PerspectiveLens.swift  Type: RenderCamera
// Before: RenderCamera 只支持 PerspectiveLens。
struct RenderCamera: Equatable {
    var viewMatrix: simd_float4x4
    var lens: PerspectiveLens
}
```

#### After（CameraLens + OrthographicLens）

```swift
// File: GameEngine_Ver_1/Camera/PerspectiveLens.swift  Types: CameraLens, RenderCamera
// After: lens 升级为 enum（perspective/orthographic），并保留 init(viewMatrix:lens: PerspectiveLens) 兼容原 scene 调用。
enum CameraLens: Equatable {
    case perspective(PerspectiveLens)
    case orthographic(OrthographicLens)
}

struct RenderCamera: Equatable {
    var viewMatrix: simd_float4x4
    var lens: CameraLens
}
```

```swift
// File: GameEngine_Ver_1/Camera/OrthographicLens.swift  Type: OrthographicLens
// 功能：严格三视图所需的正交镜头，halfHeightWorld 定义视景体高度（宽度随 aspect 推导）。
struct OrthographicLens: Equatable {
    var halfHeightWorld: Float
    var nearZ: Float
    var farZ: Float
    func projectionMatrix(aspect: Float) -> simd_float4x4
}
```

### 3) RenderFrame：新增 RenderPass / extraPasses 表达“同帧多相机子区域渲染”

- **File**: `GameEngine_Ver_1/Rendering/RenderFrame.swift`
- **Types**: `RenderPass`, `RenderFrame`

#### Before

```swift
// File: GameEngine_Ver_1/Rendering/RenderFrame.swift  Type: RenderFrame
// Before: 只有一个 camera + items（无法表达菜单内三视图这种“多 camera + 多 rect”）。
struct RenderFrame {
    var camera: RenderCamera
    var lighting: RenderLightingRig
    var items: [RenderItem]
    var debugLineBatches: [RenderLineBatch]
    var ui: RenderUIFrame?
}
```

#### After

```swift
// File: GameEngine_Ver_1/Rendering/RenderFrame.swift  Types: RenderPass, RenderFrame
// After: extraPasses 允许在主视图渲染后追加若干子矩形 3D pass（每个 pass 自带 camera/light/items）。
struct RenderPass {
    var rectPxTopLeft: CGRect
    var camera: RenderCamera
    var lighting: RenderLightingRig
    var items: [RenderItem]
    var debugLineBatches: [RenderLineBatch]
}

struct RenderFrame {
    var camera: RenderCamera
    var lighting: RenderLightingRig
    var items: [RenderItem]
    var debugLineBatches: [RenderLineBatch]
    var extraPasses: [RenderPass]
    var ui: RenderUIFrame?
}
```

### 4) LightingSystem：支持写入 buffer 的偏移（为多 pass 做准备）

- **File**: `GameEngine_Ver_1/Rendering/LightingSystem.swift`
- **Function**: `LightingSystem.writeGPUUniforms(...)`

#### Before（只能写到 offset=0）

```swift
// File: GameEngine_Ver_1/Rendering/LightingSystem.swift  Function: writeGPUUniforms(...)
// Before: 只支持写入整块 buffer（默认 offset=0）。
static func writeGPUUniforms(
    rig: RenderLightingRig,
    viewMatrix: simd_float4x4,
    into buffer: MTLBuffer
)
```

#### After（新增 byteOffset）

```swift
// File: GameEngine_Ver_1/Rendering/LightingSystem.swift  Function: writeGPUUniforms(...)
// After: 支持写入到 buffer 的任意 byteOffset，用于 per-pass 上传（避免覆盖）。
static func writeGPUUniforms(
    rig: RenderLightingRig,
    viewMatrix: simd_float4x4,
    into buffer: MTLBuffer,
    byteOffset: Int = 0
)
```

### 5) Renderer：支持 extraPasses，并修复“多 pass lighting 覆盖”

- **File**: `GameEngine_Ver_1/Rendering/Renderer.swift`
- **Function**: `Renderer.drawFrame(...)`

#### Before（单 camera + 单 lightingUniformsBuffer）

```swift
// File: GameEngine_Ver_1/Rendering/Renderer.swift  Function: drawFrame(camera:lighting:items:...)
// Before: lightingUniformsBuffer 只有一份；如果未来要多 pass 且每 pass 不同 camera，会发生覆盖风险。
private let lightingUniformsBuffer: MTLBuffer

let needsLighting = items.contains(where: { $0.shading == .litLambert })
if needsLighting {
    LightingSystem.writeGPUUniforms(rig: lighting, viewMatrix: camera.viewMatrix, into: lightingUniformsBuffer)
}

// lit draw
enc.setFragmentBuffer(lightingUniformsBuffer, offset: 0, index: 2)
```

#### After（per-frame ring + per-pass offset；主 viewports 后追加 extraPasses）

```swift
// File: GameEngine_Ver_1/Rendering/Renderer.swift  Function: drawFrame(camera:lighting:items:debugLineBatches:extraPasses:ui:)
// After:
// - 新增 extraPasses 参数；
// - 将“画一个 rect 的 3D pass”抽为 drawRectPass(...)；
// - lighting uniforms 改为动态 ring buffer + per-pass offset（避免覆盖）。

private var dynamicLightingUniformBuffers: [MTLBuffer?] = [nil, nil, nil]
private var dynamicLightingWriteHeadBytes: Int = 0

private func bindDynamicLightingUniforms(
    rig: RenderLightingRig,
    viewMatrix: simd_float4x4,
    encoder enc: MTLRenderCommandEncoder,
    at index: Int
)

func drawRectPass(rectPxTopLeft r: CGRect, camera passCamera: RenderCamera, lighting passLighting: RenderLightingRig, items passItems: [RenderItem], debugLineBatches passDebugLineBatches: [RenderLineBatch]) {
    if passItems.contains(where: { $0.shading == .litLambert }) {
        bindDynamicLightingUniforms(rig: passLighting, viewMatrix: passCamera.viewMatrix, encoder: enc, at: 2)
    }
    // ... draw meshes/lines ...
}

for vp in layout.viewports {
    drawRectPass(rectPxTopLeft: vp.rectPxTopLeft, camera: camera, lighting: lighting, items: items, debugLineBatches: debugLineBatches)
}

for pass in extraPasses {
    drawRectPass(rectPxTopLeft: pass.rectPxTopLeft, camera: pass.camera, lighting: pass.lighting, items: pass.items, debugLineBatches: pass.debugLineBatches)
}
```

### 6) Debug 菜单落地：新增“预览 / Preview -> 模型三视图 / 3-View”

- **File**: `GameEngine_Ver_1/Runtime/Nier2BScene.swift`
- **Function**: `Nier2BScene.debugMenuSections()`

#### After（新增 section/page + 预览 focus）

```swift
// File: GameEngine_Ver_1/Runtime/Nier2BScene.swift  Function: debugMenuSections()
// After: 新增 preview section，进入 page 后用于触发 EngineRuntime 的三视图渲染模式。
DebugMenuSection(id: "nier2b.preview", title: "预览 / Preview", order: 200, nodes: { ... })

// File: GameEngine_Ver_1/Runtime/Nier2BScene.swift  Property: menuPreviewFocusWorld
// 功能：提供菜单 3D 预览相机的注视点（WORLD space）。
var menuPreviewFocusWorld: SIMD3<Float> { objectPosition }
```

### 7) EngineRuntime：三视图页面时不渲染主场景，仅渲染 3 个正交预览 pass

- **File**: `GameEngine_Ver_1/Runtime/EngineRuntime.swift`
- **Function**: `EngineRuntime.tickRenderFrame()`

#### Before（菜单可见也会照常渲染主 3D 场景；菜单面板固定居中+dim 背景）

```swift
// File: GameEngine_Ver_1/Runtime/EngineRuntime.swift  Function: tickRenderFrame()
// Before: 菜单只影响输入捕获；渲染始终使用 demoScene.renderItems（菜单只是叠加在上面）。
let frame = RenderFrame(
    camera: demoScene.renderCamera,
    lighting: demoScene.renderLighting,
    items: demoScene.renderItems,
    debugLineBatches: demoScene.renderDebugLineBatches,
    ui: uiFrame
)
renderer.drawFrame(frame: frame)
```

#### After（三视图页面：主 items 清空；构建 3 个正交 RenderPass）

```swift
// File: GameEngine_Ver_1/Runtime/EngineRuntime.swift  Function: tickRenderFrame()
// After:
// - 通过 debugMenuState.path 判断是否进入三视图页面；
// - 三视图页面时：不渲染主场景 items，仅渲染 extraPasses（三个正交视图）。

let isPreviewThreeViewForFrame: Bool = {
    guard menuVisibleBeforeUI else { return false }
    let p = debugMenuState.path
    return p.count >= 2 && p[0] == "nier2b.preview" && p[1] == "nier2b.preview.threeView"
}()

if isPreviewThreeViewForFrame, previewRectsForFrame.count == 3 {
    mainItems = []
    mainDebugLines = []

    let focus = demoScene.menuPreviewFocusWorld
    let ortho = OrthographicLens(halfHeightWorld: 1.25, nearZ: 0.1, farZ: 50.0)

    // Front / Side / Top orthographic cameras (lookAtRH)
    let camFront = RenderCamera(viewMatrix: simd_float4x4.lookAtRH(eye: focus + SIMD3<Float>(0, 6, 0), center: focus, up: SIMD3<Float>(0, 0, 1)),
                                lens: ortho)
    let camSide  = RenderCamera(viewMatrix: simd_float4x4.lookAtRH(eye: focus + SIMD3<Float>(6, 0, 0), center: focus, up: SIMD3<Float>(0, 0, 1)),
                                lens: ortho)
    let camTop   = RenderCamera(viewMatrix: simd_float4x4.lookAtRH(eye: focus + SIMD3<Float>(0, 0, 6), center: focus, up: SIMD3<Float>(0, 1, 0)),
                                lens: ortho)

    extraPasses = [
        RenderPass(rectPxTopLeft: previewRectsForFrame[0], camera: camFront, lighting: demoScene.renderLighting, items: demoScene.renderItems),
        RenderPass(rectPxTopLeft: previewRectsForFrame[1], camera: camSide,  lighting: demoScene.renderLighting, items: demoScene.renderItems),
        RenderPass(rectPxTopLeft: previewRectsForFrame[2], camera: camTop,   lighting: demoScene.renderLighting, items: demoScene.renderItems),
    ]
}

let frame = RenderFrame(camera: demoScene.renderCamera,
                        lighting: demoScene.renderLighting,
                        items: mainItems,
                        debugLineBatches: mainDebugLines,
                        extraPasses: extraPasses,
                        ui: uiFrame)
renderer.drawFrame(frame: frame)
```

#### 菜单 UI 布局差异（Preview 页不 dim 背景、左侧面板 + 右侧三视图区域）

```swift
// File: GameEngine_Ver_1/Runtime/EngineRuntime.swift  Function: tickRenderFrame()
// After: 在三视图页面时不调用 ui.dimBackground()，依赖 MTKView.clearColor 提供实心背景色；
//       菜单 panel 固定在左侧，右侧计算出 3 个预览 rect。
if isPreviewThreeViewForFrame {
    // no ui.dimBackground()
    // panel = left side
    // previewRectsForFrame = 3 stacked rects on right side
} else {
    ui.dimBackground()
    // centered panel
}
```

## How To Use

1) 打开菜单（ESC 或左上角“菜单”）。
2) 进入：`预览 / Preview`。
3) 再进入：`模型三视图 / 3-View`。
4) 右侧出现 3 个正交视图（前/侧/俯视），左侧仍可操作菜单项。

## Notes / Limitations

- 三视图目前复用 `demoScene.renderItems` 与 `demoScene.renderLighting`；后续如果需要“只渲染某个模型/隐藏网格/隐藏 debug lines”，可在 `EngineRuntime` 构建 `previewItems` 时做筛选。
- Preview 页的实心背景色当前来自平台侧 `MTKView.clearColor`（例如 `GameEngine_Ver_1/Platforms/macOS/macOSViewController.swift`），本次改动未调整该颜色。

## Verification

```bash
# Typecheck (当前环境无完整 Xcode，仅 CommandLineTools)
SDK_PATH=\"$(xcrun --sdk macosx --show-sdk-path)\" \\
  && swiftc -typecheck -sdk \"$SDK_PATH\" GameEngine_Ver_1/**/*.swift
```

