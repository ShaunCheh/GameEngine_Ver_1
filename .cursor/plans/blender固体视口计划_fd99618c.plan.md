---
name: blender固体视口计划
overview: "基于当前渲染器、灯光系统和 MotionEditor 预览链路，分阶段实现类似 Blender `Viewport Shading: Solid` 的视口模式。先复用现有 `litLambert`、`normalDebug` 和 lighting preset 落成低风险版本，再逐步补 `solidFlat`、wire overlay、xray 和更高级的视口特效。"
todos:
  - id: phase1-solid-smooth
    content: 将现有 litLambert 语义包装为 Blender 风格的 Solid Smooth，并补 Backface Culling 选项
    status: pending
  - id: phase2-solid-flat
    content: 为 Solid Flat 设计并实现法线来源策略，优先评估 shader 路，再决定是否升级为 mesh 变体路
    status: pending
  - id: phase3-wire-xray
    content: 将 Wire Overlay 与 X-Ray 作为正交视口选项接入 RenderItem/Renderer，而不是混入主 shading 模式
    status: pending
  - id: phase4-advanced-solid
    content: 在基础视口模式稳定后，再扩展 MatCap、Cavity 和更完整的 color source
    status: pending
isProject: false
---

# Blender 风格 Solid 视口模式计划

## 目标

在当前代码架构上实现类似 Blender `Viewport Shading: Solid` 的视口模式族，优先满足“统一颜色 + 可读受光 + 可切换调试视图”的工作流，再逐步补齐 `solidFlat`、`wire overlay`、`xray`、`matcap`、`cavity` 等更重的视口能力。

## 现状

当前架构已经具备较好的基础：

- [GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift](GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift) 已有 `MeshShadingMode.unlitVertexColor`、`litLambert`、`normalDebug`
- [GameEngine_Ver_1/SharedHost/Rendering/Shaders.metal](GameEngine_Ver_1/SharedHost/Rendering/Shaders.metal) 已有 `fragment_lit`、`fragment_normal_debug`
- [GameEngine_Ver_1/SharedHost/Rendering/LightingSystem.swift](GameEngine_Ver_1/SharedHost/Rendering/LightingSystem.swift) 已支持 ambient、directional、point、headlight 和预览灯光预设
- [GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolState.swift](GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolState.swift) 与 [GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift](GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift) 已经打通了 `shading mode` 与 `lighting preset`

也就是说，`solidSmooth` 与 `normalDebug` 已经接近“可命名、可包装”的状态；真正复杂的是 `solidFlat`、`wire overlay`、`xray` 和更高级视口特效。

## 架构方向

```mermaid
flowchart LR
    toolState[MotionEditorToolState]
    panelMac[macOSPanel]
    panelIOS[iOSPanel]
    runtime[MotionEditorPhase1Runtime]
    renderFrame[RenderFrame/RenderItem]
    renderer[Renderer]
    shaders[Shaders.metal]
    assetMgr[AssetManager]
    meshExtract[FBXMeshExtractor]

    panelMac --> toolState
    panelIOS --> toolState
    toolState --> runtime
    runtime --> renderFrame
    renderFrame --> renderer
    renderer --> shaders
    meshExtract --> assetMgr
    assetMgr --> renderer
```



## 第一阶段：Solid Smooth 最小可用版

### 目标

把当前已有的 `litLambert + preview lighting + normalDebug` 包装成 Blender 风格的第一版 `Solid` 工作流，优先解决“可读、稳定、低风险”问题。

### 范围

- 复用现有 `litLambert` 作为 `solidSmooth`
- 保留 `unlit` 与 `normalDebug` 作为视口调试模式
- 新增 `backface culling` 开关
- 可选增加简单 `color source`，但先限制为 runtime tint，不进入 importer

### 主要改动文件

- [GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolState.swift](GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolState.swift)
  - 将现有 `FbxPreviewShadingMode` 语义调整为更接近 Blender 的命名
  - 新增 `backfaceCullingEnabled`
  - 若本阶段需要简单颜色模式，再新增 `colorSource`
- [GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolEvents.swift](GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolEvents.swift)
  - 为新参数补 commit 事件
