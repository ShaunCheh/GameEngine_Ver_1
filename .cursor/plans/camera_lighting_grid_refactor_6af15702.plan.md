---
name: camera_lighting_grid_refactor
overview: 制定 A→D 四个阶段的系统化重构计划：把相机、灯光、网格从当前“Scene/Renderer 内硬编码链路”迁移到数据驱动的 World + Systems（ECS-lite）架构中，逐步做到可扩展、可复用、可切换、可测试，并尽量保持现有功能行为不回退。
todos:
  - id: stage-a-world-renderframe
    content: 阶段A：新增 World/ECS-lite（Transform/Renderable）+ RenderFrame + RenderGatherSystem；先迁移 CubeDemoScene 验证。
    status: pending
  - id: stage-b-camera-system
    content: 阶段B：相机系统化（CameraEntity + Rig components + CameraControllerSystem）；迁移 CubeDemoScene，再迁移 Nier2BScene，并把 pointer-capture 意图从系统输出。
    status: pending
  - id: stage-c-lighting-system
    content: 阶段C：灯光系统化（LightComponents + LightingSystem 输出 RenderLightingRig）；headlight 绑定 active camera，可配置开关。
    status: pending
  - id: stage-d-grid-debugdraw
    content: 阶段D：网格系统化（GridComponent + DebugDrawSystem + RenderLineBatch）；Renderer 移除固定网格 pass，仅消费 frame.debugLines；提供深度模式与 zOffset 防闪烁。
    status: pending
isProject: false
---

# 分阶段系统化改造计划（A-D）：相机 / 灯光 / 网格

## 背景与目标

当前帧循环固定把 `demoScene` 的几个“手写输出”直连给渲染器：

- `[.../Runtime/EngineRuntime.swift](/Users/shaun/Library/Mobile%20Documents/com~apple~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/Runtime/EngineRuntime.swift)`：`demoScene.update(...)` → `renderer.drawFrame(camera: demoScene.renderCamera, lighting: demoScene.renderLighting, items: demoScene.renderItems)`
- `Nier2BScene/CubeDemoScene` 内部把相机/灯光/要画的物体“拼数组”输出；`Renderer` 内部还固定绘制世界网格。

**目标**：把相机、灯光、网格迁移到“数据驱动”的 World + Systems（ECS-lite）里：

- **相机**：从 scene 私有状态 → `CameraEntity + CameraControllerSystem`（Orbit/Fly/ThirdPerson 作为可复用 controller/rigger）。
- **灯光**：从 scene 私有 `RenderLightingRig` → `LightComponents + LightingSystem`（支持 headlight 绑定 active camera）。
- **网格**：从 `Renderer` 固定 pass → `GridComponent + DebugDrawSystem`（可开关、可配置、可替换为 ground plane）。

核心原则：

- **渐进迁移**：每个阶段都可运行；尽量保持已有交互/视觉行为。
- **保持 Renderer 简洁**：Renderer 只消费“Frame 数据”（camera/lighting/items/lines），不再拥有 scene-specific 行为（如固定网格）。

下面是 A→D 的详细计划。

```mermaid
flowchart TD
  EngineRuntime --> SceneOrWorldStep
  SceneOrWorldStep --> Systems
  Systems --> RenderFrame
  RenderFrame --> Renderer

  subgraph Systems [Systems]
    CameraControllerSystem
    LightingSystem
    RenderGatherSystem
    DebugDrawSystem
  end
```



## 阶段 A（地基）：引入 World + RenderFrame 抽取层（不强制动相机/灯光/网格逻辑）

### A1. 定义 World/ECS-lite 基本数据结构

- **新增目录**：`GameEngine_Ver_1/World/`
- **新增类型**（尽量轻量，不做复杂稀疏集合优化）：
  - `EntityId`（Int/UUID 都可，推荐 Int 自增）
  - `Transform`：position/rotation/scale + `matrix`（T*R*S）
  - `Renderable`：对齐现有 `RenderItem` 字段（mesh/shading/debug flags），但不直接依赖 Renderer 私有类型。
  - `World`：存储 entities + components（最初用字典 `[EntityId: Component]`，后续再优化）。

