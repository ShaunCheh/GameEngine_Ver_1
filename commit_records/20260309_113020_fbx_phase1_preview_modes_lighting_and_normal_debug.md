20260309_113020_fbx_phase1_preview_modes_lighting_and_normal_debug

## 目的

落实 FBX 显示阶段一的最小可用闭环，先解决以下问题：

- FBX 预览只能依赖单一硬编码 shading，排障成本高
- 切到 `litLambert` 后容易出现“整体全黑”，无法区分是法线问题还是灯光问题
- 导入链路在缺法线或法线质量差时，没有足够稳健的回退策略

本次不进入材质/贴图链路，也不大改 FBX 全变换栈；重点是把“看清模型”和“看懂问题”两件事先做好。

---

## 修改概览

- 新增 FBX 预览状态：
  - `shading mode`
  - `lighting preset`
- 为 macOS / iOS 的 FBX 面板新增对应控件
- 扩展渲染器与 shader，支持 `Normal Debug`
- 增加更强的预览灯光预设，避免 `litLambert` 一切就沉到接近全黑
- 在 FBX 导入阶段增加 smooth normal 回退与导入法线修复逻辑
- 扩展导入日志中的法线质量诊断信息

---

## 修改 1：FBX 面板状态从“硬编码”提升为“可切换预览模式”

### 修改前

说明：FBX 预览只有 `scale`、`skinned`、`test pose` 等状态，`shading` 和 `lighting` 都写死在 runtime 中，面板无法控制。

```swift
// File: GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolState.swift
// Function area: FBX preview parameters
// Purpose (before): 仅维护缩放、skinned、test pose、mesh selection 等状态
private var fbxPreviewScale: Float = 1.0
private var fbxPreviewSkinnedEnabled: Bool = false
private var fbxPreviewAutoTestPoseEnabled: Bool = false

var onFbxPreviewScaleChanged: ((Float) -> Void)?
var onFbxPreviewMeshListChanged: (([FbxPreviewMeshListItem]) -> Void)?
var onFbxPreviewSelectedMeshIndexChanged: ((Int?) -> Void)?
var onFbxPreviewSkinnedEnabledChanged: ((Bool) -> Void)?
var onFbxPreviewAutoTestPoseEnabledChanged: ((Bool) -> Void)?
```

### 修改后

说明：新增 `FbxPreviewShadingMode` 与 `FbxPreviewLightingPreset`，让 runtime 与 UI 可以围绕同一份状态切换预览表现。

```swift
// File: GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolState.swift
// Function area: FBX preview parameters
// Purpose (after): 将 shading / lighting 也纳入 ToolState，供 UI 与 Runtime 统一读写
enum FbxPreviewShadingMode: String, Equatable, CaseIterable {
    case unlitVertexColor
    case litLambert
    case normalDebug
}

enum FbxPreviewLightingPreset: String, Equatable, CaseIterable {
    case headlight
    case boostedHeadlight
    case threePointPreview
}

private var fbxPreviewShadingMode: FbxPreviewShadingMode = .litLambert
private var fbxPreviewLightingPreset: FbxPreviewLightingPreset = .boostedHeadlight

var onFbxPreviewShadingModeChanged: ((FbxPreviewShadingMode) -> Void)?
var onFbxPreviewLightingPresetChanged: ((FbxPreviewLightingPreset) -> Void)?
```

### 配套事件

```swift
// File: GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolEvents.swift
// Enum: MotionEditorToolEvent
// Purpose: 让 shading / lighting 的 UI 操作可以显式提交到 Runtime 缓存
case fbxPreviewShadingModeCommit
case fbxPreviewLightingPresetCommit
```

---

## 修改 2：FBX 面板新增 Shading / Lighting 控件

### macOS

说明：为 macOS 面板增加两个 `NSPopUpButton`，可以在 `Unlit / Lit / Normal Debug` 和 `Headlight / Boosted / Three Point` 之间切换。

```swift
// File: GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorFbxImportPanelView_macOS.swift
// Function: buildUI()
// Purpose: 在 FBX 面板中加入 shading / lighting 控件，支持实时切换预览模式
private let shadingLabel = NSTextField(labelWithString: "Shading")
private let shadingPopup = NSPopUpButton(frame: .zero, pullsDown: false)
private let lightingLabel = NSTextField(labelWithString: "Lighting")
private let lightingPopup = NSPopUpButton(frame: .zero, pullsDown: false)

shadingPopup.addItems(withTitles: ["Unlit", "Lit", "Normal Debug"])
lightingPopup.addItems(withTitles: ["Headlight", "Boosted", "Three Point"])
```

