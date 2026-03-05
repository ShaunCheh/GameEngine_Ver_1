20260305_185338_motioneditor_fbx_panel_mesh_list_and_screen_outline

## 目标

在 MotionEditor 左上角的 FBX 面板中：

- 显示**已加载 mesh 列表**（可点击、可高亮选中态）
- 点击某行后，对应 mesh 在画面中显示**红色屏幕空间描边**（2px，**穿透遮挡**，不是 3D 物理线框）

## 修改前（行为）

- FBX 预览只负责把 mesh 渲染出来（以及现有的 skeleton debug），**没有 mesh 列表 UI**。
- “选中 mesh”的概念仅用于导入后日志/兼容字段：Runtime 会选一个 mesh（通常是 tri 数最大的）作为 `selectedPreviewIndex` 写日志，但**UI 侧无法切换**。
- 渲染侧没有“屏幕空间 outline”通道：不存在 mask pass / fullscreen outline pass。

## 修改后（行为）

- 导入完成后，Runtime 把 `fbxPreviewMeshes` 汇总成 `ToolState` 的 `fbxPreviewMeshList`，iOS/macOS 面板各自用原生列表控件展示。
- 点击列表某行：
  - UI 将选中态写入 `ToolState.setFbxPreviewSelectedMeshIndex(_:)`
  - 同时 enqueue `ToolEvent.fbxPreviewSelectMesh(index:)`
  - Runtime 消费事件后更新 `fbxPreviewSelectedMeshIndex`，并在每帧生成 `RenderFrame.outline`
- Renderer 在主 3D pass 前先跑一次**mask pass**到 `Outline.Mask.RGBA8`，然后在 3D 绘制完成后、UI overlay 绘制前执行**fullscreen outline pass**，输出红色 2px 描边；由于不使用深度测试，因此描边**穿透遮挡**。

## 关键改动（按文件）

### 1) ToolEvent：新增“选择 mesh”事件

```swift
// Path: GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolEvents.swift
// Purpose: FBX 面板点击列表行 -> 发送选择事件给 Runtime 消费
enum MotionEditorToolEvent: Equatable {
    // Before: 只有 fbxImportRunA2_2A / clearLog / scaleCommit
    // After:
    case fbxPreviewSelectMesh(index: Int)
}
```

### 2) ToolState：新增 mesh 列表与选中态（含 UI 回调）

```swift
// Path: GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolState.swift
// Purpose: ToolState 持有 mesh list + selected index，并提供 UI 回调
final class MotionEditorToolState {
    // After:
    struct FbxPreviewMeshListItem: Equatable {
        var index: Int
        var resourceName: String
        var displayName: String
        var triangleCount: Int
    }

    private var fbxPreviewMeshList: [FbxPreviewMeshListItem] = []
    private var fbxPreviewSelectedMeshIndex: Int? = nil

    var onFbxPreviewMeshListChanged: (([FbxPreviewMeshListItem]) -> Void)?
    var onFbxPreviewSelectedMeshIndexChanged: ((Int?) -> Void)?

    func setFbxPreviewMeshList(_ list: [FbxPreviewMeshListItem]) { /* ... */ }
    func setFbxPreviewSelectedMeshIndex(_ idx: Int?) { /* ... */ }
}
```

### 3) iOS 面板：UITableView 展示 mesh 列表并触发选择事件

```swift
// Path: GameEngine_Ver_1/MotionEditorApp/UI/iOS/MotionEditorFbxImportPanelView_iOS.swift
// Purpose: FBX 面板新增 mesh 列表；点击行 -> ToolEvent.fbxPreviewSelectMesh(index:)
final class MotionEditorFbxImportPanelView_iOS: UIView, UITableViewDataSource, UITableViewDelegate {
    private let meshTable = UITableView(frame: .zero, style: .plain)
    private var meshList: [MotionEditorToolState.FbxPreviewMeshListItem] = []
    private var selectedMeshIndex: Int? = nil

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        let idx = indexPath.row
        if selectedMeshIndex == idx { return }
        tools.setFbxPreviewSelectedMeshIndex(idx)
        tools.enqueue(.fbxPreviewSelectMesh(index: idx))
    }
}
```

### 4) macOS 面板：NSTableView 展示 mesh 列表并触发选择事件

```swift
// Path: GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorFbxImportPanelView_macOS.swift
// Purpose: FBX 面板新增 mesh 列表；点击行 -> ToolEvent.fbxPreviewSelectMesh(index:)
final class MotionEditorFbxImportPanelView_macOS: NSView, NSTableViewDataSource, NSTableViewDelegate {
    private let meshTableView = NSTableView()
    private var meshList: [MotionEditorToolState.FbxPreviewMeshListItem] = []
    private var selectedMeshIndex: Int? = nil

    func tableViewSelectionDidChange(_ notification: Notification) {
        let row = meshTableView.selectedRow
        if row >= 0, row < meshList.count {
            let idx = row
            if selectedMeshIndex == idx { return }
            tools.setFbxPreviewSelectedMeshIndex(idx)
            tools.enqueue(.fbxPreviewSelectMesh(index: idx))
        }
    }
}
```

### 5) Runtime：同步 mesh 列表；消费选择事件；生成 outline 请求

#### 修改前：导入完成后仅做“选一个 mesh 写日志”

