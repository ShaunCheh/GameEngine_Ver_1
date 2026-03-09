20260309_115833_blender_solid_phase1_solid_smooth_and_backface_culling

## 目的

落实 Blender 风格 `Solid` 视口模式的第一阶段，让 FBX 预览具备更接近 DCC 视口的基础语义与控制项：

- 将原本偏实现细节的 `Lit` 语义收敛为用户可理解的 `Solid Smooth`
- 保留 `Unlit` 与 `Normals` 两个调试视图
- 新增 `Backface Culling` 开关，让视口能像 Blender 一样切换双面显示

这次修改不进入 `Solid Flat`、`Wire Overlay`、`X-Ray`、`MatCap`、`Cavity`，只完成第一阶段的低风险闭环。

---

## 修改概览

- 修改文件：
  - `GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolEvents.swift`
  - `GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolState.swift`
  - `GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorFbxImportPanelView_macOS.swift`
  - `GameEngine_Ver_1/MotionEditorApp/UI/iOS/MotionEditorFbxImportPanelView_iOS.swift`
  - `GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift`
  - `GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift`

- 本次完成内容：
  - FBX 预览 shading 语义调整为 `Solid Smooth / Unlit / Normals`
  - ToolState / ToolEvent / 面板 UI / Runtime 的状态流同步更新
  - `RenderItem` 新增 `backfaceCullingEnabled`
  - `Renderer` 从全局固定 `.back` 改为 per-item 背面剔除控制

---

## 修改 1：FBX 预览 shading 语义从实现命名切换到 Blender 风格命名

### 修改前

说明：修改前 `ToolState` 里的 shading mode 更偏底层实现命名，直接暴露了 `litLambert` 和 `unlitVertexColor`。

```swift
// File: GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolState.swift
// Function area: FbxPreviewShadingMode
// Purpose (before): 直接使用渲染实现命名，不是 Blender 风格的视口语义
enum FbxPreviewShadingMode: String, Equatable, CaseIterable {
    case unlitVertexColor
    case litLambert
    case normalDebug
}
```

### 修改后

说明：修改后 `ToolState` 把用户语义收敛成 Blender 风格的第一阶段命名：`solidSmooth / unlit / normalDebug`。

```swift
// File: GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolState.swift
// Function area: FbxPreviewShadingMode
// Purpose (after): 用更接近 Blender Solid 工作流的命名承接视口模式
enum FbxPreviewShadingMode: String, Equatable, CaseIterable {
    case solidSmooth
    case unlit
    case normalDebug
}
```

---

## 修改 2：新增 Backface Culling 状态与事件

### 修改前

说明：修改前没有独立的 FBX 预览背面剔除状态；renderer 侧固定用 `.back`，面板也没有开关。

```swift
// File: GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolEvents.swift
// Enum: MotionEditorToolEvent
// Purpose (before): FBX 预览只支持 scale / skinned / test pose / shading / lighting 提交
case fbxPreviewScaleCommit
case fbxPreviewSkinnedEnabledCommit
case fbxPreviewAutoTestPoseEnabledCommit
case fbxPreviewShadingModeCommit
case fbxPreviewLightingPresetCommit
```

### 修改后

说明：新增 `fbxPreviewBackfaceCullingCommit`，并在 `ToolState` 中加入背面剔除状态和 observer。

```swift
// File: GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolEvents.swift
// Enum: MotionEditorToolEvent
// Purpose (after): 为 FBX 预览新增 Backface Culling 提交事件
case fbxPreviewBackfaceCullingCommit
```

```swift
// File: GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolState.swift
// Function area: FBX preview backface culling
// Purpose (after): 为 FBX 预览增加背面剔除状态，供面板和 Runtime 统一消费
private var fbxPreviewBackfaceCullingEnabled: Bool = true

var onFbxPreviewBackfaceCullingEnabledChanged: ((Bool) -> Void)?

func getFbxPreviewBackfaceCullingEnabled() -> Bool {
    lock.lock(); defer { lock.unlock() }
    return fbxPreviewBackfaceCullingEnabled
}

func setFbxPreviewBackfaceCullingEnabled(_ on: Bool) {
    let changed: Bool = {
        lock.lock(); defer { lock.unlock() }
        if fbxPreviewBackfaceCullingEnabled == on { return false }
        fbxPreviewBackfaceCullingEnabled = on
        return true
    }()
    if changed { onFbxPreviewBackfaceCullingEnabledChanged?(on) }
}
```

---

## 修改 3：macOS / iOS 面板接入 Blender 风格阶段一控件

### macOS 修改前

说明：修改前 FBX 面板只有 `Skinned Preview`、`Test Pose`、`Shading`、`Lighting` 控件，且 shading 选项显示为 `Unlit / Lit / Normal Debug`。

```swift
// File: GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorFbxImportPanelView_macOS.swift
// Function: buildUI()
// Purpose (before): 面板还没有 Blender 风格的 Solid Smooth 命名和 Backface Culling 开关
let togglesRow = NSStackView(views: [skinnedCheck, testPoseCheck])
shadingPopup.addItems(withTitles: ["Unlit", "Lit", "Normal Debug"])
```

### macOS 修改后

说明：加入 `Backface Culling` 开关，并把 shading 选项命名改成 `Solid Smooth / Unlit / Normals`。

```swift
// File: GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorFbxImportPanelView_macOS.swift
// Function: buildUI()
// Purpose (after): 面板第一阶段对齐 Blender Solid 视口的基础控制项
private let cullingCheck = NSButton(checkboxWithTitle: "Backface Culling", target: nil, action: nil)

let togglesRow = NSStackView(views: [skinnedCheck, testPoseCheck, cullingCheck])
shadingPopup.addItems(withTitles: ["Solid Smooth", "Unlit", "Normals"])
```