- [GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorFbxImportPanelView_macOS.swift](GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorFbxImportPanelView_macOS.swift)
- [GameEngine_Ver_1/MotionEditorApp/UI/iOS/MotionEditorFbxImportPanelView_iOS.swift](GameEngine_Ver_1/MotionEditorApp/UI/iOS/MotionEditorFbxImportPanelView_iOS.swift)
  - 把当前 shading / lighting UI 整理成 Blender 风格 `Solid` 面板语义
  - 加入 `Backface Culling` 开关
- [GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift](GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift)
  - 继续作为视口参数 -> `RenderItem` / `RenderFrame` 的桥接层
  - 将 `solidSmooth` 映射到现有 `litLambert`
- [GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift](GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift)
  - 让 cull mode 从全局固定 `.back` 变成 per-item 可配置项
- [GameEngine_Ver_1/SharedHost/Rendering/RenderFrame.swift](GameEngine_Ver_1/SharedHost/Rendering/RenderFrame.swift)
  - 若需要，把 `backfaceCullingEnabled` 之类的显示参数挂到 `RenderItem`

### 实施步骤

1. 重新整理视口模式语义

- 把当前 FBX 预览模式调整为更稳定的用户语义，例如：`Solid Smooth`、`Unlit`、`Normals`
- 保持内部仍可映射到 `MeshShadingMode.litLambert` / `.unlitVertexColor` / `.normalDebug`

1. 增加 `backface culling` 开关

- 在 `ToolState`、面板 UI、runtime 中接入
- 在 `Renderer` 的主 mesh draw 前按 item 切换 `setCullMode(.back/.none)`

1. 可选增加简单颜色来源

- 如果本阶段要补“像 Blender 的单色 / 对象色”，优先做 runtime tint
- 不进入 FBX importer 和 `AssetManager` 底层数据链

### 验证

- `Solid Smooth` 下 FBX / GLB 都能稳定显示
- `Normals` 模式可直观看出法线方向
- `Backface Culling` 开关能立即影响显示结果

## 第二阶段：Solid Flat

### 目标

补上 Blender `Solid` 模式里很关键的 `Flat` 变体。

### 风险点

当前主链路只有一套 normal 数据，`MeshShadingMode` 目前更像 shader choice，不承担“法线来源”的语义；而 `solidFlat` 实际上会影响法线生成和 mesh GPU 变体。

### 主要改动文件

- [GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift](GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift)
  - 需要明确 `solidFlat` 是 shader 路还是 mesh 变体路
- [GameEngine_Ver_1/SharedHost/Assets/AssetManager.swift](GameEngine_Ver_1/SharedHost/Assets/AssetManager.swift)
  - 若采用 mesh 变体路，需要扩展 `MeshGPUVariant`
- [GameEngine_Ver_1/SharedHost/Importers/FBX/FBXMeshExtractor.swift](GameEngine_Ver_1/SharedHost/Importers/FBX/FBXMeshExtractor.swift)
  - 可复用已有 `computeFlatNormals(...)`
- [GameEngine_Ver_1/SharedHost/Rendering/Shaders.metal](GameEngine_Ver_1/SharedHost/Rendering/Shaders.metal)
  - 若采用 shader 路，需要新增对应 flat 受光逻辑
- [GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift](GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift)
  - 将 `solidFlat` 正确映射到底层实现

### 推荐策略

优先评估两条方案：

- 方案 A：shader 路
  - 复用现有 mesh 数据，在 shader 中构造 flat 风格
  - 优点：改动集中在 renderer/shader
  - 缺点：效果和真正 per-face normal 不一定完全一致
- 方案 B：mesh 变体路
  - 为 rigid/skinned mesh 生成 flat normal 版本
  - 优点：语义更正确
  - 缺点：会扩大 `AssetManager`、mesh upload、importer 的改动面

推荐默认优先方案 A 做验证，若效果不足，再升级到方案 B。

### 验证

- `Solid Flat` 与 `Solid Smooth` 在同一模型上有稳定、可预期的视觉差异
- FBX 与 GLB 行为一致

