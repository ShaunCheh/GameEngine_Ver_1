20260224_140252_imgui_like_menu_overlay_coretext_unicode_fix_build_errors

## Summary

- **Goal**: 在现有 Metal 渲染层上实现一个“ImGui 风格”的 immediate-mode 菜单层，按 **ESC** 切换显示/隐藏；菜单打开时 **UI 捕获输入**（禁用控制），但 **仿真继续运行**；并支持 **中文/Unicode** 菜单文本。
- **Result**:
  - 新增 UI 数据结构（`RenderUIDrawList`）+ CoreText 动态字形 atlas（`r8Unorm`）+ UI overlay 渲染 pass（alpha blending）。
  - `EngineRuntime.tickRenderFrame()` 增加 **ESC=keyCode 53** 的 edge toggle、输入过滤、指针捕获释放/恢复、并把 UI drawList 透传到 `Renderer`。
- **Build fixes**: 实施过程中修复了几处编译/警告问题（`CTFont` downcast 警告、`CGContext` API 差异、init 期间闭包捕获 `self`）。

## Change

### 1) 新增 Renderer-facing UI payload（`RenderUIFrame` / `RenderUIDrawList`）

- **Files**:
  - `GameEngine_Ver_1/Rendering/RenderUI.swift`（新增）
  - `GameEngine_Ver_1/Rendering/RenderFrame.swift`（修改）

#### Before

- `RenderFrame` 只携带 3D 相机/灯光/mesh/debugLines，没有 UI overlay 字段：

```text
struct RenderFrame {
  var camera: RenderCamera
  var lighting: RenderLightingRig
  var items: [RenderItem]
  var debugLineBatches: [RenderLineBatch]
}
```

#### After

- 新增 UI 顶点/索引/命令列表（坐标约定：**window px，左上原点，y 向下**）：

```1:63:GameEngine_Ver_1/Rendering/RenderUI.swift
import CoreGraphics
import Metal
import simd

/// Renderer-facing UI primitives (ImGui-like immediate UI).
///
/// Coordinate conventions:
/// - `posPx`: window pixel space, origin at top-left, y down-positive.
/// - `uv`: normalized atlas coordinates in [0,1], origin at top-left (Metal convention).
/// - Colors are linear floats in [0,1].
struct RenderUIVertex: Equatable {
    var posPx: SIMD2<Float>
    var uv: SIMD2<Float>
    var color: SIMD4<Float>
    // ...
}

struct RenderUIDrawCmd: Equatable {
    var indexOffset: Int
    var indexCount: Int
    var scissorRectPxTopLeft: CGRect?
    // ...
}

struct RenderUIDrawList: Equatable {
    var vertices: [RenderUIVertex]
    var indices: [UInt32]
    var cmds: [RenderUIDrawCmd]
    // ...
}

struct RenderUIFrame {
    var drawList: RenderUIDrawList
    var atlasTexture: MTLTexture
}
```

- `RenderFrame` 增加可选 `ui` 字段，用于 Renderer 在 3D 之后追加 overlay pass：

```7:28:GameEngine_Ver_1/Rendering/RenderFrame.swift
struct RenderFrame {
    var camera: RenderCamera
    var lighting: RenderLightingRig
    var items: [RenderItem]
    /// Optional debug-draw line batches (WORLD space).
    var debugLineBatches: [RenderLineBatch]
    /// Optional UI overlay (window pixel space).
    var ui: RenderUIFrame?
    // ...
}
```

### 2) 新增 UI Shaders（像素坐标 -> NDC + atlas alpha）

- **File**: `GameEngine_Ver_1/Rendering/Shaders.metal`
- **Functions**: `vertex_ui(...)`, `fragment_ui(...)`

#### After

