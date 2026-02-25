20260225_203932_ios_virtual_controls_layout_editor_scheme3

## 时间戳（来自系统 `date` 命令）

```bash
# File: commit_records/20260225_203932_ios_virtual_controls_layout_editor_scheme3.md
# Command: date +%Y%m%d_%H%M%S
20260225_203932
```

## 目标 / 背景

- 在 iOS 上新增**虚拟按键布局编辑器**（全屏 Scene）：
  - 点击选中 DPad / A 键，显示并高亮外层**正方形容器**（圆的外接矩形）。
  - 拖拽移动位置；顶部 slider 调整大小（半径）。
  - 右上角“保存”后写入 UserDefaults，并退出编辑器；回到游戏后布局**立刻生效**。
- 采用方案 3：扩展 `GameScene` 的 overlay 输出能力（Scene 自己输出 overlay UI），由 `EngineRuntime` 统一合并到最终 `RenderUIFrame`。

## 修改概览（文件清单）

- 新增：`GameEngine_Ver_1/Runtime/Scenes/SceneSwitchEntry.swift`
- 新增：`GameEngine_Ver_1/Runtime/VirtualControlsLayout.swift`
- 新增：`GameEngine_Ver_1/Platforms/iOS/IOSVirtualControlsLayoutPolicy.swift`
- 新增：`GameEngine_Ver_1/Runtime/Scenes/VirtualControlsLayoutEditorScene.swift`
- 修改：`GameEngine_Ver_1/Runtime/Scenes/GameScene.swift`
- 修改：`GameEngine_Ver_1/Runtime/Scenes/MenuScene.swift`
- 修改：`GameEngine_Ver_1/Runtime/EngineRuntime.swift`
- 修改：`GameEngine_Ver_1/Runtime/VirtualControlsSystem.swift`

---

## 修改前 / 修改后（关键代码）

### A) `SceneSwitchEntry`：抽离 Scene 切换条目类型（为 overlay ctx 复用做准备）

#### 修改前

```swift
// File: GameEngine_Ver_1/Runtime/Scenes/MenuScene.swift
// Type: MenuScene
// Function: buildUI(ui:ctx:)
// 功能（修改前）：Scene 切换条目类型 `SceneEntry` 定义为 MenuScene 的嵌套 struct，BuildContext 只能引用嵌套类型。
struct SceneEntry {
    let sceneId: String
    let title: String
    let makeScene: () -> GameScene
}

struct BuildContext {
    // ...
    let entries: [SceneEntry]
    // ...
}
```

```swift
// File: GameEngine_Ver_1/Runtime/EngineRuntime.swift
// Type: EngineRuntime
// 功能（修改前）：运行时持有的 entries 类型为 `[MenuScene.SceneEntry]`（条目类型依赖 MenuScene 嵌套类型）。
private lazy var menuSceneEntries: [MenuScene.SceneEntry] = [
    MenuScene.SceneEntry(
        sceneId: "scene.nier2b.threeView",
        title: "三视图 / 3-View",
        makeScene: { [mainWorldScene] in
            Nier2BThreeViewScene(mainWorld: mainWorldScene)
        }
    ),
    // ... 其他 entry ...
]
```

#### 修改后

```swift
// File: GameEngine_Ver_1/Runtime/Scenes/SceneSwitchEntry.swift
// Type: struct SceneSwitchEntry
// 功能（修改后）：将 Scene 切换条目抽到顶层类型，供 MenuScene 与 Scene overlay ctx 同时复用。
struct SceneSwitchEntry {
    let sceneId: String
    let title: String
    let makeScene: () -> GameScene
}
```

```swift
// File: GameEngine_Ver_1/Runtime/Scenes/MenuScene.swift
// Type: MenuScene.BuildContext
// 功能（修改后）：BuildContext.entries 改为 `[SceneSwitchEntry]`。
struct BuildContext {
    // ...
    let entries: [SceneSwitchEntry]
    // ...
}
```

