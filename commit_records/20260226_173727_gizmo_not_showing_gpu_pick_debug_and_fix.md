20260226_173727_gizmo_not_showing_gpu_pick_debug_and_fix

## 问题描述

在 `Nier2BSkeletonViewerScene` 中点击骨骼后，骨骼可以被点击（触发了 pick），但 **没有出现旋转 gizmo（XYZ 三圈线框 overlay）**。

目标行为：

- 点击骨骼实体命中（单选）。
- 命中后在骨骼中心显示 gizmo，且 gizmo **永远在最上层（overlay depth）**。

## 定位思路（按数据流分段）

按现有架构，gizmo 出不来只可能断在以下任意一段：

1. **Game**：点击释放是否触发 `requestPick`
2. **Renderer**：picking pass 是否真的画了 pickable skeleton，并读回非 0
3. **Renderer → Game**：读回解码是否得到合法 `(mesh, jointIndex)` 并写入 `latestPickResult`
4. **Game**：是否消费 `takeLatestPickResult()` 并回写到 scene 的 `debugSelectedSkeletonBone`
5. **Renderer**：渲染时是否进入 gizmo 绘制分支（main pass 或 overlay pass），并且顶点非空

因此我们按“最短闭环”依次加日志，先证实 1~4，再确认 5。

## 阶段 1：加日志证实 pick 请求链路

### 1.1 Game：点击释放触发 pick 请求

文件：`GameEngine_Ver_1/Runtime/SceneStackGameInstance.swift`  
函数：`SceneStackGameInstance.tickFrame(ctx:)`

```43:52:GameEngine_Ver_1/Runtime/SceneStackGameInstance.swift
        // Consume completed pick results (async from the renderer).
        if let pick = ctx.takeLatestPickResult() {
#if DEBUG
            print("[Pick] consume result mesh=\(pick.mesh) joint=\(pick.jointIndex) topNonMenu=\(sceneStack.topNonMenu.sceneId)")
#endif
            // Only apply picks to the current top gameplay scene (not the menu overlay).
            if let viewer = sceneStack.topNonMenu as? Nier2BSkeletonViewerScene {
                if viewer.acceptsPick(mesh: pick.mesh) {
                    viewer.setSelectedSkeletonBone(pick.jointIndex)
                } else {
#if DEBUG
                    print("[Pick] drop result: viewer.acceptsPick=false mesh=\(pick.mesh)")
#endif
                }
            }
        }
```

```121:136:GameEngine_Ver_1/Runtime/SceneStackGameInstance.swift
        if !isMenuOnTopNow, let viewer = sceneStack.topNonMenu as? Nier2BSkeletonViewerScene {
            // iOS: touch ended
            let endedTouchPos: CGPoint? = rawInput.touches.first(where: { $0.phase == .ended })?.positionPx
            // ... macOS release path omitted ...

            if let p = endedTouchPos ?? mouseReleasePos {
#if DEBUG
                print("[Pick] request at px=\(p) serial=\(rawInput.serial) scene=\(viewer.sceneId)")
#endif
                // Clear selection immediately; if a hit happens, it will be applied when the pick result arrives.
                viewer.setSelectedSkeletonBone(nil)
                ctx.requestPick(RenderPickRequest(positionPxTopLeft: p))
            }
        }
```

### 1.2 Scene：回写选中骨骼时打点

文件：`GameEngine_Ver_1/Runtime/Scenes/Nier2BSkeletonViewerScene.swift`  
函数：`Nier2BSkeletonViewerScene.setSelectedSkeletonBone(_:)`

```192:199:GameEngine_Ver_1/Runtime/Scenes/Nier2BSkeletonViewerScene.swift
    func setSelectedSkeletonBone(_ jointIndex: Int?) {
        guard var r = world.renderables[ownerEntity] else { return }
        r.debugSelectedSkeletonBone = jointIndex
        world.renderables[ownerEntity] = r
#if DEBUG
        print("[Pick] viewer setSelectedSkeletonBone=\(jointIndex.map(String.init) ?? "nil")")
#endif
    }
```