### A2. 引入“渲染帧数据”结构 `RenderFrame`

- **新增文件**：`GameEngine_Ver_1/Rendering/RenderFrame.swift`
- `RenderFrame` 建议包含：
  - `camera: RenderCamera`
  - `lighting: RenderLightingRig`
  - `items: [RenderItem]`
  - `debugLines: RenderLineBatch?`（阶段 A 先留空，阶段 D 用）

### A3. RenderGatherSystem（桥接层）：World → RenderFrame

- **新增目录**：`GameEngine_Ver_1/Systems/`
- **新增系统**：`RenderGatherSystem`
  - 输入：`World`
  - 输出：`[RenderItem]`（由 `Transform + Renderable` 组合生成）
  - 初期不改 `Renderer`：仍用 `Renderer.drawFrame(camera:lighting:items:)`；只把 `Scene.renderItems` 的“手写数组”替换成“从 world gather”。

### A4. 选择 1 个最小 scene 先迁移验证

- 建议先迁移 `[.../Runtime/CubeDemoScene.swift](/Users/shaun/Library/Mobile%20Documents/com~apple~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/Runtime/CubeDemoScene.swift)`：只有 orbit camera + 1 个 cube，风险最低。
- `Nier2BScene` 暂时保持现状（相机/灯光/网格先不动），只为后续 B/C/D 铺路。

### A 阶段验收

- 代码结构中出现 `World/Systems/RenderFrame`，且至少一个 scene 能通过 RenderGatherSystem 产出 `items`，画面不回退。

---

## 阶段 B（相机系统化）：CameraEntity + CameraControllerSystem

### B1. 抽象相机的“输出”与“控制”

- **输出（渲染侧）**：继续用现有 `RenderCamera(viewMatrix:lens:)`（不动 Renderer）。
- **控制（交互/模式）**：把 `CubeDemoScene` 和 `Nier2BScene` 内重复的 orbit/roll/pan 输入映射，收敛到 `CameraControllerSystem`：
  - 复用现有算法（你现在在 `CubeDemoScene/Nier2BScene` 里已有成熟逻辑），目标是“把代码搬家”，不改变手感。

### B2. Camera 组件设计（建议 ECS-lite）

- `CameraLensComponent`：持有 `PerspectiveLens`（或将 lens 内联）。
- `OrbitRigComponent` / `FlyRigComponent` / `ThirdPersonRigComponent`：分别持有现有 state（target/distance/orientation 等），尽量用 struct。
- `ActiveCameraTag`：标记当前 active camera entity。
- `PointerCaptureIntentComponent`（可选）：由 CameraControllerSystem 写入，EngineRuntime 用它替代 `demoScene.wantsPointerLockedToCenter`。

### B3. 系统接线（最小改动路径）

- 在 `Scene.update(...)` 内部不再直接改 `OrbitCamera` 成员；而是：
  - 读取 input → 调用 `CameraControllerSystem.step(world:input:viewport:)` → 更新 active camera entity 的 rig 状态
  - 由 `CameraSystem`（或 controller 末尾）写出 `RenderCamera` 所需的 viewMatrix 到一个 `CameraOutputComponent`，或由 RenderGatherSystem/RenderFrameBuilder 读取 rig 计算。

### B4. 迁移顺序

- 先迁移 `CubeDemoScene`（Orbit only）。
- 再迁移 `Nier2BScene`：
  - 保留现有 `CameraMode`（orbit/fly/thirdPerson）行为
  - 将 `wantsPointerLockedToCenter` 迁移为 “从 world 的 pointerCaptureIntent 读”

### B 阶段验收

- orbit/fly/thirdPerson 三种模式切换行为不回退。
- `EngineRuntime` 不再依赖 scene 私有字段推导 pointer capture，而是读系统输出 intent（或 scene 返回 `FrameIntent`）。

---