```swift
// File: GameEngine_Ver_1/Runtime/EngineRuntime.swift
// Type: EngineRuntime
// 功能（修改后）：运行时 entries 类型改为 `[SceneSwitchEntry]`。
private lazy var menuSceneEntries: [SceneSwitchEntry] = [
    SceneSwitchEntry(
        sceneId: "scene.nier2b.threeView",
        title: "三视图 / 3-View",
        makeScene: { [mainWorldScene] in
            Nier2BThreeViewScene(mainWorld: mainWorldScene)
        }
    ),
    // ... 其他 entry ...
]
```

---

### B) `GameScene`：新增 Scene overlay hook + HUD 菜单按钮开关

#### 修改前

```swift
// File: GameEngine_Ver_1/Runtime/Scenes/GameScene.swift
// Type: protocol GameScene
// 功能（修改前）：Scene 只能通过 `update/renderOutput` 输出；UI overlay 由 EngineRuntime 直接特判构建（Menu/HUD/VirtualControls）。
protocol GameScene: AnyObject, DebugMenuSectionProviding {
    var sceneId: String { get }
    var sceneTitle: String { get }
    var policy: SceneStackPolicy { get set }
    var wantsPointerLockedToCenter: Bool { get }
    var wantsVirtualController: Bool { get }

    func update(input: InputSystem.InputSnapshot, viewportRectPxTopLeft: CGRect)
    func renderOutput(display: PresentationSystem.DisplayState, viewportLayout: ViewportSystem.ViewportLayout) -> SceneRenderOutput
    func onMenuVisibilityChanged(isVisible: Bool, rawPressedKeys: Set<InputSystem.KeyCode>)
}
```

#### 修改后

```swift
// File: GameEngine_Ver_1/Runtime/Scenes/GameScene.swift
// Type: struct SceneOverlayUIContext
// 功能（修改后）：为“顶层 Scene”提供 overlay 构建上下文（ImmediateUI + RenderUIBuilder/自绘），以及 SceneStack enqueue 能力。
struct SceneOverlayUIContext {
    let ui: ImmediateUI
    let fontAtlas: CoreTextFontAtlas
    let display: PresentationSystem.DisplayState
    let windowSizePx: CGSize
    let rawInput: InputSystem.InputSnapshot
    let currentScene: GameScene
    let sceneStackDepth: Int
    let sceneEntries: [SceneSwitchEntry]
    let enqueue: (SceneStackAction) -> Void
    let requestOrientationLock: (PresentationSystem.OrientationLock) -> Void
}
```

```swift
// File: GameEngine_Ver_1/Runtime/Scenes/GameScene.swift
// Type: protocol GameScene
// 功能（修改后）：
// - `wantsHudOpenMenuButton`：允许 Scene 控制是否显示左上角 HUD “菜单”按钮（全屏编辑器关闭）。
// - `buildOverlayUI`：Scene 可选地输出自绘 overlay（RenderUIDrawList），EngineRuntime 统一合并。
protocol GameScene: AnyObject, DebugMenuSectionProviding {
    // ...
    var wantsVirtualController: Bool { get }
    var wantsHudOpenMenuButton: Bool { get }
    func buildOverlayUI(ctx: SceneOverlayUIContext) -> RenderUIDrawList?
    // ...
}

extension GameScene {
    var wantsHudOpenMenuButton: Bool { true }
    func buildOverlayUI(ctx: SceneOverlayUIContext) -> RenderUIDrawList? { nil }
}
```

---

### C) `MenuScene`：通过 `buildOverlayUI` 适配新的 overlay hook；iOS 菜单加入编辑器入口

#### 修改前

```swift
// File: GameEngine_Ver_1/Runtime/Scenes/MenuScene.swift
// Type: MenuScene
// 功能（修改前）：MenuScene 本身不输出 overlay；由 EngineRuntime 在 “menu on top” 时直接调用 `buildUI(...)`。
final class MenuScene: GameScene {
    // ...
    func buildUI(ui: ImmediateUI, ctx: BuildContext) { /* ... */ }
}
```

```swift
// File: GameEngine_Ver_1/Runtime/Scenes/MenuScene.swift
// Type: MenuScene
// Function: buildUI(ui:ctx:)
// 功能（修改前）：iOS 平台 section 只有强制横屏开关，无布局编辑入口。
nodes: { [requestOrientationLock = ctx.requestOrientationLock] in
    [
        .toggleBool(
            id: "platform.ios.forceLandscapeOnLaunch",
            title: "启动强制横屏 / Force Landscape on Launch",
            get: { IOSOrientationPolicy.forceLandscapeOnLaunch },
            set: { newValue in
                IOSOrientationPolicy.forceLandscapeOnLaunch = newValue
                requestOrientationLock(newValue ? .landscapeOnly : .unlock)
            }
        )
    ]
}
```

