---
name: Screen-space arcball
overview: 把当前 turntable（yaw/pitch）相机旋转替换为真正的屏幕空间 Arcball：使用指针绝对位置 + viewport 尺寸映射到虚拟球面，计算四元数旋转并反向应用到 orbitOffset，使“立方体跟手”。
todos:
  - id: input-pointer-position
    content: 在 `InputSystem` 增加 `pointerPositionPx`（持久态，不随 drain 清零），并在 `InputIngressPort`/`InputIngress` 增加 `onPointerPositionLogical(_:)` 入口。
    status: pending
  - id: macos-feed-pointer-position
    content: 在 `macOSMTKContentView.ingestPointer(_:)` 里采集并上报 top-left/yDown+ 的 pointerPosition（同时保留现有 pointerDelta 逻辑）。
    status: pending
  - id: runtime-pass-viewport-layout
    content: "修改 `EngineRuntime.tickRenderFrame()`：调用 `demoScene.update(input:..., viewportLayout: viewports.layout)`。"
    status: pending
  - id: arcball-rotate-orbitoffset
    content: 在 `CubeDemoScene` 实现 Arcball：基于 `pointerPositionPx` + viewport rect 映射虚拟球，计算旋转并用逆四元数更新 `orbitOffset`（保持 distance）。
    status: pending
  - id: drag-state-and-viewport-pick
    content: 在 `CubeDemoScene` 增加拖拽状态（按下/松开）与 viewport 选择（按指针落点选 viewport）。
    status: pending
  - id: manual-test-macos
    content: 按“X 轴朝外 + 纯上/下/左/右拖”复测；如方向仍不合预期，仅需切换 q 的正/逆或交换 v0/v1（不会再改动坐标系基础设施）。
    status: pending
isProject: false
---

# Screen-space Arcball（立方体跟手）实现计划

## 目标语义（已确认）

- 拖拽旋转**作用到相机**（Orbit Camera / `viewMatrix` / `orbitOffset`）。
- 视觉上要**立方体跟手**：鼠标往左拖，屏幕里立方体看起来也往左转（因此相机需要做“反向”轨道旋转）。

## 现状与缺口

- 当前输入只提供 `pointerDeltaPx`（相对位移），缺少 Arcball 必需的**指针绝对位置**与**viewport 尺寸**。
- `CubeDemoScene.update(...)` 目前拿不到 `ViewportSystem.layout`，无法把屏幕坐标归一化到虚拟球。

## 方案概要

- **输入层补齐 pointerPosition**：平台层采集 view 内指针绝对位置（统一为 top-left 原点、yDown+），通过 `InputIngress` 缩放到 px，落到 `InputSystem.InputSnapshot`。
- **Runtime 传入 viewportLayout**：在 `EngineRuntime.tickRenderFrame()` 调用 `demoScene.update(...)` 时，把 `viewports.layout` 一并传入。
- **Arcball 旋转实现**：
  - 把“上一帧位置 / 当前帧位置”映射到虚拟球面向量 `v0/v1`（NDC: x∈[-1,1], y∈[-1,1]）。
  - 在相机坐标中计算旋转：`axisCam = cross(v0, v1)`, `angle = acos(clamp(dot(v0,v1)))`。
  - 将 `axisCam` 转到 world：用当前相机基向量 `right/up/-forward` 线性组合得到 `axisWorld`。
  - 为满足“立方体跟手”，对相机应用**逆旋转**：`orbitOffset = qWorld.inverse.act(orbitOffset)`，并保持 `distance`。
- **拖拽状态机**：左键按下开始记录 `lastPointerPx`；松开清空，避免突刺。
- **viewport 选择**：优先选择包含指针位置的 `ViewportSystem.Viewport.rectPxTopLeft`，找不到则用第一个 viewport。

## 涉及文件

- 输入：`GameEngine_Ver_1/Input/InputSystem.swift`
- macOS 采集：`GameEngine_Ver_1/Platforms/macOS/macOSViewController.swift`
- Runtime 连接：`GameEngine_Ver_1/Runtime/EngineRuntime.swift`
- 相机控制：`GameEngine_Ver_1/Runtime/CubeDemoScene.swift`
- 视口：`GameEngine_Ver_1/Viewport/ViewportSystem.swift`（只读使用其类型/坐标系）

## 验收方式（macOS）

- 让局部坐标轴可见（你已有 axes overlay）。
- 把 X 轴调到“朝屏幕外”的视角。
- 仅做 4 个纯输入：上/下/左/右拖拽。
- 预期：拖拽方向与屏幕中立方体“看起来的转向”一致（cube_follows）。

## 回滚策略

- 保留现有 turntable 代码块（或用一个编译期开关）以便快速对照；Arcball 稳定后再清理。