```189:228:GameEngine_Ver_1/Rendering/Shaders.metal
// MARK: - UI overlay (Immediate-mode)
// ...
vertex VertexOutUI vertex_ui(VertexInUI in [[stage_in]],
                             constant UIUniforms& u [[buffer(1)]])
{
    // Input is window pixel space, origin at top-left, y down.
    const float2 ndc = float2(
        (in.posPx.x / max(u.viewportSizePx.x, 1.0)) * 2.0 - 1.0,
        1.0 - (in.posPx.y / max(u.viewportSizePx.y, 1.0)) * 2.0
    );
    // ...
}

fragment float4 fragment_ui(VertexOutUI in [[stage_in]],
                            texture2d<float> atlas [[texture(0)]],
                            sampler s [[sampler(0)]])
{
    const float a = atlas.sample(s, in.uv).r;
    return float4(in.color.rgb, in.color.a * a);
}
```

### 3) Renderer：增加 UI pipeline（alpha blending）+ overlay pass

- **File**: `GameEngine_Ver_1/Rendering/Renderer.swift`
- **Core changes**:
  - 新增 `pipelineUI` + `samplerUI`
  - 新增 UI 顶点/索引 ring buffer（避免每 draw call 覆盖）
  - 在 `drawFrame(...)` 的 `enc.endEncoding()` 前增加一次全窗口 UI overlay 渲染

#### After（pipeline + ring buffer）

```110:279:GameEngine_Ver_1/Rendering/Renderer.swift
private struct UIUniforms {
    var viewportSizePx: SIMD2<Float>
}

private let pipelineUI: MTLRenderPipelineState
private let samplerUI: MTLSamplerState

// Dynamic UI streaming (triangle vertices + indices).
private var dynamicUIVertexBuffers: [MTLBuffer?] = [nil, nil, nil] // 3-frame ring
private var dynamicUIIndexBuffers: [MTLBuffer?] = [nil, nil, nil]  // 3-frame ring
private var dynamicUIVertexWriteHeadBytes: Int = 0
private var dynamicUIIndexWriteHeadBytes: Int = 0

// ...
self.pipelineUI = Self.makePipelineUI(/* ... */ label: "Pipeline.UI.Overlay")
// ...
```

#### After（上传 UI vertices/indices）

```355:417:GameEngine_Ver_1/Rendering/Renderer.swift
private func bindDynamicUIVertices(_ vertices: [RenderUIVertex],
                                   encoder enc: MTLRenderCommandEncoder,
                                   at index: Int) -> Int {
    // Upload vertices into shared MTLBuffer ring, bind at vertex index 0.
    // ...
}

private func bindDynamicUIIndices(_ indices: [UInt32]) -> (buffer: MTLBuffer, offset: Int, count: Int)? {
    // Upload indices into shared MTLBuffer ring.
    // ...
}
```

#### After（UI overlay pass）

```852:884:GameEngine_Ver_1/Rendering/Renderer.swift
// 4) UI overlay (optional): drawn once in full-window pixel space.
if let ui, !ui.drawList.isEmpty {
    let W = layout.windowPixelSize.width
    let H = layout.windowPixelSize.height
    if W > 1, H > 1 {
        enc.setViewport(MTLViewport(originX: 0, originY: 0, width: Double(W), height: Double(H), znear: 0, zfar: 1))
        enc.setRenderPipelineState(pipelineUI)
        enc.setDepthStencilState(depthStateOverlayLines)
        enc.setCullMode(.none)
        var u = UIUniforms(viewportSizePx: SIMD2<Float>(Float(W), Float(H)))
        enc.setVertexBytes(&u, length: MemoryLayout<UIUniforms>.stride, index: 1)

        _ = bindDynamicUIVertices(ui.drawList.vertices, encoder: enc, at: 0)
        if let idx = bindDynamicUIIndices(ui.drawList.indices) {
            enc.setFragmentTexture(ui.atlasTexture, index: 0)
            enc.setFragmentSamplerState(samplerUI, index: 0)
            for cmd in ui.drawList.cmds {
                let indexOffsetBytes = idx.offset + cmd.indexOffset * MemoryLayout<UInt32>.stride
                enc.drawIndexedPrimitives(type: .triangle, indexCount: cmd.indexCount, indexType: .uint32,
                                          indexBuffer: idx.buffer, indexBufferOffset: indexOffsetBytes)
            }
        }
    }
}
```

### 4) Runtime：ESC 切换菜单 + 输入过滤（UI capture）+ 指针捕获策略

