---
name: matcap详细计划
overview: 为当前 Swift/Metal 渲染链路增加一个最小可用版 MatCap 模式：作为通用 `MeshShadingMode` 落地到 `Renderer`/`Shaders`，先接 MotionEditor 的 FBX 预览 UI，并使用单张默认 bundled MatCap 贴图。
todos:
  - id: add-matcap-enums
    content: 扩展 `FbxPreviewShadingMode` 与 `MeshShadingMode`，把 MatCap 接进 runtime 映射
    status: completed
  - id: wire-matcap-ui
    content: 在 macOS/iOS FBX 预览面板的 `Shading` 控件中加入 `MatCap` 选项
    status: completed
  - id: add-matcap-renderer
    content: 在 `Renderer` 中新增 MatCap pipeline、默认贴图加载与绘制分支
    status: completed
  - id: add-matcap-shader
    content: 在 `Shaders.metal` 中实现 `fragment_matcap`，基于 `normalVS` 采样 MatCap 贴图
    status: completed
  - id: verify-matcap-mvp
    content: 验证 FBX 预览、skinned preview、backface culling 和其他 shading 模式切换不回归
    status: completed
isProject: false
---

# MatCap 最小可用版计划

## 目标

在不改 importer、顶点格式和现有灯光系统结构的前提下，为当前渲染器增加一个新的 `MatCap` 显示模式：

- 架构上作为通用 mesh shading 能力存在
- 第一落地点是 MotionEditor 的 FBX 预览面板
- 先只支持一张默认 bundled MatCap 贴图，不做 preset 切换
- rigid / skinned 两条渲染路径都能工作

## 现状依据

当前渲染链路已经具备 MatCap 所需的关键输入：`Renderer` 用 `MeshShadingMode` 选 pipeline，而 `Shaders.metal` 的 lit 顶点阶段已经产出 `view-space normal`。

关键现状：

- [GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift](/Users/shaun/Library/Mobile Documents/com~~apple~~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift)
  - 已有 `MeshShadingMode`，适合直接新增 `.matcap`
  - 已有 rigid/skinned 分流和对应 pipeline 初始化模式
- [GameEngine_Ver_1/SharedHost/Rendering/Shaders.metal](/Users/shaun/Library/Mobile Documents/com~~apple~~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/SharedHost/Rendering/Shaders.metal)
  - `VertexOutLit` 已提供 `normalVS`，足够用于 MatCap 贴图采样
- [GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolState.swift](/Users/shaun/Library/Mobile Documents/com~~apple~~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolState.swift)
  - `FbxPreviewShadingMode` 已经是统一枚举值，不需要新增事件机制
- [GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift](/Users/shaun/Library/Mobile Documents/com~~apple~~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift)
  - `fbxPreviewMeshShadingMode()` 已负责把 UI 语义映射到底层 renderer shading
- [GameEngine_Ver_1/SharedHost/Assets/AssetManager.swift](/Users/shaun/Library/Mobile Documents/com~~apple~~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/SharedHost/Assets/AssetManager.swift)
  - 已有 `getOrLoadBlob(name:ext:)` 可复用做 bundled MatCap 资源定位，但目前还没有通用 `MTLTexture` 缓存层

关键代码依据：

```107:116:GameEngine_Ver_1/SharedHost/Rendering/Shaders.metal
vertex VertexOutLit vertex_lit(VertexInLit in [[stage_in]],
                               constant MeshUniformsLit& u [[buffer(1)]])
{
    VertexOutLit out;
    const float4 posMS = float4(in.position, 1.0);
    out.position = u.mvp * posMS;
    out.albedo = in.albedo;
    out.posVS = (u.modelView * posMS).xyz;
    out.normalVS = normalize(u.normalMatrix * in.normal);
    return out;
}
```

```183:193:GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
private func fbxPreviewMeshShadingMode() -> MeshShadingMode {
    switch fbxPreviewShadingMode {
    case .solidSmooth:
        return .litLambert
    case .solidFlat:
        return .flatLambert
    case .unlit:
        return .unlitVertexColor
    case .normalDebug:
        return .normalDebug
    }
}
```

