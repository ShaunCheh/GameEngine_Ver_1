20260217_013214_fix_grid_visibility_dynamic_line_ringbuffer

## Summary

- **修复“世界 XY 网格/调试线条 draw call 执行但屏幕不可见”**：将动态 line vertices 上传从“单 buffer + offset=0 反复覆盖”改为 **三缓冲 ring-buffer + per-draw offset 分配**，避免同一帧多次画线（网格/坐标轴/骨架）时被后一次 memcpy 覆盖。
- **增加网格可视化定位手段**：将世界 XY 网格改为纯黑色，并增加首帧渲染日志（含 clearColor/sampleCount），以及网格 overlay 日志（输出 origin 的 NDC）用于确认是否在屏幕内。
- **相机初始俯视**：在 `Nier2BScene.init()` 给 orbit 相机加一个初始 pitch（-0.6 rad），避免相机贴着 z=0 平面看向原点导致网格“边缘朝向相机”近似压成一条线。

---

## 1) 根因：动态线条顶点上传覆盖（同一帧多次 draw）

现象（调试期）：

- 控制台显示网格 draw call 确实执行了（`vertexCount=84`，originNDC 在屏幕内），但画面依然看不到网格/线条。
- 代码中网格、坐标轴、骨架线都复用同一个动态 line buffer；如果每次都 memcpy 到 **同一段内存（offset=0）**，后一次写入可能在 GPU 消费前覆盖前一次写入，导致“draw call 执行但没有你期望的顶点数据”。

---

## 2) Renderer：动态 line vertices 改为 ring-buffer + per-draw offset（核心修复）

### 2.1 字段：从单 buffer 改为三缓冲 ring-buffer

#### Before（单 buffer，所有 draw 复用 offset=0）

```swift
// Path: GameEngine_Ver_1/Rendering/Renderer.swift
// Type: Renderer
// Purpose (before): 动态线条顶点只有一个 buffer，且总是写到 offset=0。
private var dynamicLineVertexBuffer: MTLBuffer?
private var dynamicLineVertexBufferCapacityBytes: Int = 0
```

#### After（三缓冲 + 每帧 write head）

```swift
// Path: GameEngine_Ver_1/Rendering/Renderer.swift
// Type: Renderer
// Purpose (after):
// - 三缓冲：避免 CPU 写入与 GPU 读取同一帧/相邻帧发生资源竞争
// - per-draw offset：避免同一帧多次画线时互相覆盖
private var dynamicLineVertexBuffers: [MTLBuffer?] = [nil, nil, nil] // 3-frame ring
private var dynamicLineFrameIndex: Int = 0
private var dynamicLineWriteHeadBytes: Int = 0
```

### 2.2 `bindDynamicLineVertices(...)`：按 writeHead 分配 offset，并写入对应区域

#### Before（总是 memcpy 到 `vb.contents()`，并 setVertexBuffer offset=0）

```swift
// Path: GameEngine_Ver_1/Rendering/Renderer.swift
// Function: bindDynamicLineVertices(_:encoder:at:)
// Purpose (before): 每次上传都写到同一段内存，可能被后续 draw 覆盖。
memcpy(vb.contents(), base, byteCount)
enc.setVertexBuffer(vb, offset: 0, index: index)
```

#### After（256 对齐的 per-draw offset + ring-buffer）

```swift
// Path: GameEngine_Ver_1/Rendering/Renderer.swift
// Function: bindDynamicLineVertices(_:encoder:at:)
// Purpose (after):
// - offset = alignUp(writeHead, 256)
// - memcpy 写到 vb.contents()+offset
// - setVertexBuffer 使用相同 offset
let offset = Self.alignUp(dynamicLineWriteHeadBytes, 256)
let required = offset + byteCount

// (若容量不足则扩容当前 ring-slot 的 MTLBuffer)

memcpy(vb.contents().advanced(by: offset), base, byteCount)
enc.setVertexBuffer(vb, offset: offset, index: index)
dynamicLineWriteHeadBytes = required
```

