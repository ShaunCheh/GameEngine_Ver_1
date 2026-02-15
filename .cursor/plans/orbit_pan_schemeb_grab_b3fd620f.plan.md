---
name: orbit_pan_schemeB_grab
overview: 在现有 screen-space orbit（yaw 绕 camera.up / pitch 绕 camera.right）模式下加入 pan（grab pan）：通过射线与“过 target、法线为 camera.forward 的平面”求交，计算 target 的平移量。macOS 用触摸板双指滚动触发，iOS 用双指拖拽触发。
todos:
  - id: input-pointer-position
    content: 在 InputSnapshot 增加 pointerPositionPx，并在 macOS 注入指针绝对位置；同时把 scrollDelta 统一为 px/y-down（可选仅 precise）
    status: pending
  - id: scene-grab-pan
    content: 在 CubeDemoScene/Nier2BScene 增加 grab pan：macOS 用 scrollDelta + pointerPositionPx 作为 prev/curr；iOS 用双指平均位置 prev/curr
    status: pending
  - id: runtime-viewport-plumb
    content: EngineRuntime 把 main viewport rectPxTopLeft 传给 scene.update，用于 screen->ray 计算
    status: pending
  - id: commit-record
    content: 新增 commit_records/<timestamp>_orbit_pan_grab_schemeB.md 记录实现
    status: pending
isProject: false
---

# Orbit 相机 Pan（方案B：射线-平面 Grab Pan）

## 目标

- 在当前 **screen-space orbit**（yaw 绕 `camera.up`，pitch 绕 `camera.right`）下增加 **pan**。
- pan 的语义是 **平移 `OrbitCamera.target**`（相机 eye 由 `target + rotatedOffset` 推导，因此 pan 会把“旋转中心”一起移动）。
- 交互映射按你的选择：
  - **macOS**：触摸板 **双指滚动**（`scrollWheel` / `scrollDelta`）触发 pan
  - **iOS**：**双指拖拽**（两指平移）触发 pan

## 现状（为什么需要改动）

- `OrbitCamera` 已经是 `target + distance + orientation` 模型：
  - `eye = target + orientation.act((0,0,distance))`
  - 旋转轴方向来自 `up/right`，旋转中心隐式由 `target` 决定。
- 但当前输入系统只有 `pointerDeltaPx` / `scrollDelta`，**没有鼠标指针绝对位置**；
  - 方案B需要屏幕坐标来做射线与平面求交（iOS touch 有绝对位置，但 macOS scroll 没有 anchor 时需要用“当前指针位置或 viewport 中心”作锚点）。

## 方案B的数学定义（用于实现）

- 选取平面：**过 `target`，法线为 `camera.forward**` 的平面（相机朝向的垂直平面，等价于“target 深度处的 image plane”）。
- 对前后两个屏幕点 `prevPx/currPx`：
  - 由 `fovY/aspect/viewportRect` 计算 view-space 射线方向（或 invProj unproject）。
  - 与平面求交得到 `Pprev/Pcurr`（在 view space 或 world space）。
  - `delta = Pprev - Pcurr`，并把 `target += delta`（direct manipulation：拖动方向与屏幕观感一致）。

## 将修改的文件（按数据流系统性落点）

### 1) 输入层：补齐指针绝对位置（macOS 用于 scroll 的 anchor）

- `[GameEngine_Ver_1/Input/InputSystem.swift](/Users/shaun/Library/Mobile%20Documents/com~apple~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/Input/InputSystem.swift)`
  - `InputSnapshot` 增加 `pointerPositionPx`（以及可选 `hasPointerPosition`）
  - `InputAccumulatorStore` 增加记录/持久化 `pointerPositionPx`
  - `InputIngressPort` 增加 `onPointerPositionLogical(_:)`，`InputIngress` 按 scale 转成 px 写入
  - 同时把 `onScrollLogical` 的 `scrollDelta` **转成 px 且统一 y 为 down-positive**（scroll 当前未被使用，改语义风险低）
- `[GameEngine_Ver_1/Platforms/macOS/macOSViewController.swift](/Users/shaun/Library/Mobile%20Documents/com~apple~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/Platforms/macOS/macOSViewController.swift)`
  - 在 `ingestPointer(_:)` 中把 `event.locationInWindow` 转成 view 坐标并转换为 **top-left origin / y-down**，调用 `onPointerPositionLogical`。

### 2) Scene：实现 pan 逻辑（grab pan）

- `[GameEngine_Ver_1/Runtime/CubeDemoScene.swift](/Users/shaun/Library/Mobile%20Documents/com~apple~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/Runtime/CubeDemoScene.swift)`
- `[GameEngine_Ver_1/Runtime/Nier2BScene.swift](/Users/shaun/Library/Mobile%20Documents/com~apple~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/Runtime/Nier2BScene.swift)`

新增：

- `applyGrabPan(prevPx:currPx:viewportRectPxTopLeft:aspect:fovY:distance:cameraBasis)` helper
- **macOS**：当 `input.scrollDelta != .zero` 时
  - anchorPx：优先用 `input.pointerPositionPx`；若无则用 viewport 中心
  - `prevPx = anchorPx`，`currPx = anchorPx + scrollDeltaPx`（scrollDelta 已在 InputIngress 统一为 px/y-down）
  - 计算 `deltaWorld` 并 `camera.target += deltaWorld`
- **iOS**：当 active touches 恰好为 2 时
  - 计算两指平均位置 `avgPx`，用 prev/curr avg 做 grab pan

### 3) Runtime：把 viewport 信息传给 Scene（方案B必须）

- `[GameEngine_Ver_1/Runtime/EngineRuntime.swift](/Users/shaun/Library/Mobile%20Documents/com~apple~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/Runtime/EngineRuntime.swift)`
  - `demoScene.update(...)` 需要额外参数：当前 main viewport 的 `rectPxTopLeft`（或 size+origin）
  - 取值来源：`viewports.layout.viewports.first`（当前 policy 是 single full screen）

## 兼容性与注意事项

- **多 viewport**：先按 single viewport 落地；后续可用 `pointerPositionPx` 判断落在哪个 viewport，再选择对应 rect。
- **滚轮 vs 触摸板**：若担心鼠标滚轮也触发 pan，可在 macOS 侧用 `event.hasPreciseScrollingDeltas` 过滤，仅 trackpad 生效。
- **方向**：scroll 的 x/y 符号以“direct manipulation”为准；若实际感受反了，只需要在生成 `scrollDeltaPx` 时翻转符号（单点调整）。

## 变更记录

- 新增 `commit_records/<timestamp>_orbit_pan_grab_schemeB.md`：记录输入层新增字段、macOS pointer position 注入、Scene pan 算法与 before/after。