## 第三阶段：Wire Overlay 与 X-Ray

### 目标

补齐 Blender Solid 模式中最常用的正交视口选项，而不污染主 shading enum。

### 主要改动文件

- [GameEngine_Ver_1/SharedHost/Rendering/RenderFrame.swift](GameEngine_Ver_1/SharedHost/Rendering/RenderFrame.swift)
  - 为 `RenderItem` 或新的 draw-style 挂接 `wireOverlayEnabled`、`xrayEnabled`
- [GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift](GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift)
  - `wire overlay` 走独立 overlay pass 或几何线框 pass
  - `xray` 走单独的透明 mesh depth/blend 策略
- [GameEngine_Ver_1/SharedHost/Rendering/Shaders.metal](GameEngine_Ver_1/SharedHost/Rendering/Shaders.metal)
  - 如 `xray` 需要 alpha 输出或特殊调制，则在这里补 shader 分支
- [GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolState.swift](GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolState.swift)
- [GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorFbxImportPanelView_macOS.swift](GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorFbxImportPanelView_macOS.swift)
- [GameEngine_Ver_1/MotionEditorApp/UI/iOS/MotionEditorFbxImportPanelView_iOS.swift](GameEngine_Ver_1/MotionEditorApp/UI/iOS/MotionEditorFbxImportPanelView_iOS.swift)
  - 暴露 `Wire Overlay` 和 `X-Ray` 视口选项

### 注意

- `RenderOutlineRequest` 不能直接当 wireframe 用，它是 screen-space silhouette outline
- `xray` 本质是深度/混合/pass 顺序问题，不宜塞回 `MeshShadingMode`

### 验证

- `Wire Overlay` 能正确叠加在 `Solid` 上，不替代主 shading
- `X-Ray` 能在复杂 mesh 上保持可读，不破坏选中 outline 和 gizmo

## 第四阶段：高级视口特效

### 目标

向 Blender 更完整的 `Solid` 体验靠拢。

### 候选能力

- `MatCap`
- `Cavity`
- 更丰富的 `color source`
- 选中/悬停对象的更细粒度视口调制

### 主要改动文件

- [GameEngine_Ver_1/SharedHost/Rendering/Shaders.metal](GameEngine_Ver_1/SharedHost/Rendering/Shaders.metal)
  - 新增 `matcap` / `cavity` shader 分支
- [GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift](GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift)
  - 增加 matcap texture/sampler 等 GPU 资源绑定
- [GameEngine_Ver_1/SharedHost/Assets/AssetManager.swift](GameEngine_Ver_1/SharedHost/Assets/AssetManager.swift)
  - 若 matcap 纹理要走资产层缓存，则在这里补资源管理

### 注意

这一阶段不适合先做，因为当前仓库还没有现成 curvature/AO 级数据输入，`cavity` 需要额外定义实现方式。

## 设计建议

### 短期

继续沿用现有 `FbxPreviewShadingMode` / `FbxPreviewLightingPreset`，先快速落地前两阶段。

### 中期

考虑把这些零散参数收敛成一个显示配置结构，例如：

- `FbxPreviewDisplayOptions`
- renderer 侧对应 `RenderMeshAppearance` 或 `RenderMeshDrawStyle`

建议字段：

- `surfaceMode`
- `lightingPreset`
- `colorSource`
- `backfaceCullingEnabled`
- `wireOverlayEnabled`
- `xrayEnabled`

这样后续继续加 Blender 风格视口参数时，不会把所有语义都硬塞进 `MeshShadingMode`。

## 推荐实施顺序

1. 第一阶段：`Solid Smooth`、`Normals`、`Backface Culling`
2. 第二阶段：`Solid Flat`
3. 第三阶段：`Wire Overlay`、`X-Ray`
4. 第四阶段：`MatCap`、`Cavity`

## 本次计划的关键取舍

- 先复用现有 `litLambert + lighting preset + normalDebug`，因为这是最低风险、收益最高的路径
- 不在第一阶段就把 `wire/xray` 混进主 shading enum
- 不在第一阶段就做 `matcap/cavity`，因为这类能力对 shader、资源和额外数据的要求明显更高

