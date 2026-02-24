20260224_223335_scene_stack_menu_scene_switching

## 时间戳（来自系统 date 命令）

```bash
# File: commit_records/20260224_223335_scene_stack_menu_scene_switching.md
# Command: date +%Y%m%d_%H%M%S
20260224_223335
```

## 目标 / 背景

- 方案选择：**SceneStack（方案B）**
  - 菜单本身也作为一个 `Scene`（`MenuScene`）进入栈顶，负责 UI 与 Scene 切换入口。
  - `SceneStackPolicy`：每个 Scene 可配置“是否允许下层 Scene 更新 / 渲染 / 输入透传”。
- 行为要求（保持/迁移）：
  - 菜单显示后：左上角 HUD 的“菜单”按钮不显示；“关闭”在菜单面板内。
  - 三视图：从之前的“菜单页面预览”迁移为可切换的独立 Scene（示例），并使用正交投影 + multi-pass（`RenderPass`/`extraPasses`）。

## 修改前（关键实现形态）

### 1) `EngineRuntime`：单一 `demoScene` + `DebugMenuState` 驱动菜单显示/导航

```swift
// File: GameEngine_Ver_1/Runtime/EngineRuntime.swift
// Function: EngineRuntime (fields)
// 功能：运行时直接持有一个 demoScene，并用 DebugMenuRegistry/DebugMenuState 管理菜单 UI（可见性与导航路径）。
private let demoScene = Nier2BScene()

private let debugMenuRegistry = DebugMenuRegistry()
private var debugMenuState = DebugMenuState()
```

```swift
// File: GameEngine_Ver_1/Runtime/EngineRuntime.swift
// Function: init(...)
// 功能：注册 demoScene 的 debug menu sections（Provider/Registry 汇总）。
debugMenuRegistry.register(provider: demoScene)
```

### 2) `tickRenderFrame()`：通过 `debugMenuState.path` 识别“三视图预览页”，并在菜单显示时抑制主 3D 渲染

```swift
// File: GameEngine_Ver_1/Runtime/EngineRuntime.swift
// Function: tickRenderFrame()
// 功能：当菜单可见且导航路径进入 `nier2b.preview.threeView` 时，进入“三视图预览”模式。
let menuVisibleBeforeUI = debugMenuState.isVisible
let isPreviewThreeViewForFrame: Bool = {
    guard menuVisibleBeforeUI else { return false }
    let p = debugMenuState.path
    return p.count >= 2 && p[0] == "nier2b.preview" && p[1] == "nier2b.preview.threeView"
}()
var previewRectsForFrame: [CGRect] = []
```

```swift
// File: GameEngine_Ver_1/Runtime/EngineRuntime.swift
// Function: tickRenderFrame()
// 功能：菜单可见时 UI 捕获输入：清空 pointer/key 等输入，但仍允许 demoScene.update() 运行（相当于“只渲染/只模拟，不响应控制”）。
var sceneInput = rawInput
if menuVisibleBeforeUI || debugMenuState.isVisible {
    sceneInput.pointerDeltaPx = .zero
    sceneInput.scrollDelta = .zero
    sceneInput.magnificationDelta = 0
    sceneInput.rotationDeltaRad = 0
    sceneInput.pressedMouseButtons = []
    sceneInput.pressedKeys = []
    sceneInput.touches = []
    sceneInput.hasPointerPositionPx = false
}
demoScene.update(input: sceneInput, viewportRectPxTopLeft: mainViewportRectPx)
```