## 阶段 C（灯光系统化）：LightComponents + LightingSystem

### C1. 把 `RenderLightingRig` 的来源从 Scene 私有常量变成 World 数据

当前 `CubeDemoScene/Nier2BScene` 都是：`private let lighting = RenderLightingRig.headlightPoint()`。

迁移后：

- world 中存在 `AmbientComponent`（强度）
- world 中存在若干 light entities（Directional/Point）
- 可选：`HeadlightComponent` 绑定在 active camera entity（或由 LightingSystem 读取 active camera 生成 headlight）

### C2. LightingSystem 输出对齐 Renderer 输入

- 仍输出 `RenderLightingRig`（避免修改 `LightingSystem.writeGPUUniforms(...)` 与 shader 协议）。
- 将 headlight 的“相机绑定”做成可配置（开关、颜色、强度、range）。

### C3. 迁移顺序

- 先实现 LightingSystem + 组件，但 scene 仍可 fallback 到原先 `RenderLightingRig`（双路并存）。
- 再将 `CubeDemoScene` 迁移到 World lights。
- 最后迁移 `Nier2BScene`。

### C 阶段验收

- 默认 headlight 视觉效果与现在一致。
- 增加/删除 world lights 不需要修改 Renderer。

---

## 阶段 D（网格系统化）：GridComponent + DebugDrawSystem（移除 Renderer 内固定网格）

### D1. 把“世界网格”从 Renderer 内固定 pass 移出

现状：`Renderer.drawFrame(...)` 内部固定 `makeWorldXYGridLineVertices()` 并绘制。

目标：

- Renderer 不再自己生成网格。
- 网格由 `GridComponent` 驱动，系统生成 line batch，Renderer 只负责画“传进来的 lines”。

### D2. DebugDraw 数据模型

- **新增公共类型**（避免依赖 Renderer 私有 `VertexPCN`）：
  - `RenderLineVertex`（position + color）
  - `RenderLineBatch`（[RenderLineVertex] + depthMode + maybe lineWidth/style）

Renderer 内部负责：

- 将 `RenderLineVertex` 转换/打包到 GPU（继续复用你现在的 dynamic ring-buffer 上传逻辑）。

### D3. GridComponent 与 GridSystem

- `GridComponent`：
  - plane：XY
  - halfExtent/spacing/majorEvery
  - colors（minor/major）
  - depthMode（正常深度测试 / overlay）
  - zOffset（避免 z-fighting）
- `GridDebugDrawSystem`：每帧生成 line batch（可缓存静态顶点，只在参数变化时重建）。

### D4. 迁移 Renderer：从“固定画网格”改为“画 frame.debugLines”

- `Renderer.drawFrame(...)` 接口演进建议：
  - 新增 `drawFrame(frame: RenderFrame)`（含 debugLines）
  - 保留旧接口做 wrapper（兼容现有调用）
- 网格 pass 的 depth state 由 `RenderLineBatch.depthMode` 决定，而不是 Renderer 硬编码。

### D 阶段验收

- 网格可开关/可配置，不改 Renderer 源码。
- 网格能正常被 mesh 遮挡（默认），也可切 overlay（debug）。
- 解决 z-fighting：可通过 `GridComponent.zOffset` 或专用 depth bias。

---

## 风险与控制

- **迁移期间双路并存**：RenderFrame/World 与旧的 scene 输出接口并存，逐个 scene 迁移，避免一次性大爆炸。
- **类型可见性**：避免把 Renderer 的私有顶点结构泄漏到外部；通过新增公共 `RenderLineVertex` 等桥接。
- **回归验证**：每阶段至少在 macOS 跑通：orbit 拖拽、fly pointer capture、thirdPerson 跟随、headlight、网格遮挡。

## 交付物（最终状态）

- EngineRuntime：调用 `world.stepSystems(...)` 产生 `RenderFrame`。
- Renderer：只消费 `RenderFrame`，不再内置网格。
- Scene：主要负责“搭建 world 初始 entities + gameplay rules”，而不是手写渲染/物理列表。