### iOS

说明：为 iOS 面板增加两个 `UISegmentedControl`，用相同语义控制 shading / lighting。

```swift
// File: GameEngine_Ver_1/MotionEditorApp/UI/iOS/MotionEditorFbxImportPanelView_iOS.swift
// Function: buildUI()
// Purpose: 在 iOS FBX 面板中加入 shading / lighting 控件，保持与 macOS 面板能力对齐
private let shadingLabel = UILabel()
private let shadingControl = UISegmentedControl(items: ["Unlit", "Lit", "Normals"])
private let lightingLabel = UILabel()
private let lightingControl = UISegmentedControl(items: ["Head", "Boost", "3Pt"])
```

---

## 修改 3：渲染器新增 `Normal Debug`，并引入更强的预览灯光

### 修改前

说明：主 mesh 只有 `unlitVertexColor` 和 `litLambert` 两种模式；当 `litLambert` 显示异常时，没有中间态用来直接查看法线方向。

```swift
// File: GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift
// Enum: MeshShadingMode
// Purpose (before): 主 mesh 仅支持 unlit / lit 两种模式
enum MeshShadingMode: Equatable {
    case unlitVertexColor
    case litLambert
}
```

### 修改后

说明：新增 `normalDebug`，让表面法线可以直接映射到 RGB 输出，便于判断法线朝向和空间是否异常。

```swift
// File: GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift
// Enum: MeshShadingMode
// Purpose (after): 增加 normal debug 预览模式，便于排查 FBX 法线问题
enum MeshShadingMode: Equatable {
    case unlitVertexColor
    case litLambert
    case normalDebug
}
```

```swift
// File: GameEngine_Ver_1/SharedHost/Rendering/Shaders.metal
// Function: fragment_normal_debug(...)
// Purpose: 将 view-space normal 映射到 RGB，可视化法线方向
fragment float4 fragment_normal_debug(VertexOutLit in [[stage_in]])
{
    const float3 n = normalize(in.normalVS);
    return float4(n * 0.5 + 0.5, 1.0);
}
```

### 预览灯光预设

说明：加入更适合预览的灯光工厂函数，默认 FBX 预览改用 `boostedHeadlight`，避免 diffuse 失效时整体掉到很暗。

```swift
// File: GameEngine_Ver_1/SharedHost/Rendering/LightingSystem.swift
// Functions: boostedPreviewHeadlight(), threePointPreview()
// Purpose: 为 FBX 预览提供更强 ambient / 更稳定的预览受光方案
static func boostedPreviewHeadlight() -> RenderLightingRig {
    RenderLightingRig(
        ambientIntensity: 0.48,
        worldLights: [],
        headlight: .point(color: SIMD3<Float>(1, 1, 1), intensity: 2.8, range: 24.0)
    )
}

static func threePointPreview() -> RenderLightingRig {
    RenderLightingRig(
        ambientIntensity: 0.28,
        worldLights: [
            .directional(directionWorld: simd_normalize(SIMD3<Float>(0.45, -0.25, 0.86)), color: SIMD3<Float>(1.00, 0.98, 0.94), intensity: 1.60),
            .directional(directionWorld: simd_normalize(SIMD3<Float>(-0.35, 0.40, 0.85)), color: SIMD3<Float>(0.86, 0.92, 1.00), intensity: 0.70),
            .directional(directionWorld: simd_normalize(SIMD3<Float>(-0.15, -0.95, 0.25)), color: SIMD3<Float>(1.00, 1.00, 1.00), intensity: 0.45),
        ],
        headlight: nil
    )
}
```

---

## 修改 4：Runtime 不再写死 FBX 预览表现

### 修改前

说明：FBX 预览 mesh 的 shading 和 lighting 都在 `makeFrame()` 中写死，用户无法在面板中切换。

```swift
// File: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Function: makeFrame(viewportLayout:skeletonStyleMode:)
// Purpose (before): FBX preview 固定使用单一灯光和单一 shading
let cam = RenderCamera(viewMatrix: orbitRig.viewMatrix, lens: lens)
let lighting = RenderLightingRig.headlightPoint()

items.append(
    RenderItem(
        mesh: .fbxTemp(name: e.name),
        shading: .litLambert,
        modelMatrix: m,
        skinningMode: .none,
        jointMatricesModel: palette,
        debugDrawAxes: (i == 0),
        debugDrawSkeleton: false
    )
)
```

### 修改后

说明：Runtime 现在根据 `ToolState` 中的 shading / lighting 状态来生成 FBX 预览 `RenderItem` 和 `RenderFrame`。