```swift
// File: GameEngine_Ver_1/Runtime/EngineRuntime.swift
// Function: tickRenderFrame()
// 功能：三视图预览页：不渲染主 pass（mainItems/mainDebugLines 置空），改用 extraPasses 渲染 3 个正交相机视图。
var mainItems = demoScene.renderItems
var mainDebugLines = demoScene.renderDebugLineBatches
var extraPasses: [RenderPass] = []

if isPreviewThreeViewForFrame, previewRectsForFrame.count == 3 {
    mainItems = []
    mainDebugLines = []

    let focus = demoScene.menuPreviewFocusWorld
    let dist: Float = 6.0
    let worldUp = SIMD3<Float>(0, 0, 1)

    let ortho = OrthographicLens(halfHeightWorld: 1.25, nearZ: 0.1, farZ: 50.0)
    let camFront = RenderCamera(viewMatrix: simd_float4x4.lookAtRH(eye: focus + SIMD3<Float>(0, dist, 0), center: focus, up: worldUp), lens: ortho)
    let camSide  = RenderCamera(viewMatrix: simd_float4x4.lookAtRH(eye: focus + SIMD3<Float>(dist, 0, 0), center: focus, up: worldUp), lens: ortho)
    let camTop   = RenderCamera(viewMatrix: simd_float4x4.lookAtRH(eye: focus + SIMD3<Float>(0, 0, dist), center: focus, up: SIMD3<Float>(0, 1, 0)), lens: ortho)

    let previewItems = demoScene.renderItems
    let previewLighting = demoScene.renderLighting
    extraPasses = [
        RenderPass(rectPxTopLeft: previewRectsForFrame[0], camera: camFront, lighting: previewLighting, items: previewItems),
        RenderPass(rectPxTopLeft: previewRectsForFrame[1], camera: camSide,  lighting: previewLighting, items: previewItems),
        RenderPass(rectPxTopLeft: previewRectsForFrame[2], camera: camTop,   lighting: previewLighting, items: previewItems),
    ]
}
```

### 3) `Nier2BScene`：仅实现 `DebugMenuSectionProviding`，并把“三视图”作为菜单页面（page）

```swift
// File: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Function: (type declaration)
// 功能：当时 Nier2BScene 不作为通用 GameScene 抽象，仅提供 debug menu sections。
final class Nier2BScene: DebugMenuSectionProviding {
    // ...
}
```

```swift
// File: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Function: debugMenuSections() / debugMenuPreviewNodes()
// 功能：菜单里存在“预览 / Preview” section，并通过 page 进入“三视图预览页”。
func debugMenuSections() -> [DebugMenuSection] {
    [
        DebugMenuSection(id: "nier2b.render",  title: "渲染 / Render", order: 100, nodes: { /* ... */ }),
        DebugMenuSection(id: "nier2b.preview", title: "预览 / Preview", order: 200, nodes: { [weak self] in
            self?.debugMenuPreviewNodes() ?? []
        }),
    ]
}

private func debugMenuPreviewNodes() -> [DebugMenuNode] {
    [
        .page(
            id: "nier2b.preview.threeView",
            title: "模型三视图 / 3-View",
            children: debugMenuRenderNodes()
        )
    ]
}
```

## 修改后（当前实现）

### 1) 新增：`GameScene` + `SceneStackPolicy` + `SceneStack`（方案B 基础设施）

```swift
// File: GameEngine_Ver_1/Runtime/Scenes/GameScene.swift
// Function: (type declaration)
// 功能：统一 Scene 抽象 + policy（update/render/input below），SceneStack 用 policy 决定下层行为。
struct SceneStackPolicy: Equatable {
    var allowsUpdateBelow: Bool
    var allowsRenderBelow: Bool
    var allowsInputBelow: Bool

    static func overlayMenuDefault() -> SceneStackPolicy {
        SceneStackPolicy(allowsUpdateBelow: true, allowsRenderBelow: true, allowsInputBelow: false)
    }
}

protocol GameScene: AnyObject, DebugMenuSectionProviding {
    var sceneId: String { get }
    var sceneTitle: String { get }
    var policy: SceneStackPolicy { get set }

    var wantsPointerLockedToCenter: Bool { get }

    func update(input: InputSystem.InputSnapshot, viewportRectPxTopLeft: CGRect)
    func renderOutput(display: PresentationSystem.DisplayState, viewportLayout: ViewportSystem.ViewportLayout) -> SceneRenderOutput
    func onMenuVisibilityChanged(isVisible: Bool, rawPressedKeys: Set<InputSystem.KeyCode>)
}
```