#### 修改后

```swift
// File: GameEngine_Ver_1/Runtime/Scenes/MenuScene.swift
// Type: MenuScene
// Function: buildOverlayUI(ctx:)
// 功能（修改后）：MenuScene 实现 `buildOverlayUI`，将 overlay 构建统一走 Scene hook（内部仍复用 `buildUI`）。
func buildOverlayUI(ctx: SceneOverlayUIContext) -> RenderUIDrawList? {
    buildUI(ui: ctx.ui, ctx: BuildContext(
        display: ctx.display,
        windowSizePx: ctx.windowSizePx,
        rawPressedKeys: ctx.rawInput.pressedKeys,
        currentScene: ctx.currentScene,
        sceneStackDepth: ctx.sceneStackDepth,
        entries: ctx.sceneEntries,
        enqueue: ctx.enqueue,
        requestOrientationLock: ctx.requestOrientationLock
    ))
    return nil
}
```

```swift
// File: GameEngine_Ver_1/Runtime/Scenes/MenuScene.swift
// Type: MenuScene
// Function: buildUI(ui:ctx:)
// 功能（修改后）：iOS 平台 section 新增“虚拟按键布局编辑器”入口（先 pop 菜单，再 push 全屏编辑 Scene）。
nodes: { [requestOrientationLock = ctx.requestOrientationLock, enqueue = ctx.enqueue] in
    [
        .toggleBool(
            id: "platform.ios.forceLandscapeOnLaunch",
            title: "启动强制横屏 / Force Landscape on Launch",
            get: { IOSOrientationPolicy.forceLandscapeOnLaunch },
            set: { newValue in
                IOSOrientationPolicy.forceLandscapeOnLaunch = newValue
                requestOrientationLock(newValue ? .landscapeOnly : .unlock)
            }
        ),
        .action(
            id: "platform.ios.virtualControlsLayoutEditor",
            title: "虚拟按键布局编辑器 / Virtual Controls Layout",
            run: {
                enqueue(.pop) // close menu
                enqueue(.push(VirtualControlsLayoutEditorScene()))
            }
        ),
    ]
}
```

---

### D) `EngineRuntime.tickRenderFrame()`：统一合并 ImmediateUI / SceneOverlay / VirtualControls；修正“关闭菜单”回调目标 Scene

#### 修改前（节选）

```swift
// File: GameEngine_Ver_1/Runtime/EngineRuntime.swift
// Type: EngineRuntime
// Function: tickRenderFrame()
// 功能（修改前）：
// - 只有当 MenuScene 在顶层时，才会调用 `menuScene.buildUI(...)`。
// - mergedDrawList 只合并 ImmediateUI + VirtualControls。
var isMenuOnTopNow = (sceneStack.top.sceneId == MenuScene.sceneIdStatic)
if isMenuOnTopNow {
    let current = sceneStack.topNonMenu
    menuScene.buildUI(ui: ui, ctx: MenuScene.BuildContext(
        display: display,
        windowSizePx: windowSizePx,
        rawPressedKeys: rawInput.pressedKeys,
        currentScene: current,
        sceneStackDepth: sceneStack.scenes.count,
        entries: menuSceneEntries,
        enqueue: { [weak self] action in self?.sceneStack.enqueue(action) },
        requestOrientationLock: { [weak self] lock in
            guard let self else { return }
            self.presentation.enqueueOrientationLock(lock)
            self.presentation.flushControlCommands()
        }
    ))
}

let immediateDrawList = ui.endFrame()
var mergedDrawList = RenderUIDrawList()
if !immediateDrawList.isEmpty { mergedDrawList.append(immediateDrawList) }
if let vc = virtualControlsOut, !vc.drawList.isEmpty { mergedDrawList.append(vc.drawList) }
```

#### 修改后（节选）

