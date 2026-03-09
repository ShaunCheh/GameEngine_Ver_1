---
name: fbx预览切lambert
overview: 将 FBX 预览网格从无光照顶点色渲染切换为 `litLambert`，以在现有灰色 albedo 基础上显示法线驱动的明暗起伏。保持当前导入、UI、材质和 skinned 逻辑不变，只做最小渲染切换与验证。
todos:
  - id: switch-fbx-preview-shading
    content: 将 `MotionEditorPhase1Runtime` 中 FBX preview item 的 shading 切换为 `litLambert`
    status: pending
  - id: verify-rigid-skinned-preview
    content: 验证 rigid 与 skinned FBX 预览都走通现有 Lambert 渲染路径
    status: pending
  - id: run-diagnostics
    content: 检查修改文件的 lints/构建诊断，确认没有引入新问题
    status: pending
isProject: false
---

# FBX 预览切换到 Lambert 明暗

## 目标

把 FBX 预览网格的 `RenderItem.shading` 从 `unlitVertexColor` 切换到 `litLambert`，让当前 FBX 预览在不引入材质贴图解析的前提下，先具备基础明暗起伏。

## 变更范围

- 修改 [GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift](GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift)
- 复用已有的 [GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift](GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift) `litLambert` 路径
- 继续使用 [GameEngine_Ver_1/SharedHost/Rendering/LightingSystem.swift](GameEngine_Ver_1/SharedHost/Rendering/LightingSystem.swift) 的 `RenderLightingRig.headlightPoint()`

## 实施步骤

1. 在 `MotionEditorPhase1Runtime.makeFrame()` 的 FBX preview items 构建处，将：

```1015:1018:GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
mesh: .fbxTemp(name: e.name),
// Use unlit first to validate geometry independent of normal mapping.
shading: .unlitVertexColor,
modelMatrix: m,
```

改为使用 `shading: .litLambert`。

1. 保持其余逻辑不变：

- 不改 `jointMatricesModel` 传递方式
- 不改 `skinningMode` / skinned mesh 选择逻辑
- 不改 outline、skeleton debug、mesh selection
- 不改 `AssetManager` 里统一灰色 albedo 的策略

1. 依赖现有渲染器分支完成受光：

- `Renderer` 已支持 `litLambert` 与 `pipelineLit` / `pipelineLitSkinned`
- `LightingSystem` 已提供默认相机头灯，所以无需新增灯光配置即可看到明暗变化

## 预期结果

- FBX 预览仍然是灰色模型，但不再是“纯平灰”；会出现基于法线与当前头灯的亮面/暗面变化
- rigid / skinned 预览都沿用同一 `litLambert` 路径
- 若法线本身有问题，切换后会更容易暴露异常，这是预期行为

## 验证

- 重新打开 FBX 面板并运行 `2A.fbx` 预览
- 旋转相机，确认模型表面亮暗随视角/头灯关系变化
- 切换 `Skinned Preview`，确认 skinned 模式下仍能正常显示
- 保持选中 mesh 时的红色 outline 仍正常工作
- 检查修改文件的 lint/编译诊断，确保没有新问题

## 风险

- 如果 FBX 法线质量较差，Lambert 会让分面或错误法线更明显
- 由于仍使用统一灰色 albedo，视觉提升主要体现在体积感，不会出现材质贴图细节

