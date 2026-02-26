20260226_170253_skeleton_pick_gizmo_gpu_picking_encoder_assert_fix

## 目标 / 方案

按既定方案 **2A + 3（GPU picking）** 实施：

- **命中规则**：点击“骨骼实体”命中（单选）。
- **Gizmo 深度模式**：XYZ 三圈线框 **overlay 永远在最上层**。

## 方案实施：做了哪些修改

### 1) 渲染数据链路扩展（RenderableComponent → RenderItem → Renderer）

新增 3 个状态并桥接：

- `debugSkeletonPickable`: 该 item 的骨骼是否参与 picking
- `debugSelectedSkeletonBone`: 选中的骨骼 joint index（单选）
- `debugShowSkeletonRotationGizmo`: 是否显示旋转 gizmo（依赖 `debugSelectedSkeletonBone != nil`）

```swift
// GameEngine_Ver_1/World/World.swift
// struct RenderableComponent
struct RenderableComponent: Equatable {
    // ... existing fields ...
    var debugSkeletonDepthMode: RenderLineDepthMode

    /// When true, this item's debug skeleton geometry participates in GPU picking.
    var debugSkeletonPickable: Bool
    /// Selected bone index (joint index). Used for debug highlight + gizmo.
    var debugSelectedSkeletonBone: Int?
    /// When true and `debugSelectedSkeletonBone != nil`, draw a rotation gizmo overlay for that bone.
    var debugShowSkeletonRotationGizmo: Bool
}
```

```swift
// GameEngine_Ver_1/Systems/RenderGatherSystem.swift
// enum RenderGatherSystem.gatherRenderItems(from:)
out.append(RenderItem(
    mesh: r.mesh,
    shading: r.shading,
    modelMatrix: t.matrix,
    skinningMode: r.skinningMode,
    jointMatricesModel: jointMats,
    debugDrawAxes: r.debugDrawAxes,
    debugDrawSkeleton: r.debugDrawSkeleton,
    debugSkeletonStyle: r.debugSkeletonStyle,
    debugSkeletonDepthMode: r.debugSkeletonDepthMode,
    debugSkeletonPickable: r.debugSkeletonPickable,
    debugSelectedSkeletonBone: r.debugSelectedSkeletonBone,
    debugShowSkeletonRotationGizmo: r.debugShowSkeletonRotationGizmo
))
```

### 2) Host → Game：注入 picking 服务（闭包）

把 picking 作为 Host 提供的能力注入 `GameHostFrameContext`，并由 `EngineRuntime` 桥接到 `Renderer`：

```swift
// GameEngine_Ver_1/Runtime/GameInstance.swift
// struct GameHostFrameContext
struct GameHostFrameContext {
    // ... existing fields ...
    let requestPointerCapture: (PresentationSystem.PointerCaptureMode) -> Void

    /// Request a GPU-based pick on the next render submission.
    /// Note: result is delivered asynchronously and can be retrieved in a later frame via `takeLatestPickResult`.
    let requestPick: (RenderPickRequest) -> Void
    /// Retrieve and clear the latest completed pick result (if any).
    let takeLatestPickResult: () -> RenderPickResult?
}
```

```swift
// GameEngine_Ver_1/Runtime/EngineRuntime.swift
// final class EngineRuntime.tickRenderFrame()
let hostCtx = GameHostFrameContext(
    // ... existing bindings ...
    requestPick: { [weak self] req in
        guard let self else { return }
        self.renderer.requestPick(req)
    },
    takeLatestPickResult: { [weak self] in
        guard let self else { return nil }
        return self.renderer.takeLatestPickResult()
    }
)
```

### 3) 游戏循环：点击释放触发 pick；异步结果回写选中骨骼

在 `SceneStackGameInstance` 做“触发 + 消费结果”：

- **触发**：
  - iOS：`touch ended`
  - macOS：左键 release（边沿触发）
- **消费**：`takeLatestPickResult()` 拿到结果后，把 `jointIndex` 回写到 `Nier2BSkeletonViewerScene`