```swift
// Path: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Function: runFbxImportA2_2A(...)
// Before: 仅根据 tri 数选一个 mesh，UI 侧无法切换
// Keep a "selected" mesh for legacy fields/diagnostics: choose largest triangle mesh.
if let idx = maxTrisIndex {
    if idx < fbxPreviewMeshes.count {
        fbxPreviewMeshName = fbxPreviewMeshes[idx].name
        tools.appendFbxImportLogLine("[FBXMesh] selectedPreviewIndex=\\(idx) ...")
    }
}
```

#### 修改后：导入完成后发布列表，并设置/保持选中项

```swift
// Path: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Function: runFbxImportA2_2A(...)
// After: 发布列表到 ToolState，并确定 selected index（保留旧选择或选 tri 最大）
let listItems: [MotionEditorToolState.FbxPreviewMeshListItem] = fbxPreviewMeshes.enumerated().map { (i, e) in
    let dn = e.modelName ?? "geoId=\\(e.geometryId)"
    return MotionEditorToolState.FbxPreviewMeshListItem(
        index: i,
        resourceName: e.name,
        displayName: dn,
        triangleCount: e.triangleCount
    )
}
tools.setFbxPreviewMeshList(listItems)

let preferred = tools.getFbxPreviewSelectedMeshIndex()
let selected: Int? = { /* keep preferred else pick largest */ }()
fbxPreviewSelectedMeshIndex = selected
tools.setFbxPreviewSelectedMeshIndex(selected)
```

#### 修改后：每帧为选中 mesh 生成 `RenderOutlineRequest`

```swift
// Path: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Function: makeFrame(...)
// After: 如果 sel 命中当前 mesh，则填充 RenderFrame.outline
if let sel = fbxPreviewSelectedMeshIndex, sel == i {
    outline = RenderOutlineRequest(
        mesh: .fbxTemp(name: e.name),
        modelMatrix: m,
        color: SIMD3<Float>(1, 0, 0),
        thicknessPx: 2
    )
}
```

### 6) RenderFrame：新增 outline 字段（渲染请求载体）

```swift
// Path: GameEngine_Ver_1/SharedHost/Rendering/RenderFrame.swift
// Purpose: RenderFrame 携带一次 outline 绘制请求（mesh + modelMatrix + thickness/color）
struct RenderFrame {
    // Before: 无 outline
    // After:
    var outline: RenderOutlineRequest?
}

struct RenderOutlineRequest: Equatable {
    var mesh: RenderMeshResource
    var modelMatrix: simd_float4x4
    var color: SIMD3<Float>
    var thicknessPx: Int
}
```

### 7) Renderer：新增 mask pass + fullscreen outline pass（穿透遮挡）

#### 7.1 新增 GPU 资源：pipeline + mask texture

```swift
// Path: GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift
// Purpose: 维护 Outline 的 mask texture 与 pipeline（MSAA/1x）
private let pipelineMask: MTLRenderPipelineState
private let pipelineOutline: MTLRenderPipelineState
private let pipelineOutline1x: MTLRenderPipelineState
private var outlineMaskTexture: MTLTexture?

private func getOrCreateOutlineMaskTexture(width: Int, height: Int) -> MTLTexture? { /* ... */ }
```

#### 7.2 绘制时序（关键点：outline 在 UI 之前绘制）

```swift
// Path: GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift
// Function: drawFrame(camera:lighting:items:outline:...)
// After: mask pass -> main 3D pass -> outline overlay -> UI overlay
// - mask pass: 写入 Outline.Mask.RGBA8
// - outline pass: 采样 mask，输出红色 2px 边缘
// - depth: 使用 overlay depthState（always pass），因此描边穿透遮挡
```

### 8) Shaders：新增 `fragment_mask` + `vertex_fullscreen` + `fragment_outline`

```metal
// Path: GameEngine_Ver_1/SharedHost/Rendering/Shaders.metal
// Purpose: mask pass 写 1；outline pass 做邻域检测输出红色描边（thicknessPx=2）
fragment float4 fragment_mask(VertexOut in [[stage_in]]) {
    return float4(1.0, 1.0, 1.0, 1.0);
}

vertex VertexOutFS vertex_fullscreen(uint vid [[vertex_id]]) { /* fullscreen triangle */ }

fragment float4 fragment_outline(VertexOutFS in [[stage_in]],
                                 texture2d<float> maskTex [[texture(0)]],
                                 sampler s [[sampler(0)]],
                                 constant OutlineUniforms& u [[buffer(0)]]) {
    // inside mask -> transparent; outside but near mask -> red
}
```

## 验证说明（如实记录）

### 运行期期望

- 点击 FBX 面板中的 mesh 列表某行：该行进入选中态，画面中对应 mesh 出现**红色 2px 屏幕描边**（穿透遮挡）。

### 构建命令记录

在当前环境中尝试使用命令行构建时，`xcodebuild` 由于 `xcode-select` 指向 CommandLineTools 而失败（需要本机切到完整 Xcode）。

```bash
# command: xcodebuild -project GameEngine_Ver_1.xcodeproj -scheme GameEngine_Ver_1 -configuration Debug -destination 'platform=macOS' build
xcode-select: error: tool 'xcodebuild' requires Xcode, but active developer directory '/Library/Developer/CommandLineTools' is a command line tools instance
```

