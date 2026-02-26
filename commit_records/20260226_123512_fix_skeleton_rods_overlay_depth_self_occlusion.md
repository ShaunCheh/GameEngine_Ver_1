20260226_123512_fix_skeleton_rods_overlay_depth_self_occlusion

## 时间戳（来自系统 `date` 命令）

```bash
# File: commit_records/20260226_123512_fix_skeleton_rods_overlay_depth_self_occlusion.md
# Command: date +%Y%m%d_%H%M%S
20260226_123512
```

## 背景 / 问题

在骨架调试绘制开启 `rods3D`（三角形圆柱骨棒）后，画面会出现**局部发黑/黑块**。

### 根因（修改前）

骨棒三角形在 `debugSkeletonDepthMode == .overlay` 时复用了 `depthStateOverlayLines`：

- `compare = .always`（永远通过深度测试）
- `writeEnabled = false`（不写入 depth）

这套深度状态对“线段 overlay”合适，但对“实体三角形”会导致**骨棒内部没有自遮挡**：同一根圆柱的背面/内侧三角形可能覆盖正面，再叠加 Lambert 背光（`max(dot(N,L),0)`）就会变黑。

## 目标

保持“**穿模可见**”（骨棒不被角色网格遮挡）的同时，让骨棒具备正确的 **3D 自遮挡**（前后关系稳定，不再出现黑块覆盖）。

## 实现方案（修改后）

对 `rods3D + overlay` 的情况，引入一个**独立的 overlay solids pass**：

- **颜色**：在 `drawable.texture` 上 `load` 主场景（MSAA resolve 后的结果），再叠加骨棒（不破坏主场景抗锯齿）。
- **深度**：使用单独的 **1x depth texture**，每帧在该 pass 开始时 **clear depth=1.0**。
- **深度写入**：骨棒用 `lessEqual + depthWrite=true` 绘制，确保骨棒内部/骨棒之间自遮挡正确。
- **UI**：若启用该 pass，则把 UI 放在 pass2 里最后绘制，确保 UI 永远在最上层。

## 变更范围

- `GameEngine_Ver_1/Rendering/Renderer.swift`

## 修改前 / 修改后（关键代码）

### 1) `rods3D` 在 pass1 的绘制逻辑：从“overlay lines 深度”切换为“overlay solids pass”

#### 修改前：`rods3D` 在 overlay 下仍用 `depthStateOverlayLines`（无自遮挡）

```swift
// File: GameEngine_Ver_1/Rendering/Renderer.swift
// Function: Renderer.drawFrame(...)->drawRectPass(...)->per-item skeleton debug
// 功能（修改前）：rods3D 在 overlay 模式下复用 depthStateOverlayLines（always pass + no depth write），导致骨棒三角形无法自遮挡。
let skelDepthState = (item.debugSkeletonDepthMode == .overlay) ? depthStateOverlayLines : depthStateLines

case .rods3D(let radiusModel, let sides, let capped):
    // ... 生成圆柱三角形 rodVertices ...
    enc.setRenderPipelineState(pipelineLit)
    enc.setDepthStencilState(skelDepthState)
    // ... 写入 MeshUniformsLit ...
    enc.setCullMode(.none)
    enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: vc)
    enc.setCullMode(.back)
```

#### 修改后：overlay rods 在 pass1 跳过，交给 pass2（清 depth + 写 depth）

```swift
// File: GameEngine_Ver_1/Rendering/Renderer.swift
// Function: Renderer.drawFrame(...)->drawRectPass(...)->per-item skeleton debug
// 功能（修改后）：overlay rods 在 pass1 不画（避免无深度写入导致的黑块），改在 pass2 用独立 depth buffer 绘制实现自遮挡。
case .rods3D(let radiusModel, let sides, let capped):
    // Overlay rods are drawn in a dedicated pass with a cleared depth buffer so they
    // remain visible through the mesh yet self-occlude correctly.
    if item.debugSkeletonDepthMode == .overlay, useOverlaySolidsPass {
        break
    }

    // 非 overlay（depthTest）仍可在 pass1 画，但要用“可写 depth”的状态保证自遮挡
    enc.setRenderPipelineState(pipelineLit)
    let rodDepthState = (item.debugSkeletonDepthMode == .depthTest) ? depthStateOverlaySolids : depthStateOverlayLines
    enc.setDepthStencilState(rodDepthState)
    // ...
```

### 2) `drawFrame`：检测 overlay rods 并启用 overlay solids pass（分两次 encoder）

#### 修改前：只有一个 encoder，UI 也固定在 pass1 末尾绘制

```swift
// File: GameEngine_Ver_1/Rendering/Renderer.swift
// Function: Renderer.drawFrame(...)
// 功能（修改前）：单 pass；UI 固定在 enc 末尾绘制；三角形骨棒在 overlay 下缺少自遮挡。
// ...
// 4) UI overlay (optional)
enc.setRenderPipelineState(pipelineUI)
enc.setDepthStencilState(depthStateOverlayLines)
// ...
enc.endEncoding()
cmd.present(drawable)
cmd.commit()
```