```swift
// GameEngine_Ver_1/Runtime/SceneStackGameInstance.swift
// final class SceneStackGameInstance.tickFrame(ctx:)
if let pick = ctx.takeLatestPickResult() {
    if let viewer = sceneStack.topNonMenu as? Nier2BSkeletonViewerScene {
        if viewer.acceptsPick(mesh: pick.mesh) {
            viewer.setSelectedSkeletonBone(pick.jointIndex)
        }
    }
}

if !isMenuOnTopNow, let viewer = sceneStack.topNonMenu as? Nier2BSkeletonViewerScene {
    let endedTouchPos: CGPoint? = rawInput.touches.first(where: { $0.phase == .ended })?.positionPx
#if os(macOS)
    let mouseReleasePos: CGPoint? = (leftReleasedThisFrame && rawInput.hasPointerPositionPx) ? rawInput.pointerPositionPx : nil
#else
    let mouseReleasePos: CGPoint? = nil
#endif

    if let p = endedTouchPos ?? mouseReleasePos {
        // 清空旧选择（命中则在后续帧异步回写）
        viewer.setSelectedSkeletonBone(nil)
        ctx.requestPick(RenderPickRequest(positionPxTopLeft: p))
    }
}
```

### 4) Viewer 场景：打开 pickable + gizmo；提供回写接口

```swift
// GameEngine_Ver_1/Runtime/Scenes/Nier2BSkeletonViewerScene.swift
// final class Nier2BSkeletonViewerScene.init()
w.renderables[owner] = RenderableComponent(
    mesh: .glb(name: "fbx-nier"),
    shading: .litLambert,
    skinningMode: .restPose,
    debugDrawAxes: false,
    debugDrawSkeleton: true,
    debugSkeletonStyle: .rods3D(radiusModel: 0.03, sides: 10, capped: true),
    debugSkeletonPickable: true,
    debugSelectedSkeletonBone: nil,
    debugShowSkeletonRotationGizmo: true
)
```

```swift
// GameEngine_Ver_1/Runtime/Scenes/Nier2BSkeletonViewerScene.swift
// extension Nier2BSkeletonViewerScene (pick bridge)
extension Nier2BSkeletonViewerScene {
    func acceptsPick(mesh: RenderMeshResource) -> Bool {
        guard let r = world.renderables[ownerEntity] else { return false }
        return r.mesh == mesh
    }

    func setSelectedSkeletonBone(_ jointIndex: Int?) {
        guard var r = world.renderables[ownerEntity] else { return }
        r.debugSelectedSkeletonBone = jointIndex
        world.renderables[ownerEntity] = r
    }
}
```

### 5) Renderer：GPU picking pass（离屏 ID buffer + 读回 1 像素）

实现要点：

- **离屏目标**：`RGBA8Unorm`（ID） + `Depth32Float`（深度）
- **绘制内容**：仅绘制 `debugDrawSkeleton && debugSkeletonPickable` 的骨骼“实体”（使用 rod triangles 作为 picking 几何）
- **ID 编码**：24-bit packed 到 RGB（12-bit itemIndex + 12-bit jointIndex），并对颜色做 \(+0.5\)/255 的偏置，避免 RGBA8 量化时舍入偏差
- **读回**：`blit.copy` 读回 1px 到 shared buffer，`cmd.addCompletedHandler` 解码并写入 `latestPickResult`

```swift
// GameEngine_Ver_1/Rendering/Renderer.swift
// struct RenderPickRequest / RenderPickResult
struct RenderPickRequest: Equatable { var positionPxTopLeft: CGPoint }
struct RenderPickResult: Equatable { var mesh: RenderMeshResource; var jointIndex: Int }
```

```swift
// GameEngine_Ver_1/Rendering/Renderer.swift
// final class Renderer.drawFrame(...) (picking core)
if let pickReq = pendingPickRequest {
    pendingPickRequest = nil
    // ... create pick targets ...
    if let pickEnc = cmd.makeRenderCommandEncoder(descriptor: pickDesc) {
        // ... draw pick ID geometry ...
        pickEnc.endEncoding()
        // ... blit 1px + decode in completedHandler ...
    }
}
```

## Gizmo：三圈线框（XYZ，本地骨骼 basis），overlay 永远最上层

实现策略：