- **File**: `GameEngine_Ver_1/Runtime/EngineRuntime.swift`
- **Function**: `tickRenderFrame()`

#### Before

- 每帧直接把 `input.current` 喂给 scene；指针捕获仅由 `demoScene.wantsPointerLockedToCenter` 决定；RenderFrame 不含 UI：

```text
input.commitFrame()
let mainViewportRectPx = viewports.layout.viewports.first?.rectPxTopLeft ?? .zero
demoScene.update(input: input.current, viewportRectPxTopLeft: mainViewportRectPx)

let captureMode = demoScene.wantsPointerLockedToCenter ? .lockedCenter : .free
presentation.enqueuePointerCapture(captureMode)
presentation.flushControlCommands()

let frame = RenderFrame(camera: demoScene.renderCamera,
                        lighting: demoScene.renderLighting,
                        items: demoScene.renderItems,
                        debugLineBatches: demoScene.renderDebugLineBatches)
renderer.drawFrame(frame: frame)
```

#### After

- **ESC=53** edge toggle `isMenuVisible`
- 菜单打开时：构建 UI drawList（含中文），并**过滤输入**（清空 pressedKeys/鼠标/滚轮/手势等）后再喂给 scene
- 指针捕获：菜单打开时强制 `.free`（光标可见、不锁定中心）

```105:185:GameEngine_Ver_1/Runtime/EngineRuntime.swift
func tickRenderFrame() {
    // ...
#if os(macOS)
    // Toggle menu (ESC): keyCode 53 on typical macOS hardware.
    let escKeyCode = 53
    if rawInput.pressedKeys.contains(escKeyCode), !prevPressedKeys.contains(escKeyCode) {
        isMenuVisible.toggle()
        demoScene.onMenuVisibilityChanged(isVisible: isMenuVisible, rawPressedKeys: rawInput.pressedKeys)
    }
    prevPressedKeys = rawInput.pressedKeys
#endif

    // UI build + drawList -> RenderUIFrame
    // ...

    // If menu is visible, UI captures input (simulation still runs, controls are disabled).
    var sceneInput = rawInput
    if isMenuVisible {
        sceneInput.pointerDeltaPx = .zero
        sceneInput.scrollDelta = .zero
        sceneInput.magnificationDelta = 0
        sceneInput.rotationDeltaRad = 0
        sceneInput.pressedMouseButtons = []
        sceneInput.pressedKeys = []
        sceneInput.touches = []
        sceneInput.hasPointerPositionPx = false
    }
    demoScene.update(input: sceneInput, viewportRectPxTopLeft: mainViewportRectPx)

    // Pointer capture: free when menu is visible.
    let captureMode: PresentationSystem.PointerCaptureMode =
        (isMenuVisible || !demoScene.wantsPointerLockedToCenter) ? .free : .lockedCenter
    // ...
}
```

### 5) Scene：菜单内容 + 关闭菜单时同步 edge 历史（避免误触发）

- **File**: `GameEngine_Ver_1/Runtime/Nier2BScene.swift`
- **Functions**:
  - `buildMenu(ui:)`：把菜单 checkbox 直接写回 `world.renderables[characterEntity]`
  - `onMenuVisibilityChanged(...)`：菜单关闭时同步 `prevPressedKeys`（避免按住键关菜单后被当作 edge 触发 toggle）

```1313:1342:GameEngine_Ver_1/Runtime/Nier2BScene.swift
func buildMenu(ui: ImmediateUI) {
    if var r = world.renderables[characterEntity] {
        var axes = r.debugDrawAxes
        if ui.checkbox("显示坐标轴 (Axes)", value: &axes) {
            r.debugDrawAxes = axes
            world.renderables[characterEntity] = r
        }
        var skel = r.debugDrawSkeleton
        if ui.checkbox("显示骨架 (Skeleton)", value: &skel) {
            r.debugDrawSkeleton = skel
            world.renderables[characterEntity] = r
        }
    }
}

func onMenuVisibilityChanged(isVisible: Bool, rawPressedKeys: Set<InputSystem.KeyCode>) {
#if os(macOS)
    if !isVisible { prevPressedKeys = rawPressedKeys }
#endif
    if !isVisible {
        ThirdPersonControllerSystem.syncPrevPressedKeys(world: &world, entity: characterEntity, pressedKeys: rawPressedKeys)
    }
}
```

