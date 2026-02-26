---
name: SkeletonPickAndGizmo
overview: 实现骨骼实体 GPU picking（方案3）并采用 2A 方式把“单选选中骨骼 + 旋转 gizmo（三圈 overlay）”通过 RenderItem/RenderableComponent 数据通道交给 Renderer 绘制。点击命中骨骼实体（rods3D / octahedral3D），选中后在骨骼中心显示骨骼 local XYZ 旋转圈。
todos:
  - id: extend-renderitem-2a
    content: 扩展 `RenderableComponent/RenderItem/RenderGatherSystem`：增加 `debugSkeletonPickable`、`debugSelectedSkeletonBone`、`debugShowSkeletonRotationGizmo` 并桥接。
    status: pending
  - id: renderer-gpu-pick-pass
    content: 在 `Renderer` 内实现 GPU picking：pick 纹理/深度、picking pipeline、按骨骼 ID 上色绘制、blit 读回 1 像素并解码缓存结果。
    status: pending
  - id: hostctx-pick-service
    content: 扩展 `GameHostFrameContext` 并在 `EngineRuntime` 注入 pick 请求/结果 closures，桥接到 `Renderer`。
    status: pending
  - id: gameloop-click-trigger
    content: 在 `SceneStackGameInstance` 检测 touch ended / mouse release 触发 pick；消费 pick result 并写回 `Nier2BSkeletonViewerScene` 的选中骨骼（单选）。
    status: pending
  - id: renderer-gizmo-overlay
    content: 在 `Renderer` 中根据 `debugSelectedSkeletonBone` 计算骨中心与 local basis，生成 XYZ 三圈线框并用 overlay 深度模式绘制。
    status: pending
isProject: false
---

# 2A + 3：骨骼 GPU Picking + 旋转 Gizmo（Overlay 三圈）

## 目标

- **GPU picking（方案3）**：点击骨骼实体（当前支持 `rods3D` / `octahedral3D` 的实体三角形骨骼）得到被选中的“骨骼（单选）”。
- **2A 数据通道**：把“可被 picking / 当前选中骨骼 / 是否显示 gizmo”等信息通过 `RenderableComponent -> RenderGatherSystem -> RenderItem` 传给 `Renderer`。
- **Gizmo**：被选中的骨骼在其中心位置显示 **三条旋转圆环（XYZ，骨骼 local）**，并且 **overlay 永远在最上层**。

## 关键现状（落点依据）

- 输入里已有 touch phase，可用 `ended` 作为点击触发：见 `[GameEngine_Ver_1/Input/InputSystem.swift](GameEngine_Ver_1/Input/InputSystem.swift)` (`TouchPoint.phase`)。
- `Renderer` 已有：
  - 可选 overlay solids pass（单采样 depth）用于“穿模可见且自遮挡正确”的骨骼实体。
  - 现成 unlit shader `vertex_main` + `fragment_main` 可直接写入“ID 颜色”。见 `[GameEngine_Ver_1/Rendering/Shaders.metal](GameEngine_Ver_1/Rendering/Shaders.metal)`。
- Debug 线框通道已有 overlay 深度模式：`RenderLineDepthMode.overlay` + `depthStateOverlayLines(compare:.always)`。

## 总体数据流（实现后的形态）

- Scene（如 `Nier2BSkeletonViewerScene`）把目标 Renderable 标记为 pickable，并保存 `selectedBoneIndex`（单选）。
- SceneStackGameInstance 根据输入（touch ended / mouse released）发起 pick request（pointer 位置 + viewport）。
- `EngineRuntime` 将 pick request 交给 `Renderer`（本帧 draw 时执行 pick pass）。
- `Renderer` 额外编码一个 picking pass：输出 1 像素的骨骼 ID，并在 command buffer 完成后缓存为 `latestPickResult`。
- 下一帧（或同帧的后半段，取决于实现）GameInstance 读取 `latestPickResult` 并写回 scene 的 `selectedBoneIndex`。
- `Renderer` 在正常渲染骨架时根据 `RenderItem.debugSelectedSkeletonBone` 画出三圈 overlay gizmo。

## 详细实施步骤

### A) 扩展 2A 数据通道（RenderableComponent / RenderItem / Gather）

目标文件：

- `[GameEngine_Ver_1/World/World.swift](GameEngine_Ver_1/World/World.swift)`（`RenderableComponent`）
- `[GameEngine_Ver_1/Rendering/Renderer.swift](GameEngine_Ver_1/Rendering/Renderer.swift)`（`RenderItem`）
- `[GameEngine_Ver_1/Systems/RenderGatherSystem.swift](GameEngine_Ver_1/Systems/RenderGatherSystem.swift)`

新增字段（给默认值，避免大面积改调用方）：