```swift
// File: GameEngine_Ver_1/Runtime/EngineRuntime.swift
// Type: EngineRuntime
// Function: tickRenderFrame()
// 功能（修改后）：
// - 构造 `SceneOverlayUIContext` 并调用 `sceneStack.top.buildOverlayUI(...)`，把 overlay 责任交给 Scene。
// - HUD “菜单”按钮受 `sceneStack.top.wantsHudOpenMenuButton` 控制。
// - mergedDrawList 合并 ImmediateUI + SceneOverlay + VirtualControls。
let makeOverlayCtx: () -> SceneOverlayUIContext = { [unowned self] in
    SceneOverlayUIContext(
        ui: ui,
        fontAtlas: uiFontAtlas,
        display: display,
        windowSizePx: windowSizePx,
        rawInput: rawInput,
        currentScene: sceneStack.topNonMenu,
        sceneStackDepth: sceneStack.scenes.count,
        sceneEntries: menuSceneEntries,
        enqueue: { [weak self] action in self?.sceneStack.enqueue(action) },
        requestOrientationLock: { [weak self] (lock: PresentationSystem.OrientationLock) in
            guard let self else { return }
            self.presentation.enqueueOrientationLock(lock)
            self.presentation.flushControlCommands()
        }
    )
}

var isMenuOnTopNow = (sceneStack.top.sceneId == MenuScene.sceneIdStatic)
var sceneOverlayDrawList = sceneStack.top.buildOverlayUI(ctx: makeOverlayCtx()) ?? RenderUIDrawList()

if !isMenuOnTopNow, sceneStack.top.wantsHudOpenMenuButton {
    let safeLeftPx = display.safeAreaInsets.left * s
    let safeTopPx = display.safeAreaInsets.top * s
    let marginPx = 12 * s
    let w = 96 * s
    let h = ui.style.widgetHeight
    let r = CGRect(x: safeLeftPx + marginPx, y: safeTopPx + marginPx, width: w, height: h)
    if ui.buttonAt("菜单##hud.openMenu", rectPx: r) {
        sceneStack.enqueue(.push(menuScene))
        // Apply immediately so this frame also blocks gameplay input (matches old menu behavior).
        sceneStack.applyPendingActions()
        isMenuOnTopNow = (sceneStack.top.sceneId == MenuScene.sceneIdStatic)
        if isMenuOnTopNow {
            sceneStack.topNonMenu.onMenuVisibilityChanged(isVisible: true, rawPressedKeys: rawInput.pressedKeys)
            // Build menu overlay immediately in the same frame.
            sceneOverlayDrawList = sceneStack.top.buildOverlayUI(ctx: makeOverlayCtx()) ?? RenderUIDrawList()
        }
    }
}

let immediateDrawList = ui.endFrame()
var mergedDrawList = RenderUIDrawList()
if !immediateDrawList.isEmpty { mergedDrawList.append(immediateDrawList) }
if !sceneOverlayDrawList.isEmpty { mergedDrawList.append(sceneOverlayDrawList) }
if let vc = virtualControlsOut, !vc.drawList.isEmpty { mergedDrawList.append(vc.drawList) }
```

```swift
// File: GameEngine_Ver_1/Runtime/EngineRuntime.swift
// Type: EngineRuntime
// Function: tickRenderFrame()
// 功能（修改后）：修正关闭菜单时 `onMenuVisibilityChanged` 的通知目标，确保回调发送给“菜单下方的那个 Scene”，而不是新 push 的 overlay scene。
let wasMenuOnTop = isMenuOnTopNow
let menuUnderSceneBeforeApply = sceneStack.topNonMenu
sceneStack.applyPendingActions()
let isMenuOnTopAfter = (sceneStack.top.sceneId == MenuScene.sceneIdStatic)
if wasMenuOnTop != isMenuOnTopAfter {
    let targetScene = wasMenuOnTop ? menuUnderSceneBeforeApply : sceneStack.topNonMenu
    targetScene.onMenuVisibilityChanged(isVisible: isMenuOnTopAfter, rawPressedKeys: rawInput.pressedKeys)
}
```

---

### E) 新增 `VirtualControlsLayout` + `IOSVirtualControlsLayoutPolicy`：布局数据模型（points）+ UserDefaults JSON 持久化