```swift
// File: GameEngine_Ver_1/Runtime/Scenes/SceneStack.swift
// Function: updateScenes() / renderScenes()
// 功能：按栈顶 policy 决定本帧允许更新/渲染的 Scene 子集（自顶向下截断），并保持返回顺序为 bottom -> top。
func updateScenes() -> [GameScene] {
    var out: [GameScene] = []
    out.reserveCapacity(scenes.count)

    for s in scenes.reversed() {
        out.append(s)
        if !s.policy.allowsUpdateBelow { break }
    }
    return out.reversed()
}

func renderScenes() -> [GameScene] {
    var out: [GameScene] = []
    out.reserveCapacity(scenes.count)

    for s in scenes.reversed() {
        out.append(s)
        if !s.policy.allowsRenderBelow { break }
    }
    return out.reversed()
}
```

### 2) 新增：`MenuScene`（作为 SceneStack 顶层 Scene，菜单 UI + Scene 切换入口）

```swift
// File: GameEngine_Ver_1/Runtime/Scenes/MenuScene.swift
// Function: buildUI(ui:ctx:)
// 功能：MenuScene 在 UI 中提供“场景 / Scenes” section：
// - Close：pop 自己
// - Back to Main：pop menu + popToRoot
// - Pop Scene：pop menu + pop（返回上一个 Scene）
// - Switch：pop menu，去重同 id 的 Scene，再 push 新 Scene
sections.append(DebugMenuSection(
    id: "menu.scenes",
    title: "场景 / Scenes",
    order: 0,
    nodes: { [entries = ctx.entries, enqueue = ctx.enqueue] in
        var nodes: [DebugMenuNode] = []

        nodes.append(.action(id: "menu.action.popToRoot", title: "回到主世界 / Back to Main", run: {
            enqueue(.pop)
            enqueue(.popToRoot)
        }))

        nodes.append(.action(id: "menu.action.popScene", title: "返回上一个Scene / Pop Scene", run: {
            enqueue(.pop)
            enqueue(.pop)
        }))

        for e in entries {
            nodes.append(.action(id: "menu.scene.\(e.sceneId)", title: e.title, run: {
                enqueue(.pop)
                enqueue(.removeAll(where: { $0.sceneId == e.sceneId }))
                enqueue(.push(e.makeScene()))
            }))
        }
        return nodes
    }
))
```

### 3) `EngineRuntime.tickRenderFrame()`：改为 SceneStack 驱动输入过滤、更新、渲染合成

```swift
// File: GameEngine_Ver_1/Runtime/EngineRuntime.swift
// Function: EngineRuntime (fields)
// 功能：运行时改为维护 SceneStack（root=mainWorldScene），菜单作为 MenuScene push/pop，菜单内提供 SceneEntries。
private let mainWorldScene = Nier2BScene()
private let menuScene = MenuScene()
private lazy var sceneStack: SceneStack = SceneStack(root: mainWorldScene)
private lazy var menuSceneEntries: [MenuScene.SceneEntry] = [
    MenuScene.SceneEntry(sceneId: "scene.nier2b.threeView", title: "三视图 / 3-View", makeScene: { [mainWorldScene] in
        Nier2BThreeViewScene(mainWorld: mainWorldScene)
    }),
    MenuScene.SceneEntry(sceneId: "scene.viewer.weapon", title: "武器展示 / Weapon Viewer (占位)", makeScene: {
        PlaceholderViewerScene(id: "scene.viewer.weapon", title: "武器展示 / Weapon Viewer")
    }),
    MenuScene.SceneEntry(sceneId: "scene.viewer.map", title: "地图展示 / Map Viewer (占位)", makeScene: {
        PlaceholderViewerScene(id: "scene.viewer.map", title: "地图展示 / Map Viewer")
    }),
]
```