### 1.3 Renderer：收到 requestPick / pass 完成 / 读回解码 / 命中

文件：`GameEngine_Ver_1/Rendering/Renderer.swift`  
函数：`Renderer.requestPick(_:)` 与 `Renderer.drawFrame(...)` picking 分支

```414:425:GameEngine_Ver_1/Rendering/Renderer.swift
    func requestPick(_ req: RenderPickRequest) {
        pendingPickRequest = req
#if DEBUG
        if pickDebugLogRemaining > 0 {
            pickDebugLogRemaining -= 1
            print("[Pick] renderer.requestPick posPxTopLeft=\(req.positionPxTopLeft)")
        }
#endif
    }
```

```935:1030:GameEngine_Ver_1/Rendering/Renderer.swift
                            pickEnc.setRenderPipelineState(pipelinePickId)
                            pickEnc.setDepthStencilState(depthStatePick)

                            var pickableItemCount: Int = 0
                            for item in items {
                                guard item.debugDrawSkeleton, item.debugSkeletonPickable else { continue }
                                guard let skel = getOrLoadSkeletonDebugData(item.mesh) else { continue }
                                pickableItemCount += 1
                                // ... encode per-joint ID geometry ...
                            }

                            pickEnc.endEncoding()

#if DEBUG
                            if pickDebugLogRemaining > 0 {
                                pickDebugLogRemaining -= 1
                                print("[Pick] pass done W=\(W) H=\(H) x=\(x) yTop=\(yTop) yMetal=\(yMetal) pickableItems=\(pickableItemCount)")
                            }
#endif
```

读回策略为了避免“y 坐标系不一致导致永远 miss”，改为同帧拷贝两个候选像素（y 翻转/不翻转），并打印两者：

```1017:1108:GameEngine_Ver_1/Rendering/Renderer.swift
                            if let buf = pickReadbackBuffer,
                               let blit = cmd.makeBlitCommandEncoder() {
                                blit.label = "PickBlit"
                                // Readback strategy:
                                // - We don't assume whether texture-space Y is top-left or bottom-left.
                                // - Copy 2 candidate pixels into the buffer:
                                //   - offset 0: yMetal (flipped)
                                //   - offset 16: yTop (unflipped)
                                let offA = 0
                                let offB = 16

                                blit.copy(from: targets.idTex, /* ... */ destinationOffset: offA, /* ... */)
                                if yTop >= 0, yTop < H {
                                    blit.copy(from: targets.idTex, /* ... */ destinationOffset: offB, /* ... */)
                                }
                                blit.endEncoding()

#if DEBUG
                                if pickDebugLogRemaining > 0 {
                                    pickDebugLogRemaining -= 1
                                    print("[Pick] blit scheduled offA(yMetal)=\(offA) offB(yTop)=\(offB)")
                                }
#endif

                                cmd.addCompletedHandler { [weak self] _ in
                                    guard let self else { return }
                                    // ... read packedA/packedB ...
                                    print("[Pick] readback packedA(yMetal)=\\(packedA) packedB(yTop)=\\(packedB) chosen=\\(packed)")
                                    // ... decode -> latestPickResult ...
                                }
                            }
```

## 阶段 2：日志分析（为何 gizmo 不显示）

我们拿到的关键日志如下（节选）：

```text
[Pick] request at px=(...) serial=... scene=scene.viewer.nier2b.skeleton
[Pick] viewer setSelectedSkeletonBone=nil
[Pick] renderer.requestPick posPxTopLeft=(...)
[Pick] pass done W=1920 H=1080 ... pickableItems=1
[Pick] blit scheduled offA(yMetal)=0 offB(yTop)=16
[Pick] readback packedA(yMetal)=65798 packedB(yTop)=65798 chosen=65798
```

含义：

- `pickableItems=1`：Renderer picking pass **确实画了**（不是“没画”导致 miss）。
- `packed != 0`：读回像素 **确实被写入了非 0 的 ID**（不是“读回坐标错/没写入”）。
- 但当时没有出现：
  - `[Pick] hit packed=... itemIndex=... jointIndex=...`
  - `[Pick] consume result ...`
  - `[Gizmo] overlaypass enter ...`