#### 修改前

```swift
// File: GameEngine_Ver_1/Runtime/VirtualControlsLayout.swift
// 功能（修改前）：文件不存在；虚拟按键位置/大小只能通过 VirtualControlsSystem 的硬编码 config 计算。
```

```swift
// File: GameEngine_Ver_1/Platforms/iOS/IOSVirtualControlsLayoutPolicy.swift
// 功能（修改前）：文件不存在；无持久化的虚拟按键布局。
```

#### 修改后（节选）

```swift
// File: GameEngine_Ver_1/Runtime/VirtualControlsLayout.swift
// Type: VirtualControlsLayout / VirtualControlsLayoutMath
// 功能（修改后）：
// - 布局以 points 存储（与像素解耦），并锚定 safe-area 的 bottomLeft/bottomRight 角。
// - `geometry(...)` 负责将 points -> px（使用 display.scale + safeAreaInsets）。
struct VirtualControlsLayout: Codable, Equatable {
    var version: Int
    var dpad: VirtualControlsElementLayout
    var buttonA: VirtualControlsElementLayout

    static func `default`(
        marginPts: Double = 18,
        dpadRadiusPts: Double = 84,
        buttonARadiusPts: Double = 58
    ) -> VirtualControlsLayout {
        VirtualControlsLayout(
            version: 1,
            dpad: VirtualControlsElementLayout(
                anchor: .bottomLeft,
                centerOffsetXPts: marginPts + dpadRadiusPts,
                centerOffsetYPts: marginPts + dpadRadiusPts,
                radiusPts: dpadRadiusPts
            ),
            buttonA: VirtualControlsElementLayout(
                anchor: .bottomRight,
                centerOffsetXPts: marginPts + buttonARadiusPts,
                centerOffsetYPts: marginPts + buttonARadiusPts,
                radiusPts: buttonARadiusPts
            )
        )
    }
}

enum VirtualControlsLayoutMath {
    static func geometry(layout: VirtualControlsElementLayout,
                         display: PresentationSystem.DisplayState,
                         windowSizePx: CGSize) -> VirtualControlsElementGeometry {
        let s = max(1.0, display.scale)
        let origin = anchorOriginPx(anchor: layout.anchor, display: display, windowSizePx: windowSizePx)

        let dx = CGFloat(layout.centerOffsetXPts) * s
        let dy = CGFloat(layout.centerOffsetYPts) * s
        let r = max(1.0, CGFloat(layout.radiusPts) * s)

        let center: CGPoint = {
            switch layout.anchor {
            case .bottomLeft:
                return CGPoint(x: origin.x + dx, y: origin.y - dy)
            case .bottomRight:
                return CGPoint(x: origin.x - dx, y: origin.y - dy)
            }
        }()

        let rect = CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2)
        return VirtualControlsElementGeometry(centerPx: center, radiusPx: r, containerRectPx: rect)
    }
}
```

```swift
// File: GameEngine_Ver_1/Platforms/iOS/IOSVirtualControlsLayoutPolicy.swift
// Type: IOSVirtualControlsLayoutPolicy
// 功能（修改后）：使用 UserDefaults 存 JSON（key: GameEngine_Ver_1.virtualControlsLayout.v1），并做内存缓存避免每帧 decode。
enum IOSVirtualControlsLayoutPolicy {
    static let userDefaultsKeyLayoutV1 = "GameEngine_Ver_1.virtualControlsLayout.v1"
    private static var cached: VirtualControlsLayout? = nil

    static var layout: VirtualControlsLayout {
        get {
            if let cached { return cached }
            if let data = UserDefaults.standard.data(forKey: userDefaultsKeyLayoutV1),
               let decoded = try? JSONDecoder().decode(VirtualControlsLayout.self, from: data) {
                cached = decoded
                return decoded
            }
            let def = VirtualControlsLayout.default()
            cached = def
            return def
        }
        set {
            cached = newValue
            if let data = try? JSONEncoder().encode(newValue) {
                UserDefaults.standard.set(data, forKey: userDefaultsKeyLayoutV1)
            }
        }
    }
}
```

---

### F) `VirtualControlsSystem.step(...)`：由“硬编码 safe-area 计算”改为“读取 layout 并计算几何”