- gizmo 的位置使用“父-子关节中心点”作为 bone center
- local basis 从 joint global matrix 的列向量提取并正交化（去掉 scale/shear）
- 画 3 个 circle（YZ / XZ / XY 平面），以 **overlay depthState** 绘制
- 当启用 overlay solids pass（3D rods/oct）时，将 gizmo 放到 overlay pass 里绘制，保证其始终位于最上层

```swift
// GameEngine_Ver_1/Rendering/Renderer.swift
// private static func makeSkeletonRotationGizmoLineVertices(...)
private static func makeSkeletonRotationGizmoLineVertices(
    skeleton: GltfSkeletonDebugLoader.SkeletonDebugData,
    jointMatricesModel: [simd_float4x4]?,
    jointIndex: Int
) -> [VertexPCN] {
    // 1) jointGlobalCurrent: if palette exists, jointGlobal = jointMatrix * bindGlobal
    // 2) center = (parentPos + childPos) * 0.5
    // 3) basis = orthonormalized columns from joint global
    // 4) emit 3 circles as line segments (overlay)
    // ...
}
```

## 运行时报错（现场日志）

点击触发 picking 后，出现 Metal Validation assert（Thread1）：

```text
# RuntimeLog (Metal Validation)
Thread1: hit program assert
-[MTLDebugCommandBuffer renderCommandEncoderWithDescriptor:]:1437: failed assertion `RenderCommandEncoder Validation
encoding in progress
'
```

## 原因分析（根因）

同一个 `MTLCommandBuffer` 上 **同时只能有一个 `MTLRenderCommandEncoder` 处于 encoding** 状态。

当时的编码顺序是：

1. 先创建主 encoder：`let enc = cmd.makeRenderCommandEncoder(descriptor: rpd)`（主渲染开始 encoding）
2. 在主 encoder 还没 `enc.endEncoding()` 的情况下，为 picking 再创建 encoder：`cmd.makeRenderCommandEncoder(descriptor: pickDesc)`

这会触发 Metal Validation 的断言：**encoding in progress**。

## 解决方案（修复）

修复策略：**调整编码顺序**，保证 picking 的 encoder 在主 encoder 创建之前完成（或在创建 picking encoder 前先结束主 encoder）。

本次采用的做法：

- **先**执行 picking（`pickEnc` + `blit` 都结束编码）
- **后**才创建主 encoder `enc` 开始主渲染

### 修改前（会触发 assert）

```swift
// GameEngine_Ver_1/Rendering/Renderer.swift
// final class Renderer.drawFrame(...) (BEFORE)
guard let enc = cmd.makeRenderCommandEncoder(descriptor: rpd) else { return }
// ... enc is encoding ...

// GPU picking (async)
if let pickReq = pendingPickRequest {
    // ... try to create another render encoder while enc is encoding ...
    if let pickEnc = cmd.makeRenderCommandEncoder(descriptor: pickDesc) {
        // <-- Metal assert: encoding in progress
    }
}
```

### 修改后（正确顺序）

```swift
// GameEngine_Ver_1/Rendering/Renderer.swift
// final class Renderer.drawFrame(...) (AFTER)
// 0) compute rtW/rtH/layout
// 1) picking first (creates pickEnc, ends it)
if let pickReq = pendingPickRequest {
    if let pickEnc = cmd.makeRenderCommandEncoder(descriptor: pickDesc) {
        // ... draw pick ids ...
        pickEnc.endEncoding()
    }
}

// 2) main encoder after picking
guard let enc = cmd.makeRenderCommandEncoder(descriptor: rpd) else { return }
// ... normal rendering ...
```

## 涉及文件一览

- `GameEngine_Ver_1/World/World.swift`
- `GameEngine_Ver_1/Systems/RenderGatherSystem.swift`
- `GameEngine_Ver_1/Runtime/GameInstance.swift`
- `GameEngine_Ver_1/Runtime/EngineRuntime.swift`
- `GameEngine_Ver_1/Runtime/SceneStackGameInstance.swift`
- `GameEngine_Ver_1/Runtime/Scenes/Nier2BSkeletonViewerScene.swift`
- `GameEngine_Ver_1/Rendering/Renderer.swift`