这说明：**卡在读回解码 → 写入 latestPickResult 之前**。

结合 `Renderer` 解码逻辑：

```swift
// decode
let v = packed - 1
let itemIndex = Int((v >> 12) & 0xFFF)
let jointIndex = Int(v & 0xFFF)
if itemIndex < 0 || itemIndex >= pickMeshes.count { return }  // <-- 这里会提前 return
```

而 `pickMeshes.count` 在本 case 为 1（只有一个 pickable item），所以只要 `itemIndex != 0` 就会直接 `return`，导致：

- 没有 `latestPickResult`
- Game 端拿不到 pick result，自然不会回写 `debugSelectedSkeletonBone`
- gizmo 绘制分支也不会进入

进一步分析 `packed=65798`：

- `65798 = 0x010106`
- 其中高 8bit（B 通道）为 `0x01`，但我们预期在 `itemIndex=0` 时，`packed` 的高 8bit 应该是 **0**（例如 0x000106）。

### 根因

我们在编码 ID 颜色时，为避免 float→RGBA8 量化误差，对每个 8bit 分量用了半 LSB 偏置：

```swift
// 旧逻辑（问题点）
return min(1.0, (Float(v) + 0.5) / 255.0)
```

当 `v == 0` 时，输出是 `0.5/255`，在某些设备/驱动的量化下会被舍入成 **1**，导致本应为 0 的高字节被抬成 1，最终 `packed` 的高 8bit 非 0，`itemIndex` 解码错误。

## 最终修复

修复点：当 `v == 0` 时，必须严格输出 `0.0`，禁止偏置把 0 抬起。

文件：`GameEngine_Ver_1/Rendering/Renderer.swift`  
函数：`Renderer.drawFrame(...)` picking 分支的 `idColor(...) -> u8(...)`

### 修改前

```swift
// idColor(...) -> u8(...)
func u8(_ v: UInt32) -> Float {
    // Bias by half LSB to make the RGBA8 quantization round to the intended byte.
    return min(1.0, (Float(v) + 0.5) / 255.0)
}
```

### 修改后

```swift
// idColor(...) -> u8(...)
func u8(_ v: UInt32) -> Float {
    // Keep 0 exactly 0; otherwise half-LSB bias may quantize to 1 on some GPUs.
    if v == 0 { return 0.0 }
    return min(1.0, (Float(v) + 0.5) / 255.0)
}
```

对应代码位置（含功能注释）：

```987:1001:GameEngine_Ver_1/Rendering/Renderer.swift
                                func idColor(itemIndex: Int, jointIndex: Int) -> SIMD3<Float> {
                                    let ii = UInt32(itemIndex) & 0xFFF
                                    let ji = UInt32(jointIndex) & 0xFFF
                                    let packed = UInt32(1) + (ii << 12) | ji
                                    @inline(__always)
                                    func u8(_ v: UInt32) -> Float {
                                        // Bias by half LSB to make the RGBA8 quantization round to the intended byte.
                                        if v == 0 { return 0.0 }
                                        return min(1.0, (Float(v) + 0.5) / 255.0)
                                    }
                                    let r = u8(packed & 0xFF)
                                    let g = u8((packed >> 8) & 0xFF)
                                    let b = u8((packed >> 16) & 0xFF)
                                    return SIMD3<Float>(r, g, b)
                                }
```

## 结果验证（预期日志闭环）

修复后，预期点击一次骨骼将出现完整闭环日志：

- Renderer：`[Pick] hit packed=... itemIndex=0 jointIndex=...`
- Game：`[Pick] consume result ...`
- Scene：`[Pick] viewer setSelectedSkeletonBone=...`
- Renderer：`[Gizmo] overlaypass enter ...`（默认 rods3D overlay solids 时）

## 涉及文件

- `GameEngine_Ver_1/Rendering/Renderer.swift`
- `GameEngine_Ver_1/Runtime/SceneStackGameInstance.swift`
- `GameEngine_Ver_1/Runtime/Scenes/Nier2BSkeletonViewerScene.swift`