- `RenderableComponent`
  - `debugSkeletonPickable: Bool = false`
  - `debugSelectedSkeletonBone: Int? = nil`（约定：child joint index，对应一根骨 `parent -> child`）
  - `debugShowSkeletonRotationGizmo: Bool = false`
- `RenderItem` 同步镜像字段。

`RenderGatherSystem.gatherRenderItems` 增加字段桥接。

### B) GPU Picking：在 Renderer 内实现 picking pass（方案3）

目标文件：

- `[GameEngine_Ver_1/Rendering/Renderer.swift](GameEngine_Ver_1/Rendering/Renderer.swift)`
- `[GameEngine_Ver_1/Rendering/Shaders.metal](GameEngine_Ver_1/Rendering/Shaders.metal)`（尽量不改；优先复用 `vertex_main/fragment_main`）

1. **新增 picking 资源与状态**（Renderer 私有成员）

- `pickIdTexture1x: MTLTexture?`（建议 `.bgra8Unorm`，sampleCount=1）
- `pickReadbackBuffer: MTLBuffer?`（4 bytes，`storageModeShared`）
- `pendingPickRequest: PickRequest?` / `latestPickResult: PickResult?`（线程安全：NSLock 或串行队列）

1. **新增 pipeline（必要）**

- 现有 `makePipeline` 强制 `pixelFormat = view.colorPixelFormat`。
- picking texture 需要固定 `bgra8Unorm`，因此新增一个 `makePipelineCustomFormats(...)` 或专用 `makePipelinePick(...)`：
  - vertexFn=`vertex_main`
  - fragFn=`fragment_main`
  - vertexDescriptor=`vdPCN`
  - sampleCount=1
  - colorPF=`.bgra8Unorm`
  - depthPF=`view.depthStencilPixelFormat`

1. **ID 编码/解码规则**

- 约定：boneId = childJointIndex + 1（0 表示空白）
- `encodeIdToRGB24(id)`：写入 `float3(r,g,b)`，每通道 0..1，量化到 0..255。
- `decodeRGB24FromBGRA8(bytes)`：从读回的 4 bytes 解码 id。

1. **绘制 picking pass（只在收到 request 的帧执行）**

- Render pass descriptor：
  - color0 = `pickIdTexture1x`，`loadAction = .clear`（清零），`storeAction = .store`
  - depth = **复用** `overlayDepthTexture1x`（你已有的 1x depth），`loadAction = .clear`（1.0）
- 视口：复用 `drawRectPass` 的 viewport 计算（同一 camera/proj/viewModel），保证“你点哪里就读哪里”。
- 只渲染满足条件的 item：
  - `item.debugDrawSkeleton == true`
  - `item.debugSkeletonPickable == true`
  - `item.debugSkeletonStyle` 为实体样式（`rods3D` / `octahedral3D`）
- 生成骨骼实体三角形顶点（MODEL space）
  - 对每根骨（parent->child）生成几何
  - **关键**：每根骨的顶点 color = `encodeId(childIndex+1)`
  - 使用 `pipelinePickUnlit1x` + `depthStateOverlaySolids` 绘制 triangle

1. **读回 1 像素**

- 在同一 command buffer 内使用 blit：`copy(from: pickIdTexture1x, sourceOrigin: (x,y), sourceSize:1x1, to: buffer)`
- 坐标：使用 `InputSnapshot.pointerPositionPx`（top-left）并根据 viewport rect 做 clamp；需要在实现时验证 y 是否需要翻转（与当前 viewport metalY 计算一致）。
- 在 `cmd.addCompletedHandler` 中解码 id，写入 `latestPickResult`。

1. **对外接口（供 Host/游戏层调用）**

- `Renderer.requestSkeletonPick(pointerPxTopLeft: CGPoint, viewportRectPxTopLeft: CGRect)`（只记录请求；真正渲染在 `drawFrame` 里）
- `Renderer.takeLatestSkeletonPickResult() -> PickResult?`（读取并清空）

### C) Host → Game：把 picking 请求/结果穿过 GameInstance 边界

目标文件：

- `[GameEngine_Ver_1/Runtime/GameInstance.swift](GameEngine_Ver_1/Runtime/GameInstance.swift)`（扩展 `GameHostFrameContext`）
- `[GameEngine_Ver_1/Runtime/EngineRuntime.swift](GameEngine_Ver_1/Runtime/EngineRuntime.swift)`（实现 closures，调用 `renderer.request.../takeLatest...`）
- `[GameEngine_Ver_1/Runtime/SceneStackGameInstance.swift](GameEngine_Ver_1/Runtime/SceneStackGameInstance.swift)`（触发 pick / 分发 pick result）

1. 在 `GameHostFrameContext` 增加：