#### 修改前（节选）

```swift
// File: GameEngine_Ver_1/Runtime/VirtualControlsSystem.swift
// Type: VirtualControlsSystem
// Function: step(input:display:windowSizePx:fontAtlas:)
// 功能（修改前）：中心点/半径由 config + safeAreaInsets 直接算出（无法持久化/编辑）。
let s = max(1, display.scale)
let safe = display.safeAreaInsets
let safeLeftPx = safe.left * s
let safeRightPx = safe.right * s
let safeBottomPx = safe.bottom * s

let marginPx = config.marginPx * s
let dpadRadiusPx = config.dpadRadiusPx * s
let dpadThumbRadiusPx = config.dpadThumbRadiusPx * s
let jumpRadiusPx = config.jumpRadiusPx * s

let dpadCenter = CGPoint(
    x: safeLeftPx + marginPx + dpadRadiusPx,
    y: windowSizePx.height - safeBottomPx - marginPx - dpadRadiusPx
)
let jumpCenter = CGPoint(
    x: windowSizePx.width - safeRightPx - marginPx - jumpRadiusPx,
    y: windowSizePx.height - safeBottomPx - marginPx - jumpRadiusPx
)
```

#### 修改后（节选）

```swift
// File: GameEngine_Ver_1/Runtime/VirtualControlsSystem.swift
// Type: VirtualControlsSystem
// Function: step(input:display:windowSizePx:fontAtlas:)
// 功能（修改后）：iOS 下从 `IOSVirtualControlsLayoutPolicy.layout` 读取布局；使用 `VirtualControlsLayoutMath.geometry(...)` 得到 center/radius。
let s = max(1, display.scale)

let layout: VirtualControlsLayout = {
#if os(iOS)
    return IOSVirtualControlsLayoutPolicy.layout
#else
    return VirtualControlsLayout.default(
        marginPts: Double(config.marginPx),
        dpadRadiusPts: Double(config.dpadRadiusPx),
        buttonARadiusPts: Double(config.jumpRadiusPx)
    )
#endif
}()

let dpadGeom = VirtualControlsLayoutMath.geometry(layout: layout.dpad, display: display, windowSizePx: windowSizePx)
let jumpGeom = VirtualControlsLayoutMath.geometry(layout: layout.buttonA, display: display, windowSizePx: windowSizePx)

let dpadCenter = dpadGeom.centerPx
let dpadRadiusPx = dpadGeom.radiusPx
let jumpCenter = jumpGeom.centerPx
let jumpRadiusPx = jumpGeom.radiusPx

let dpadThumbRadiusPx: CGFloat = {
    let ratio = config.dpadThumbRadiusPx / max(1.0, config.dpadRadiusPx)
    let r = dpadRadiusPx * ratio
    return max(10 * s, min(dpadRadiusPx * 0.6, r))
}()
```

---

### G) 新增 `VirtualControlsLayoutEditorScene`：全屏编辑/保存退出（Scene overlay 自绘）

#### 修改前

```swift
// File: GameEngine_Ver_1/Runtime/Scenes/VirtualControlsLayoutEditorScene.swift
// 功能（修改前）：文件不存在；无法在运行时编辑/保存虚拟按键布局。
```

#### 修改后（节选）