```swift
// File: GameEngine_Ver_1/Runtime/EngineRuntime.swift
// Function: tickRenderFrame()
// 功能：菜单打开时阻断下层输入（policy.allowsInputBelow=false），但可允许下层更新/渲染（overlay 默认 true/true）。
let updateScenes = sceneStack.updateScenes()
for s in updateScenes {
    guard let idx = sceneStack.scenes.firstIndex(where: { ObjectIdentifier($0) == ObjectIdentifier(s) }) else { continue }

    var sceneInput = rawInput
    if sceneStack.isInputBlockedBelow(index: idx) {
        sceneInput.pointerDeltaPx = .zero
        sceneInput.scrollDelta = .zero
        sceneInput.magnificationDelta = 0
        sceneInput.rotationDeltaRad = 0
        sceneInput.pressedMouseButtons = []
        sceneInput.pressedKeys = []
        sceneInput.touches = []
        sceneInput.hasPointerPositionPx = false
    }
    s.update(input: sceneInput, viewportRectPxTopLeft: mainViewportRectPx)
}
```

```swift
// File: GameEngine_Ver_1/Runtime/EngineRuntime.swift
// Function: tickRenderFrame()
// 功能：渲染：选择 renderScenes() 的最底层作为 base pass（mainCamera/items），其余 Scene 只追加 extraPasses（multi-pass 叠加）。
let renderScenes = sceneStack.renderScenes()
let baseScene = renderScenes.first ?? sceneStack.scenes.first!
let baseOutput = baseScene.renderOutput(display: display, viewportLayout: layout)

var extraPasses = baseOutput.extraPasses
if renderScenes.count > 1 {
    for s in renderScenes.dropFirst() {
        let out = s.renderOutput(display: display, viewportLayout: layout)
        if !out.extraPasses.isEmpty {
            extraPasses.append(contentsOf: out.extraPasses)
        }
    }
}
let frame = RenderFrame(
    camera: baseOutput.mainCamera,
    lighting: baseOutput.mainLighting,
    items: baseOutput.mainItems,
    debugLineBatches: baseOutput.mainDebugLineBatches,
    extraPasses: extraPasses,
    ui: uiFrame
)
```

### 4) `Nier2BScene`：改为 `GameScene`（主世界），并移除“菜单内三视图预览页”

```swift
// File: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Function: (type declaration)
// 功能：Nier2BScene 成为可被 SceneStack 管理的 GameScene（拥有 sceneId/title/policy/renderOutput）。
final class Nier2BScene: GameScene {
    let sceneId: String = "scene.nier2b.mainWorld"
    let sceneTitle: String = "主世界 / Main World"
    var policy: SceneStackPolicy = SceneStackPolicy(allowsUpdateBelow: true, allowsRenderBelow: true, allowsInputBelow: true)
    // ...
}
```

```swift
// File: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Function: debugMenuSections()
// 功能：移除 preview section；三视图不再作为菜单 page，而是一个独立 Scene。
func debugMenuSections() -> [DebugMenuSection] {
    [
        DebugMenuSection(id: "nier2b.render", title: "渲染 / Render", order: 100, nodes: { /* ... */ }),
    ]
}
```

```swift
// File: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Function: renderOutput(display:viewportLayout:)
// 功能：为 SceneStack 提供统一渲染输出（主 pass + extraPasses）。
func renderOutput(display: PresentationSystem.DisplayState, viewportLayout: ViewportSystem.ViewportLayout) -> SceneRenderOutput {
    _ = display
    _ = viewportLayout
    return SceneRenderOutput(
        mainCamera: renderCamera,
        mainLighting: renderLighting,
        mainItems: renderItems,
        mainDebugLineBatches: renderDebugLineBatches,
        extraPasses: []
    )
}
```

### 5) 新增：`Nier2BThreeViewScene`（独立 Scene，正交三视图 multi-pass）

