20260213_175924_msaa_antialiasing_scheme1

## Summary

- **问题定位**：模型边缘锯齿严重的最常见原因是未启用抗锯齿；本工程此前 **`MTKView.sampleCount` 默认为 1**，且 pipeline descriptor **未设置 `sampleCount`**，因此完全没有 MSAA。
- **方案1实施**：启用 **MSAA**（macOS 默认 4x；iOS 默认 2x；并带 device capability fallback），并确保两套 pipeline（unlit/lit）都与 `MTKView.sampleCount` 匹配。

## 1) MTKView：设置 sampleCount（MSAA 开关）

### Before（未设置 sampleCount）

```swift
// Path: GameEngine_Ver_1/Runtime/EngineRuntime.swift
// Function: EngineRuntime.init(...)
// Purpose (before): 只配置 depthStencilPixelFormat/clearDepth，未启用 MSAA。
mtkView.depthStencilPixelFormat = .depth32Float
mtkView.clearDepth = 1.0
```

### After（按平台设置 sampleCount，并做支持性回退）

```swift
// Path: GameEngine_Ver_1/Runtime/EngineRuntime.swift
// Function: EngineRuntime.init(...)
// Purpose (after):
// - macOS 默认 4x MSAA，iOS 默认 2x（更省性能）
// - 使用 `MTLDevice.supportsTextureSampleCount` 做能力检测，必要时回退到 2 或 1
// - 必须在创建 Renderer/pipeline 之前设置，否则 pipeline 可能与 view 不匹配
let desiredSampleCount: Int = {
#if os(iOS) || os(tvOS) || os(visionOS)
    return 2
#else
    return 4
#endif
}()
if let dev = mtkView.device, dev.supportsTextureSampleCount(desiredSampleCount) {
    mtkView.sampleCount = desiredSampleCount
} else if let dev = mtkView.device, dev.supportsTextureSampleCount(2) {
    mtkView.sampleCount = 2
} else {
    mtkView.sampleCount = 1
}
```

## 2) Pipeline：descriptor.sampleCount 必须与 MTKView.sampleCount 一致

### Before（pipeline 未设置 sampleCount，默认为 1）

```swift
// Path: GameEngine_Ver_1/Rendering/Renderer.swift
// Function: Renderer.makePipeline(device:view:vertexFnName:fragmentFnName:label:)
// Purpose (before): 未设置 desc.sampleCount，导致 pipeline 按 1x 创建（无 MSAA）。
desc.colorAttachments[0].pixelFormat = view.colorPixelFormat
desc.depthAttachmentPixelFormat = view.depthStencilPixelFormat
```

### After（pipeline 绑定 view.sampleCount）

```swift
// Path: GameEngine_Ver_1/Rendering/Renderer.swift
// Function: Renderer.makePipeline(device:view:vertexFnName:fragmentFnName:label:)
// Purpose (after): 让 unlit/lit 两套 pipeline 都与 MTKView.sampleCount 一致，启用 MSAA。
desc.colorAttachments[0].pixelFormat = view.colorPixelFormat
desc.depthAttachmentPixelFormat = view.depthStencilPixelFormat
desc.sampleCount = view.sampleCount
```

## Notes

- **效果**：轮廓锯齿（尤其是斜边/高对比背景）会明显改善。\n+- **性能**：iOS 上若帧率下降明显，可把默认 sampleCount 从 2 改为 1，或仅在需要时开启。\n+