```swift
// File: GameEngine_Ver_1/Runtime/Scenes/VirtualControlsLayoutEditorScene.swift
// Type: VirtualControlsLayoutEditorScene
// Function: buildOverlayUI(ctx:)
// 功能（修改后）：
// - 通过 `SceneOverlayUIContext.rawInput.touches` 处理点击选中/拖拽/slider 调半径/右上保存。
// - 保存：`IOSVirtualControlsLayoutPolicy.layout = draftLayout`，然后 `ctx.enqueue(.pop)` 退出。
// - overlay 通过 `RenderUIBuilder` 自绘（不依赖 ImmediateUI），并高亮外接矩形容器。
for t in ctx.rawInput.touches {
    let p = t.positionPx
    switch t.phase {
    case .began:
        if saveTouchId == nil, saveRect.contains(p) {
            saveTouchId = t.id
            saveTouchStartPosPx = p
            saveTouchCancelled = false
            continue
        }

        if sliderTouchId == nil, let sel = selected, trackHitRect.contains(p) {
            sliderTouchId = t.id
            let rr = radiusRangePts(for: sel)
            let frac = min(1.0, max(0.0, (p.x - trackRect.minX) / max(1.0, trackRect.width)))
            var l = getLayout(sel)
            l.radiusPts = rr.min + Double(frac) * (rr.max - rr.min)
            // Keep center, but clamp inside safe area for the new radius.
            let g = VirtualControlsLayoutMath.geometry(layout: l, display: display, windowSizePx: windowSizePx)
            let clamped = VirtualControlsLayoutMath.clampCenterPx(
                centerPx: g.centerPx,
                radiusPx: g.radiusPx,
                display: display,
                windowSizePx: windowSizePx
            )
            VirtualControlsLayoutMath.setCenterPx(clamped, layout: &l, display: display, windowSizePx: windowSizePx)
            setLayout(sel, l)
            continue
        }

        if dragTouchId == nil {
            let dpadG = geometry(.dpad)
            let aG = geometry(.buttonA)
            if insideCircle(p, dpadG.centerPx, r: dpadG.radiusPx * 1.15) {
                selected = .dpad
                dragTouchId = t.id
                dragStartTouchPosPx = p
                dragStartCenterPx = dpadG.centerPx
                continue
            }
            if insideCircle(p, aG.centerPx, r: aG.radiusPx * 1.15) {
                selected = .buttonA
                dragTouchId = t.id
                dragStartTouchPosPx = p
                dragStartCenterPx = aG.centerPx
                continue
            }
        }

    case .moved:
        if t.id == saveTouchId, !saveTouchCancelled {
            let moved2 = dist2(p, saveTouchStartPosPx)
            let thresh = 14 * s
            if moved2 > thresh * thresh {
                saveTouchCancelled = true
            }
        }

        if t.id == sliderTouchId, let sel = selected {
            let rr = radiusRangePts(for: sel)
            let frac = min(1.0, max(0.0, (p.x - trackRect.minX) / max(1.0, trackRect.width)))
            var l = getLayout(sel)
            l.radiusPts = rr.min + Double(frac) * (rr.max - rr.min)
            let g = VirtualControlsLayoutMath.geometry(layout: l, display: display, windowSizePx: windowSizePx)
            let clamped = VirtualControlsLayoutMath.clampCenterPx(
                centerPx: g.centerPx,
                radiusPx: g.radiusPx,
                display: display,
                windowSizePx: windowSizePx
            )
            VirtualControlsLayoutMath.setCenterPx(clamped, layout: &l, display: display, windowSizePx: windowSizePx)
            setLayout(sel, l)
        } else if t.id == dragTouchId, let sel = selected {
            let delta = CGPoint(x: p.x - dragStartTouchPosPx.x, y: p.y - dragStartTouchPosPx.y)
            let newCenter = CGPoint(x: dragStartCenterPx.x + delta.x, y: dragStartCenterPx.y + delta.y)
            let g = geometry(sel)
            let clamped = VirtualControlsLayoutMath.clampCenterPx(
                centerPx: newCenter,
                radiusPx: g.radiusPx,
                display: display,
                windowSizePx: windowSizePx
            )
            var l = getLayout(sel)
            VirtualControlsLayoutMath.setCenterPx(clamped, layout: &l, display: display, windowSizePx: windowSizePx)
            setLayout(sel, l)
        }

    case .ended, .cancelled:
        if t.id == sliderTouchId {
            sliderTouchId = nil
        }
        if t.id == dragTouchId {
            dragTouchId = nil
        }
        if t.id == saveTouchId {
            if !saveTouchCancelled, saveRect.contains(p) {
                IOSVirtualControlsLayoutPolicy.layout = draftLayout
                ctx.enqueue(.pop)
            }
            saveTouchId = nil
            saveTouchCancelled = false
        }
    }
}
```

#### 修改后（绘制节选）