## 设计决策

### 决策 1：MatCap 作为新的 `MeshShadingMode`

不新增独立 pass，也不复用 `lightingPreset`。直接新增一个 `.matcap` shading case，使其和 `litLambert / flatLambert / unlitVertexColor / normalDebug` 平级。

原因：

- 与当前 `Renderer` 的 pipeline 选择模型一致
- runtime 映射清晰，改动集中
- 不会把“无场景光照但有体积感”的语义混进 `lightingPreset`

### 决策 2：先做单张默认 MatCap 贴图

第一版不做 MatCap preset、强度、旋转等参数，只做一张默认 bundled texture。

原因：

- 符合你选定的最小可用范围
- 避免现在就扩 `ToolState` 模型和 UI 控件
- 避免过早把 texture 资源系统做成复杂配置系统

### 决策 3：Shader 直接基于 `normalVS` 采样

fragment 使用 `normalize(in.normalVS)` 生成 MatCap UV；第一版不额外引入 `reflection vector` 或 viewDir 变体。

原因：

- 与当前顶点输出最贴合
- 改动小，容易验证
- 对 rigid / skinned 两条路径天然一致

## 实施步骤

### 第一步：扩展 shading 枚举与 MotionEditor 语义映射

修改文件：

- [GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift](/Users/shaun/Library/Mobile Documents/com~~apple~~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift)
- [GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolState.swift](/Users/shaun/Library/Mobile Documents/com~~apple~~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolState.swift)
- [GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift](/Users/shaun/Library/Mobile Documents/com~~apple~~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift)

动作：

- 给 `MeshShadingMode` 增加 `.matcap`
- 给 `FbxPreviewShadingMode` 增加 `.matcap`
- 在 `fbxPreviewMeshShadingMode()` 中增加 `.matcap -> .matcap` 的映射
- 检查所有基于 shading 的辅助判断是否覆盖 `.matcap`

重点检查：

- `Renderer` 中“哪些模式需要 lighting uniform / 额外资源”的判断逻辑要统一复核，不只改 `switch item.shading`

### 第二步：在 MotionEditor 面板接入最小 UI

修改文件：

- [GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorFbxImportPanelView_macOS.swift](/Users/shaun/Library/Mobile Documents/com~~apple~~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorFbxImportPanelView_macOS.swift)
- [GameEngine_Ver_1/MotionEditorApp/UI/iOS/MotionEditorFbxImportPanelView_iOS.swift](/Users/shaun/Library/Mobile Documents/com~~apple~~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/MotionEditorApp/UI/iOS/MotionEditorFbxImportPanelView_iOS.swift)

动作：

- 在现有 `Shading` 控件中新增 `MatCap` 选项，不新增新行或 toggle
- 更新 macOS popup 的 title 列表和 index -> enum 映射
- 更新 iOS segmented control 的 item 列表和 index -> enum 映射
- 更新 `setShadingUI(...)` 的反向映射

建议顺序：

- `Smooth`
- `Flat`
- `Unlit`
- `MatCap`
- `Normals`

说明：

- 这是对现有 UI 最小侵入的方案
- iOS 五段 segmented control 会更挤，但在“最小可用版”范围内可接受

### 第三步：在 Renderer 中新增 MatCap pipeline 与资源绑定

修改文件：

- [GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift](/Users/shaun/Library/Mobile Documents/com~~apple~~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift)
- [GameEngine_Ver_1/SharedHost/Assets/AssetManager.swift](/Users/shaun/Library/Mobile Documents/com~~apple~~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/SharedHost/Assets/AssetManager.swift)

动作：

- 在 `Renderer` 中新增：
  - `pipelineMatcap`
  - `pipelineMatcapSkinned`
  - 一个默认 `matcapTexture`
  - 一个 `sampler`（若现有 sampler 不适合复用）