```swift
// File: GameEngine_Ver_1/Runtime/Scenes/Nier2BThreeViewScene.swift
// Function: renderOutput(display:viewportLayout:)
// 功能：输出 3 个正交相机 pass（front/side/top），复用 mainWorld 的 items/lighting/focus。
let focus = mainWorld?.menuPreviewFocusWorld ?? SIMD3<Float>(0, 0, 0)
let items = mainWorld?.renderItems ?? []
let lighting = mainWorld?.renderLighting ?? .headlightPoint()

let lens = OrthographicLens(halfHeightWorld: halfHeightWorld, nearZ: nearZ, farZ: farZ)
let camFront = RenderCamera(viewMatrix: simd_float4x4.lookAtRH(eye: focus + SIMD3<Float>(0, viewDistance, 0), center: focus, up: SIMD3<Float>(0, 0, 1)), lens: .orthographic(lens))
let camSide  = RenderCamera(viewMatrix: simd_float4x4.lookAtRH(eye: focus + SIMD3<Float>(viewDistance, 0, 0), center: focus, up: SIMD3<Float>(0, 0, 1)), lens: .orthographic(lens))
let camTop   = RenderCamera(viewMatrix: simd_float4x4.lookAtRH(eye: focus + SIMD3<Float>(0, 0, viewDistance), center: focus, up: SIMD3<Float>(0, 1, 0)), lens: .orthographic(lens))

let extra: [RenderPass] = [
    RenderPass(rectPxTopLeft: rectFront, camera: camFront, lighting: lighting, items: items, debugLineBatches: []),
    RenderPass(rectPxTopLeft: rectSide,  camera: camSide,  lighting: lighting, items: items, debugLineBatches: []),
    RenderPass(rectPxTopLeft: rectTop,   camera: camTop,   lighting: lighting, items: items, debugLineBatches: []),
]
```

### 6) 新增：占位 Viewer Scene（武器/地图示例，便于验证 Scene 切换链路）

```swift
// File: GameEngine_Ver_1/Runtime/Scenes/PlaceholderViewerScenes.swift
// Function: renderOutput(display:viewportLayout:)
// 功能：占位 Scene：暂时复用 CubeDemoScene 输出 3D 内容，用于验证 SceneStack 切换工作流。
func renderOutput(display: PresentationSystem.DisplayState, viewportLayout: ViewportSystem.ViewportLayout) -> SceneRenderOutput {
    _ = display
    _ = viewportLayout
    return SceneRenderOutput(
        mainCamera: inner.renderCamera,
        mainLighting: inner.renderLighting,
        mainItems: inner.renderItems,
        mainDebugLineBatches: inner.renderDebugLineBatches,
        extraPasses: []
    )
}
```

## 文件清单（本次变更）

- 新增：
  - `GameEngine_Ver_1/Runtime/Scenes/GameScene.swift`
  - `GameEngine_Ver_1/Runtime/Scenes/SceneStack.swift`
  - `GameEngine_Ver_1/Runtime/Scenes/MenuScene.swift`
  - `GameEngine_Ver_1/Runtime/Scenes/Nier2BThreeViewScene.swift`
  - `GameEngine_Ver_1/Runtime/Scenes/PlaceholderViewerScenes.swift`
- 修改：
  - `GameEngine_Ver_1/Runtime/EngineRuntime.swift`
  - `GameEngine_Ver_1/Runtime/Nier2BScene.swift`

## 行为变化总结（面向运行效果）

- 菜单显示逻辑：
  - 修改前：`debugMenuState.isVisible` 控制菜单开关；HUD 按钮与 ESC 直接切换该 state。
  - 修改后：菜单是 `MenuScene`（SceneStack 顶层），通过 push/pop 控制；HUD 按钮与 ESC 触发 push/pop。
- 输入处理：
  - 修改前：菜单可见时“清空输入”再调用 `demoScene.update()`。
  - 修改后：SceneStack 按 policy 对**每个 Scene**输入过滤；默认 MenuScene `allowsInputBelow=false` 实现“菜单阻断控制”。
- 三视图：
  - 修改前：作为菜单导航路径中的一个 page（`nier2b.preview.threeView`），在 `tickRenderFrame()` 内部特判并输出 extraPasses。
  - 修改后：作为独立 Scene（`Nier2BThreeViewScene`），通过 `renderOutput(...).extraPasses` 输出 3 个正交 pass。

## 验证

```bash
# File: (workspace)
# Command: swiftc -typecheck GameEngine_Ver_1/**/*.swift
# Result: success (warnings only)
```

```bash
# File: (workspace)
# Command: git diff --stat
# Result:
#  GameEngine_Ver_1/Runtime/EngineRuntime.swift | 288 ++++++++++++---------------
#  GameEngine_Ver_1/Runtime/Nier2BScene.swift   |  38 ++--
#  2 files changed, 148 insertions(+), 178 deletions(-)
```