```swift
// File: GameEngine_Ver_1/Runtime/Scenes/VirtualControlsLayoutEditorScene.swift
// Type: VirtualControlsLayoutEditorScene
// Function: buildOverlayUI(ctx:)
// 功能（修改后）：使用 `RenderUIBuilder` 自绘 overlay，并高亮“外接矩形容器”（containerRectPx），同时绘制 slider 与保存按钮。
let dpadG = geometry(.dpad)
let aG = geometry(.buttonA)

var b = RenderUIBuilder(fontAtlas: ctx.fontAtlas)

// Dim background (keep gameplay visible).
b.addFilledRect(CGRect(origin: .zero, size: windowSizePx), color: SIMD4<Float>(0, 0, 0, 0.28))

func drawElement(id: VirtualControlsElementId, geom g: VirtualControlsElementGeometry) {
    let isSel = (selected == id)
    let strokeWidth: CGFloat = isSel ? (3 * s) : max(1, s)
    let boxStroke = isSel ? SIMD4<Float>(1.0, 0.9, 0.2, 0.95) : SIMD4<Float>(1.0, 1.0, 1.0, 0.22)
    let ringStroke = SIMD4<Float>(1.0, 1.0, 1.0, isSel ? 0.35 : 0.22)

    b.addStrokeRect(g.containerRectPx, color: boxStroke, thickness: strokeWidth)
    b.addFilledCircle(centerPx: g.centerPx, radiusPx: g.radiusPx + max(1, s), color: ringStroke, segments: 40)

    switch id {
    case .dpad:
        let bg = SIMD4<Float>(0.0, 0.0, 0.0, 0.22)
        let thumb = SIMD4<Float>(1.0, 1.0, 1.0, 0.16)
        b.addFilledCircle(centerPx: g.centerPx, radiusPx: g.radiusPx, color: bg, segments: 40)
        b.addFilledCircle(centerPx: g.centerPx, radiusPx: g.radiusPx * 0.40, color: thumb, segments: 32)
    case .buttonA:
        let base = SIMD4<Float>(0.15, 0.55, 1.0, 0.28)
        b.addFilledCircle(centerPx: g.centerPx, radiusPx: g.radiusPx, color: base, segments: 40)
        b.addCenteredText("A", centerPx: g.centerPx, color: SIMD4<Float>(1, 1, 1, 0.90))
    }
}

drawElement(id: .dpad, geom: dpadG)
drawElement(id: .buttonA, geom: aG)

// Slider thumb (radius) + Save button.
if let sel = selected {
    let rr = radiusRangePts(for: sel)
    let v = getLayout(sel).radiusPts
    let frac = CGFloat((v - rr.min) / max(1e-6, (rr.max - rr.min)))
    let x = trackRect.minX + min(trackRect.width, max(0, trackRect.width * frac))
    let thumbRect = CGRect(x: x - (6 * s), y: trackRect.minY - (6 * s), width: 12 * s, height: trackRect.height + 12 * s)
    b.addFilledRect(thumbRect, color: SIMD4<Float>(1, 0.9, 0.2, 0.95))
}

let saveBg = (saveTouchId != nil && !saveTouchCancelled)
    ? SIMD4<Float>(0.15, 0.55, 1.0, 0.85)
    : SIMD4<Float>(0.15, 0.55, 1.0, 0.70)
b.addFilledRect(saveRect, color: saveBg)
b.addStrokeRect(saveRect, color: SIMD4<Float>(1, 1, 1, 0.18), thickness: max(1, s))
b.addCenteredText("保存", centerPx: CGPoint(x: saveRect.midX, y: saveRect.midY), color: SIMD4<Float>(1, 1, 1, 0.92))
```

---

## 验证

```bash
# File: commit_records/20260225_203932_ios_virtual_controls_layout_editor_scheme3.md
# Command: swiftc -typecheck (包含本次新增但未被 git ls-files 收录的 Swift 文件路径)
swiftc -typecheck \
  GameEngine_Ver_1/Runtime/Scenes/SceneSwitchEntry.swift \
  GameEngine_Ver_1/Runtime/VirtualControlsLayout.swift \
  GameEngine_Ver_1/Platforms/iOS/IOSVirtualControlsLayoutPolicy.swift \
  GameEngine_Ver_1/Runtime/Scenes/VirtualControlsLayoutEditorScene.swift \
  $(git ls-files 'GameEngine_Ver_1/*.swift' 'GameEngine_Ver_1/**/*.swift')
```