### 2.3 每帧开始：重置 ring-slot 与 write head

```swift
// Path: GameEngine_Ver_1/Rendering/Renderer.swift
// Function: drawFrame(camera:lighting:items:)
// Purpose: 每帧开始选择下一个 ring-slot，并把 writeHead 置 0。
beginDynamicLineStreamFrame()
```

---

## 3) Renderer：网格排查手段（黑色 + overlay + NDC 日志）

### 3.1 网格颜色改为纯黑（unlit）

#### Before（灰色网格）

```swift
// Path: GameEngine_Ver_1/Rendering/Renderer.swift
// Function: makeWorldXYGridLineVertices(halfExtent:spacing:majorEvery:)
let minor = SIMD3<Float>(0.72, 0.72, 0.72)
let major = SIMD3<Float>(0.58, 0.58, 0.58)
```

#### After（纯黑）

```swift
// Path: GameEngine_Ver_1/Rendering/Renderer.swift
// Function: makeWorldXYGridLineVertices(halfExtent:spacing:majorEvery:)
// Purpose: 用户要求用黑色绘制。
let minor = SIMD3<Float>(0, 0, 0)
let major = SIMD3<Float>(0, 0, 0)
```

### 3.2 网格 overlay（用于判断是否“被覆盖/被深度遮挡”）

新增一个 depthState：`compare = .always`、不写 depth。并将网格在 triangles 之后绘制：

```swift
// Path: GameEngine_Ver_1/Rendering/Renderer.swift
// Function: drawFrame(camera:lighting:items:)
// Purpose:
// - triangles 先画\n
// - 再用 depth compare = ALWAYS 画网格（overlay），用于排查“是否被覆盖/遮挡”
enc.setDepthStencilState(depthStateGridOverlay)
enc.drawPrimitives(type: .line, vertexStart: 0, vertexCount: vc)
```

### 3.3 日志：首帧输出 clearColor/sampleCount；网格输出 originNDC

```swift
// Path: GameEngine_Ver_1/Rendering/Renderer.swift
// Function: drawFrame(camera:lighting:items:)
// Purpose: 若看不见线条，先确认背景颜色/采样数，以及 world origin 是否投影在屏幕内。
print("[Renderer] drawFrame first-success: ... clearColor=\\(v.clearColor) sampleCount=\\(v.sampleCount) ...")
print("[Renderer] grid overlay: vertexCount=\\(vc) originNDC=\\(ndc)")
```

---

## 4) Scene：orbit 相机初始俯视角（避免网格 edge-on）

### Before（无初始 pitch）

```swift
// Path: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Function: init()
// Purpose (before): 相机默认 forward=+Y，eye 在 z=0 平面上，XY 平面容易 edge-on 不易观察。
init() {
    self.frameState = .init(viewMatrix: matrix_identity_float4x4,
                            modelMatrix: matrix_identity_float4x4)
    // ...
}
```

### After（init 时设置 pitch=-0.6 rad）

```swift
// Path: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Function: init()
// Purpose (after): 默认给一点俯视角，让世界 XY 网格一启动就可见。
camera.rotate(yawRadians: 0, pitchRadians: -0.6)
```

---

## Files changed

- **Updated**: `GameEngine_Ver_1/Rendering/Renderer.swift`
- **Updated**: `GameEngine_Ver_1/Runtime/Nier2BScene.swift`
- **Added**: `commit_records/20260217_013214_fix_grid_visibility_dynamic_line_ringbuffer.md`

---

## Test plan（手工验证）

1. 运行 `Nier2BScene`。\n
2. 观察控制台：应看到 `grid overlay: vertexCount=... originNDC=...`，且 `originNDC.x/y` 在 \([-1,1]\) 附近。\n
3. 画面应能看到：黑色 XY 网格、坐标轴/骨骼线条（不再“draw call 执行但不可见”）。\n