```swift
// File: GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorFbxImportPanelView_macOS.swift
// Function: onBackfaceCullingToggled()
// Purpose: 将面板中的背面剔除切换提交到 ToolState / Runtime
@objc private func onBackfaceCullingToggled() {
    let on = (cullingCheck.state == .on)
    tools.setFbxPreviewBackfaceCullingEnabled(on)
    tools.enqueue(.fbxPreviewBackfaceCullingCommit)
    statusLabel.stringValue = on ? "Backface culling enabled." : "Backface culling disabled."
}
```

### iOS 修改后

说明：iOS 面板同步加入 `Backface Culling` 行，并保持与 macOS 一致的 shading 语义。

```swift
// File: GameEngine_Ver_1/MotionEditorApp/UI/iOS/MotionEditorFbxImportPanelView_iOS.swift
// Function: buildUI()
// Purpose (after): iOS 面板与 macOS 面板对齐，支持第一阶段 Solid 视口控制
private let cullingLabel = UILabel()
private let cullingSwitch = UISwitch()
private let shadingControl = UISegmentedControl(items: ["Solid", "Unlit", "Normals"])
```

---

## 修改 4：Runtime 使用 Blender 风格 Solid 语义，并接入 backface culling

### 修改前

说明：修改前 FBX 预览 runtime 仍缓存旧的 `litLambert` 语义，也没有背面剔除状态。

```swift
// File: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Function area: FBX preview runtime cache
// Purpose (before): runtime 只缓存 shading / lighting，没有 backface culling
private var fbxPreviewShadingMode: MotionEditorToolState.FbxPreviewShadingMode = .litLambert
private var fbxPreviewLightingPreset: MotionEditorToolState.FbxPreviewLightingPreset = .boostedHeadlight
```

### 修改后

说明：runtime 默认使用 `solidSmooth`，并新增 `fbxPreviewBackfaceCullingEnabled` 缓存；FBX 预览 `RenderItem` 会显式传递这个开关。

```swift
// File: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Function area: FBX preview runtime cache
// Purpose (after): 运行时缓存 Solid 第一阶段语义和背面剔除开关
private var fbxPreviewShadingMode: MotionEditorToolState.FbxPreviewShadingMode = .solidSmooth
private var fbxPreviewLightingPreset: MotionEditorToolState.FbxPreviewLightingPreset = .boostedHeadlight
private var fbxPreviewBackfaceCullingEnabled: Bool = true
```

```swift
// File: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Function: fbxPreviewMeshShadingMode()
// Purpose: 将 Blender 风格 Solid 语义映射回当前 renderer 的 MeshShadingMode
private func fbxPreviewMeshShadingMode() -> MeshShadingMode {
    switch fbxPreviewShadingMode {
    case .solidSmooth:
        return .litLambert
    case .unlit:
        return .unlitVertexColor
    case .normalDebug:
        return .normalDebug
    }
}
```

```swift
// File: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Function: makeFrame(viewportLayout:skeletonStyleMode:)
// Purpose: 将背面剔除配置真正传给 FBX 预览 RenderItem
RenderItem(
    mesh: .fbxTemp(name: e.name),
    shading: fbxPreviewMeshShadingMode(),
    modelMatrix: m,
    backfaceCullingEnabled: fbxPreviewBackfaceCullingEnabled,
    skinningMode: .none,
    jointMatricesModel: palette,
    debugDrawAxes: (i == 0),
    debugDrawSkeleton: false
)
```

---

## 修改 5：Renderer 从全局固定 `.back` 改为 per-item 背面剔除

### 修改前

说明：修改前 `RenderItem` 没有 culling 配置，renderer 只能全局固定使用 `.back`。

```swift
// File: GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift
// Struct: RenderItem
// Purpose (before): RenderItem 不携带背面剔除信息
struct RenderItem {
    var mesh: RenderMeshResource
    var shading: MeshShadingMode
    var modelMatrix: simd_float4x4
    var skinningMode: RenderSkinningMode
    var jointMatricesModel: [simd_float4x4]?
}
```

### 修改后

说明：`RenderItem` 现在显式携带 `backfaceCullingEnabled`，renderer 在每个 item draw 前根据这个开关设置 cull mode。

```swift
// File: GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift
// Struct: RenderItem
// Purpose (after): 支持 per-item 背面剔除控制，供视口模式切换使用
struct RenderItem {
    var mesh: RenderMeshResource
    var shading: MeshShadingMode
    var modelMatrix: simd_float4x4
    /// When true, discard back-facing triangles for the main mesh draw.
    var backfaceCullingEnabled: Bool
    var skinningMode: RenderSkinningMode
    var jointMatricesModel: [simd_float4x4]?
}
```

```swift
// File: GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift
// Function: drawRectPass(...)
// Purpose: 在每个 RenderItem 绘制前根据 item 配置设置 cull mode
let viewModel = passCamera.viewMatrix * item.modelMatrix
let mvp = proj * viewModel
enc.setCullMode(item.backfaceCullingEnabled ? .back : .none)
```

---

## 结果

本次第一阶段实施后，FBX 预览具备以下新行为：

- 面板中的 `Lit` 正式替换为 Blender 风格的 `Solid Smooth`
- 视口模式现在是：
  - `Solid Smooth`
  - `Unlit`
  - `Normals`
- 增加了 `Backface Culling` 开关
- 背面剔除不再是 renderer 全局硬编码，而是 FBX 预览 item 的可配置选项
- 导入日志会记录当前 `shading / lighting / backfaceCulling` 配置

---

## 验证

- 已对本次修改涉及文件运行 `ReadLints`
- 未发现新增诊断问题
- 本次记录未包含原始 gif diff，仅通过代码块如实说明修改前后情况