```swift
// File: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Functions: fbxPreviewMeshShadingMode(), fbxPreviewLightingRig(), makeFrame(...)
// Purpose (after): 将 FBX 预览表现改为运行时可配置
private var fbxPreviewShadingMode: MotionEditorToolState.FbxPreviewShadingMode = .litLambert
private var fbxPreviewLightingPreset: MotionEditorToolState.FbxPreviewLightingPreset = .boostedHeadlight

private func fbxPreviewMeshShadingMode() -> MeshShadingMode {
    switch fbxPreviewShadingMode {
    case .unlitVertexColor: return .unlitVertexColor
    case .litLambert: return .litLambert
    case .normalDebug: return .normalDebug
    }
}

private func fbxPreviewLightingRig() -> RenderLightingRig {
    switch fbxPreviewLightingPreset {
    case .headlight: return RenderLightingRig.headlightPoint()
    case .boostedHeadlight: return RenderLightingRig.boostedPreviewHeadlight()
    case .threePointPreview: return RenderLightingRig.threePointPreview()
    }
}
```

---

## 修改 5：FBX 导入增加 smooth normal 回退与法线修复

### 修改前

说明：FBX 缺法线时只回退到 `flat normals`；已有法线时只做 normalize，不做质量修复。

```swift
// File: GameEngine_Ver_1/SharedHost/Importers/FBX/FBXMeshExtractor.swift
// Function: extractMeshFromGeometryNode(_:)
// Purpose (before): 缺法线时只生成 flat normals；导入法线只 normalize
if !hasNormals {
    computeFlatNormals(positions: outPos, normalsOut: &outNrm, indices: outIdx)
} else {
    for i in 0..<outNrm.count {
        let n = outNrm[i]
        let len2 = simd_length_squared(n)
        if len2 > 1e-12 {
            outNrm[i] = n / sqrt(len2)
        } else {
            outNrm[i] = SIMD3<Float>(0, 1, 0)
        }
    }
}
```

### 修改后

说明：缺法线时改为回退到 `smooth normals`；对已有法线增加轻量修复：

- 若与几何面法线整体强烈反向，则整体翻转
- 若整体对齐度过差，则回退到几何 `smooth normals`

```swift
// File: GameEngine_Ver_1/SharedHost/Importers/FBX/FBXMeshExtractor.swift
// Functions: computeSmoothNormals(...), repairImportedNormalsIfNeeded(...), extractMeshFromGeometryNode(_:)
// Purpose (after): 为 FBX 提供更稳健的法线结果，避免 lit 预览直接沉黑
if !hasNormals {
    outNrm = computeSmoothNormals(positions: outPos, indices: outIdx)
} else {
    for i in 0..<outNrm.count {
        let n = outNrm[i]
        let len2 = simd_length_squared(n)
        if len2 > 1e-12 {
            outNrm[i] = n / sqrt(len2)
        } else {
            outNrm[i] = SIMD3<Float>(0, 1, 0)
        }
    }
    outNrm = repairImportedNormalsIfNeeded(positions: outPos, normals: outNrm, indices: outIdx)
}
```

---

## 修改 6：扩展 FBX mesh 诊断日志

说明：为了帮助定位“全黑”“发花”“法线异常”等问题，Runtime 的 `makeMeshDiag(mesh:)` 现在额外统计：

- `zeroNrm`
- `avgNrmLen`

并把这些信息写入 `FBXMeshGate` / `FBXMeshDiag` 相关日志。

```swift
// File: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Function: makeMeshDiag(mesh:)
// Purpose: 给 FBX 导入日志补充法线质量指标，辅助区分法线问题与灯光问题
private struct MeshDiag {
    var nanPos: Int
    var nanNrm: Int
    var zeroNrm: Int
    var avgNrmLen: Float
    var degenerateTris: Int
}
```

---

## 结果

本次阶段一实施后，FBX 预览具备以下能力：

- 可以在 `Unlit / Lit / Normal Debug` 之间切换
- 可以在 `Headlight / Boosted / Three Point` 之间切换
- 默认不再使用过弱的单一 preview 光照
- 缺法线时优先使用更接近 GLB 的 `smooth normals`
- 导入法线明显异常时会先做修复或回退
- 日志里能看到更具体的法线质量信息

---

## 验证

- `ReadLints` 已检查本次修改的相关文件，未发现新增诊断问题
- 我这里尝试运行 `xcodebuild` 做进一步编译验证时失败，原因是当前系统的 active developer directory 指向 `CommandLineTools`，不是完整 Xcode
- 因此本次验证结论是：
  - 静态诊断通过
  - 真实工程编译需你本机切到完整 Xcode 环境后再验证
