20260309_105840_fbx_preview_switch_to_lit_lambert

## 目的

让 MotionEditor 的 FBX 预览从“纯灰无光照显示”切换为“灰色 Lambert 受光显示”，在不改材质链路、不改导入器的前提下，先把模型的明暗起伏显示出来。

---

## 修改概览

- 修改文件：`GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift`
- 修改函数：`makeFrame(viewportLayout:skeletonStyleMode:)`
- 修改范围：仅调整 FBX preview `RenderItem` 的 `shading` 配置，以及与之对应的注释
- 保持不变：
  - `AssetManager` 里的 FBX 临时 mesh 仍然使用统一灰色 albedo
  - 现有 `RenderLightingRig.headlightPoint()` 灯光方案不变
  - `Skinned Preview`、outline、mesh selection、skeleton debug 逻辑不变

---

## 修改前

说明：修改前 FBX 预览固定走 `unlitVertexColor`，即使顶点数据里有法线，也不会参与光照计算，因此视觉上更接近“纯灰剪影/轮廓感”。

```swift
// File: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Function: makeFrame(viewportLayout:skeletonStyleMode:)
// Purpose (before): FBX preview 使用无光照顶点色渲染，只验证几何是否正确显示
items.append(
    RenderItem(
        mesh: .fbxTemp(name: e.name),
        // Use unlit first to validate geometry independent of normal mapping.
        shading: .unlitVertexColor,
        modelMatrix: m,
        skinningMode: .none,
        jointMatricesModel: palette,
        debugDrawAxes: (i == 0),
        debugDrawSkeleton: false
    )
)
```

---

## 修改后

说明：修改后 FBX 预览改走 `litLambert`。由于当前 FBX 临时 mesh 仍使用统一灰色 albedo，所以结果会是“灰色模型 + 法线驱动的明暗起伏”。

```swift
// File: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Function: makeFrame(viewportLayout:skeletonStyleMode:)
// Purpose (after): FBX preview 使用 Lambert 光照，保留灰色调试 albedo，同时显示表面明暗变化
items.append(
    RenderItem(
        mesh: .fbxTemp(name: e.name),
        // Use Lambert lighting so the preview keeps its neutral gray debug albedo
        // while showing normal-driven surface shading.
        shading: .litLambert,
        modelMatrix: m,
        skinningMode: .none,
        jointMatricesModel: palette,
        debugDrawAxes: (i == 0),
        debugDrawSkeleton: false
    )
)
```

---

## 影响说明

### 渲染表现

- 预览 mesh 不再是纯 `unlit` 的平灰显示
- 模型表面会根据法线和当前头灯出现亮面、暗面和转折
- 如果 FBX 法线本身有问题，切换到 Lambert 后会更容易暴露异常

### 架构层面

- 这次没有引入新的 UI 开关
- 没有新增 shading mode 状态或工具事件
- 没有修改 `Renderer`、`LightingSystem`、`AssetManager` 的接口
- 属于最小改动：只切换了运行时组装 `RenderItem` 时的着色模式

---

## 关联说明

虽然本次只改了 `MotionEditorPhase1Runtime`，但实际生效依赖的是项目里已经存在的 Lambert 渲染通路：

- 灯光来源：`GameEngine_Ver_1/SharedHost/Rendering/LightingSystem.swift`
- 渲染分支：`GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift`

本次没有改动上述文件，只是让 FBX 预览开始使用已有的 `litLambert` 能力。

---

## 验证情况

- 已检查本次修改对应文件：`GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift`
- `ReadLints` 未发现新增诊断问题
- 本记录未包含原始 gif diff，仅如实记录代码前后变化