- 在 `Renderer.init(...)` 中初始化这两个 pipeline
- 在主 mesh draw 的 `switch item.shading` 中新增 `.matcap` 分支：
  - rigid 走 `vertex_lit + fragment_matcap`
  - skinned 走 `vertex_lit_skinned + fragment_matcap`
  - 绑定 `MeshUniformsLit`
  - 如为 skinned，继续绑定 `jointMatrices`
  - 绑定 `matcapTexture` 和 sampler

资源策略：

- 第一版优先复用 `AssetManager.getOrLoadBlob(name:ext:)` 找到 bundled PNG/JPG
- 由 `Renderer` 用 `MTKTextureLoader` 转成 `MTLTexture`
- 不在这一步就做完整 texture cache；等进入“多 preset”阶段再把纹理缓存正式下沉到 `AssetManager`

前置注意：

- 需要确认 MatCap 贴图放置位置能被现有 `BundleAssetLocator` 找到；若默认搜索目录不包含该路径，需要同步调整资源放置位置或扩展 locator

### 第四步：在 `Shaders.metal` 中实现 `fragment_matcap`

修改文件：

- [GameEngine_Ver_1/SharedHost/Rendering/Shaders.metal](/Users/shaun/Library/Mobile Documents/com~~apple~~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/SharedHost/Rendering/Shaders.metal)

动作：

- 新增 `fragment_matcap`
- 输入继续使用 `VertexOutLit`
- 使用 `normalize(in.normalVS)` 生成 MatCap 采样 UV
- 采样 `texture2d<float>` + `sampler`
- 输出固定不依赖 `LightingUniforms`

第一版采样逻辑建议：

```metal
float3 n = normalize(in.normalVS);
float2 uv = n.xy * 0.5 + 0.5;
uv.y = 1.0 - uv.y;
float3 rgb = matcapTex.sample(matcapSampler, uv).rgb;
return float4(rgb, 1.0);
```

说明：

- `uv.y` 翻转需要按最终贴图方向验证
- 第一版建议不乘 `lighting`，也不叠 ambient
- 是否乘 `in.albedo` 作为 tint 可留到第二轮评估；最小可用版先直接显示 MatCap 颜色更容易判断效果

### 第五步：验证与回归检查

验证点：

- FBX 预览切到 `MatCap` 后，显示不受 `lightingPreset` 变化影响
- `Backface Culling` 开关对 `MatCap` 仍然生效
- `Skinned Preview` 打开时，MatCap 在 skinned mesh 上正常显示
- `Solid Smooth / Solid Flat / Unlit / MatCap / Normals` 五种模式之间切换稳定
- 不影响现有 `litLambert / flatLambert / normalDebug` 路径

静态检查：

- 对新增或修改的 Swift/Metal 文件跑诊断
- 重点确认 `Renderer` 里与 shading 相关的所有 `switch` 和“needs extra binding”逻辑都已覆盖 `.matcap`

## 风险与后续扩展

### 当前阶段风险

- iOS 五项 segmented control 可能较拥挤，但不影响 MVP 实现
- MatCap 贴图方向可能需要一次 `uv.y` 调整
- 若默认 MatCap 资源路径不在现有 locator 搜索范围内，需要补资源定位
- 若法线本身异常，MatCap 会比 Lambert 更明显地暴露问题

### 后续自然扩展

第一版完成后，可自然扩到：

- `matcapPreset` 状态和 UI 切换
- 将纹理缓存正式下沉到 `AssetManager`
- MatCap tint/strength
- MatCap 与 `Unlit` / `Solid` 模式的更细语义分层

```mermaid
flowchart LR
    ui[MotionEditorPanel]
    toolState[ToolState]
    runtime[Phase1Runtime]
    renderItem[RenderItem.shading]
    renderer[Renderer]
    shader[fragment_matcap]
    texture[DefaultMatcapTexture]

    ui --> toolState
    toolState --> runtime
    runtime --> renderItem
    renderItem --> renderer
    renderer --> shader
    texture --> shader
```