#### 修改后：pass1（主场景 MSAA）+ pass2（overlay solids 1x depth + UI）

```swift
// File: GameEngine_Ver_1/Rendering/Renderer.swift
// Function: Renderer.drawFrame(...)
// 功能（修改后）：若存在 overlay rods，则启用 pass2：color=load drawable，depth=clear 独立 1x depth，骨棒写 depth 自遮挡正确；UI 放到 pass2 最后画。
let wantsOverlaySkeletonRods: Bool = {
    func hasOverlayRods(_ items: [RenderItem]) -> Bool {
        for it in items {
            guard it.debugDrawSkeleton, it.debugSkeletonDepthMode == .overlay else { continue }
            if case .rods3D(_, _, _) = it.debugSkeletonStyle { return true }
        }
        return false
    }
    if hasOverlayRods(items) { return true }
    for p in extraPasses {
        if hasOverlayRods(p.items) { return true }
    }
    return false
}()

let overlayDepthTex1x: MTLTexture? = wantsOverlaySkeletonRods
    ? getOrCreateOverlayDepthTexture1x(width: Int(rtW), height: Int(rtH), pixelFormat: v.depthStencilPixelFormat)
    : nil
let useOverlaySolidsPass: Bool = (overlayDepthTex1x != nil)

// pass1：若 useOverlaySolidsPass 则 UI 不在这里画（留给 pass2）
if !useOverlaySolidsPass, let ui, !ui.drawList.isEmpty {
    enc.setRenderPipelineState(pipelineUI)
    // ...
}
enc.endEncoding()

// pass2：overlay solids（可写 depth）+ UI
if useOverlaySolidsPass, let depth1x = overlayDepthTex1x {
    let rpd2 = MTLRenderPassDescriptor()
    rpd2.colorAttachments[0].texture = drawable.texture
    rpd2.colorAttachments[0].loadAction = .load
    rpd2.colorAttachments[0].storeAction = .store
    rpd2.depthAttachment.texture = depth1x
    rpd2.depthAttachment.loadAction = .clear
    rpd2.depthAttachment.clearDepth = 1.0

    if let enc2 = cmd.makeRenderCommandEncoder(descriptor: rpd2) {
        // 仅绘制 overlay rods（并写 depth，实现自遮挡）
        enc2.setRenderPipelineState(pipelineLit1x)
        enc2.setDepthStencilState(depthStateOverlaySolids)
        // ...

        // UI 放在最后绘制，确保永远顶层
        enc2.setRenderPipelineState(pipelineUI1x)
        enc2.setDepthStencilState(depthStateOverlayLines)
        // ...
        enc2.endEncoding()
    }
}

cmd.present(drawable)
cmd.commit()
```

### 3) 新增：overlay depth texture（1x）缓存/重建

```swift
// File: GameEngine_Ver_1/Rendering/Renderer.swift
// Function: getOrCreateOverlayDepthTexture1x(width:height:pixelFormat:)
// 功能：为 overlay solids pass 提供独立 1x depth buffer；尺寸变化时重建；每帧在 pass2 里清到 1.0。
private func getOrCreateOverlayDepthTexture1x(width: Int, height: Int, pixelFormat: MTLPixelFormat) -> MTLTexture? {
    guard width > 1, height > 1 else { return nil }
    guard pixelFormat != .invalid else { return nil }
    // ...
}
```

### 4) 新增：1x pipeline（解决 pass2 直接画到 drawable 的 sampleCount 不一致问题）

`MTKView` 主 pass 通常启用 MSAA（sampleCount=2/4），而 pass2 直接画到 `drawable.texture` 必须是 **sampleCount=1**。\n因此扩展 `makePipeline/makePipelineUI` 支持显式 `sampleCount`，并新增 `pipelineLit1x / pipelineUI1x`。

```swift
// File: GameEngine_Ver_1/Rendering/Renderer.swift
// Function: makePipeline(..., sampleCount:)
// 功能：允许覆盖 view.sampleCount，用于 pass2 的 1x pipeline。
private static func makePipeline(
    device: MTLDevice,
    view: MTKView,
    vertexFnName: String,
    fragmentFnName: String,
    vertexDescriptor: MTLVertexDescriptor,
    label: String,
    sampleCount: Int? = nil
) -> MTLRenderPipelineState {
    // desc.sampleCount = sampleCount ?? view.sampleCount
    // ...
}
```

## 结果

- `rods3D + overlay`：仍然“穿模可见”（因为 pass2 depth 清空，不会被 mesh depth 挡住），同时骨棒**内部/之间自遮挡正确**，黑块覆盖问题应消失。
- UI 始终保持在最上层（在启用 pass2 时，UI 移至 pass2 最后绘制）。