### 6) Unicode 文本：CoreText 动态字形 atlas（`r8Unorm`）

- **File**: `GameEngine_Ver_1/Rendering/CoreTextFontAtlas.swift`（新增）
- **Functions**:
  - `init(...)`：创建 `r8Unorm` atlas texture + 灰度 `CGContext`，并预留 1x1 white texel 作为矩形填充的“纯色 UV”
  - `appendText(...)`：用 CoreText shaping（`CTLine/CTRun`）得到 glyph + positions，并输出 UI quads
  - `ensureGlyph(...)`：缺字形则 rasterize 到 atlas 并上传子区域
  - `makeAtlasContext(...)`：把 CGContext 坐标系转成 **左上原点 / y 向下**，匹配 UI 坐标

```122:194:GameEngine_Ver_1/Rendering/CoreTextFontAtlas.swift
func appendText(
    _ text: String,
    topLeftPx: CGPoint,
    color: SIMD4<Float>,
    vertices: inout [RenderUIVertex],
    indices: inout [UInt32]
) {
    // Shape via CoreText (handles Unicode + fallback fonts).
    // Baseline in y-down UI coordinates.
    // Convert bounds (CoreText y-up) -> UI quad (y-down), append 2 triangles per glyph.
    // ...
}
```

## Build fixes（编译/警告修复）

### A) `CTFont` conditional downcast 警告（always succeed）

- **Symptom**: `Conditional downcast to CoreFoundation type 'CTFont' will always succeed`

#### Before（触发警告）

```text
let runFont = (attrs[kCTFontAttributeName] as? CTFont) ?? baseFont
```

#### After（判空 + 强转 + fallback）

```144:154:GameEngine_Ver_1/Rendering/CoreTextFontAtlas.swift
let attrs = CTRunGetAttributes(run) as NSDictionary
// Note: For CoreFoundation types like `CTFont`, `as? CTFont` triggers a Swift warning:
// "Conditional downcast to CoreFoundation type 'CTFont' will always succeed".
// Use a nil-check + forced cast instead, and keep a safe fallback.
let runFont: CTFont = {
    guard let v = attrs[kCTFontAttributeName] else { return baseFont }
    return v as! CTFont
}()
```

### B) `CGContext` API 差异：`setInterpolationQuality` 不存在

- **Symptom**: `Value of type 'CGContext' has no member 'setInterpolationQuality'`

#### Before（编译失败）

```text
ctx.setInterpolationQuality(.high)
```

#### After（使用属性）

```372:379:GameEngine_Ver_1/Rendering/CoreTextFontAtlas.swift
ctx.setShouldAntialias(true)
ctx.setAllowsAntialiasing(true)
ctx.interpolationQuality = .high
```

### C) init 期间闭包捕获 `self`（成员未初始化完成）

- **Symptom**: `'self' captured by a closure before all members were initialized`

#### Before（编译失败）

```text
bytes.withUnsafeBytes { raw in
  self.texture_.replace(... bytesPerRow: self.atlasWidthPx)
}
```

#### After（提取局部变量，闭包不捕获 self）

```68:81:GameEngine_Ver_1/Rendering/CoreTextFontAtlas.swift
bytes[0] = 255
let tex = texture_
let bytesPerRow = self.atlasWidthPx
bytes.withUnsafeBytes { raw in
    guard let base = raw.baseAddress else { return }
    tex.replace(
        region: MTLRegionMake2D(0, 0, 1, 1),
        mipmapLevel: 0,
        withBytes: base,
        bytesPerRow: bytesPerRow
    )
}
```

## Notes

- 当前版本 UI drawCmd 的 `scissorRectPxTopLeft` 还未在 `Renderer` 里映射为 `setScissorRect`（v1 先满足菜单功能闭环）。
- 菜单打开时，scene 输入被清空，但 **UI 仍使用 rawInput**（保证鼠标/触摸仍可点按钮）。 