- `requestSkeletonPick: (_ pointerPxTopLeft: CGPoint) -> Void`（或者带 viewportRect，以免 GameInstance 重新算）
- `takeLatestSkeletonPickResult: () -> SkeletonPickResult?`

1. `EngineRuntime.tickRenderFrame()` 构造 `hostCtx` 时注入 closures：

- `requestSkeletonPick` 内部调用 `renderer.requestSkeletonPick(...)`
- `takeLatest...` 内部调用 `renderer.takeLatest...()`

### D) GameInstance 侧：触发 pick（点击）并写回“选中骨骼（单选）”

目标文件：

- `[GameEngine_Ver_1/Runtime/SceneStackGameInstance.swift](GameEngine_Ver_1/Runtime/SceneStackGameInstance.swift)`
- `[GameEngine_Ver_1/Runtime/Scenes/Nier2BSkeletonViewerScene.swift](GameEngine_Ver_1/Runtime/Scenes/Nier2BSkeletonViewerScene.swift)`

1. **点击触发**

- iOS：任意 `touch.phase == .ended` 视为点击，使用该 touch 的 `positionPx`。
- macOS：在 `SceneStackGameInstance` 里新增 `prevPressedMouseButtons`，用“上帧 pressed 且本帧未 pressed”的边沿检测出 left button release，使用 `rawInput.pointerPositionPx`。

1. **只对当前 topNonMenu scene 生效**

- 约定：先把 picking 功能仅挂在 `Nier2BSkeletonViewerScene`（避免全局行为不明）。
- 在该 scene 中：
  - 设置 `RenderableComponent.debugSkeletonPickable = true`
  - 开关 `debugShowSkeletonRotationGizmo`
  - 存储 `selectedBoneIndex: Int?`，并同步到 renderable 的 `debugSelectedSkeletonBone`

1. **消费 pick result**

- 每帧 tickFrame 开头先调用 `ctx.takeLatestSkeletonPickResult()`
- 如果返回了 boneId（>0），更新 scene 的 `selectedBoneIndex = boneId-1`（单选覆盖）。

### E) Renderer 绘制 Gizmo（三圈 overlay 永远顶层）

目标文件：

- `[GameEngine_Ver_1/Rendering/Renderer.swift](GameEngine_Ver_1/Rendering/Renderer.swift)`

在 per-item skeleton debug 绘制后追加：

- 条件：
  - `item.debugShowSkeletonRotationGizmo == true`
  - `item.debugSelectedSkeletonBone != nil`
- 计算：
  - 选中骨的中心 `m = (parentPos + childPos)/2`（使用当前 pose 的 joint positions；若有 palette 用 palette 变换 bindPos）
  - 骨骼 local basis：用 `GltfSkeletonDebugLoader` 的 `jointBindGlobalsModel/inverseBind` 与 palette 重建 `jointGlobalCurrent`（与 Octahedral 的 roll 稳定策略一致），取正交化后的 x/y/z。
- 生成三圈线框（MODEL space），每圈用 N 段线段（例如 64 段）：
  - 绕 X：在 (Y,Z) 平面画圈；颜色红
  - 绕 Y：在 (X,Z) 平面画圈；颜色绿
  - 绕 Z：在 (X,Y) 平面画圈；颜色蓝
- 绘制：
  - `pipelineUnlit`（或 1x 版本不重要，因为是主 pass 内 per-item debug lines）
  - `depthStateOverlayLines`（compare always），确保永远顶层
  - `enc.drawPrimitives(.line, ...)`

## 验证与回归

- **编译**：macOS + iOS simulator `swiftc -typecheck`（包含新增字段、picking pipeline、shader 函数名引用）。
- **功能**：
  - 点击骨骼实体（Rods3D/Octahedral）能单选，下一帧出现 gizmo。
  - gizmo 三圈始终 overlay 顶层（不被 mesh/skeleton 遮挡）。
  - 在菜单中关闭骨架或切到 `.lines` 时：picking 不触发或返回空。
- **调试手段**（可选）：
  - 增加 debug log（节流）打印 pickResult boneId。

## TODOs

- `extend-renderitem-2a`: 扩展 `RenderableComponent/RenderItem/RenderGatherSystem` 增加 pickable + selectedBone + showGizmo 字段。
- `renderer-gpu-pick-pass`: 在 `Renderer` 增加 pick texture/pipeline/请求队列/读回与解码。
- `hostctx-pick-service`: 扩展 `GameHostFrameContext`，由 `EngineRuntime` 注入 `requestPick/takePickResult`。
- `gameloop-click-trigger`: 在 `SceneStackGameInstance` 检测点击边沿并发起 pick；消费 pick result 写回 scene。
- `renderer-gizmo-overlay`: 在 `Renderer` per-item skeleton debug 中绘制三圈 overlay gizmo（基于骨骼 local 轴）。

