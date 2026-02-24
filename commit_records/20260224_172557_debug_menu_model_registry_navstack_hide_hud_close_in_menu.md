20260224_172557_debug_menu_model_registry_navstack_hide_hud_close_in_menu

## Summary

- **Goal**:
  - 将当前“菜单”从 `EngineRuntime.tickRenderFrame()` 内部的**顺序拼接**，升级为**数据驱动菜单树（方案3）+ 注册式 Sections（方案4）**。
  - 菜单打开后：左上角 HUD 按钮**不显示**（不再显示为“关闭”）。
  - 将“关闭/退出菜单”的按钮移动到菜单面板内部。
- **Result**:
  - 新增 `DebugMenu` 运行时模块：`DebugMenuModel / DebugMenuRegistry / DebugMenuRenderer`（导航栈 push/pop）。
  - `Nier2BScene` 改为 `DebugMenuSectionProviding`，以数据节点形式提供菜单项（toggle/action/page）。
  - `ImmediateUI` 支持 ImGui 风格的隐藏 ID：`"显示文本##稳定ID"`（显示前半段，交互 ID 使用后半段），从根因上避免模块化后 label 重名导致的交互冲突。
  - `EngineRuntime` 完成接入：菜单面板内“关闭 / Close”，HUD 只在菜单关闭时显示“菜单”。

## Files

- **Added**:
  - `GameEngine_Ver_1/Runtime/DebugMenu/DebugMenuModel.swift`
  - `GameEngine_Ver_1/Runtime/DebugMenu/DebugMenuRegistry.swift`
  - `GameEngine_Ver_1/Runtime/DebugMenu/DebugMenuRenderer.swift`
- **Updated**:
  - `GameEngine_Ver_1/Runtime/EngineRuntime.swift`
  - `GameEngine_Ver_1/Runtime/Nier2BScene.swift`
  - `GameEngine_Ver_1/Rendering/ImmediateUI.swift`

## Change

### 1) Runtime 菜单：从“顺序拼接”改为“数据驱动 + provider 注册 + 导航栈渲染”

- **File**: `GameEngine_Ver_1/Runtime/EngineRuntime.swift`
- **Function**: `EngineRuntime.tickRenderFrame()`

#### Before（顺序拼接 + HUD 在菜单打开时显示为“关闭”）

```swift
// File: GameEngine_Ver_1/Runtime/EngineRuntime.swift  Function: EngineRuntime.tickRenderFrame()
// Before: 菜单 UI 与 HUD 按钮逻辑直接写在 tickRenderFrame 内，label 同时承担“显示文本+交互ID”。

private var isMenuVisible: Bool = false

// ESC toggle
#if os(macOS)
let escKeyCode = 53
if rawInput.pressedKeys.contains(escKeyCode), !prevPressedKeys.contains(escKeyCode) {
    isMenuVisible.toggle()
    demoScene.onMenuVisibilityChanged(isVisible: isMenuVisible, rawPressedKeys: rawInput.pressedKeys)
}
prevPressedKeys = rawInput.pressedKeys
#endif

let menuVisibleBeforeUI = isMenuVisible

if isMenuVisible {
    ui.dimBackground()
    ui.beginMenuPanel(title: "菜单 / Menu", rectPx: panel)

    // “继续/Resume”作为关闭菜单入口
    if ui.button("继续 / Resume") {
        isMenuVisible = false
        demoScene.onMenuVisibilityChanged(isVisible: isMenuVisible, rawPressedKeys: rawInput.pressedKeys)
    }

    // 直接让场景顺序拼接控件
    demoScene.buildMenu(ui: ui)
    ui.endPanel()
}

// HUD 按钮一直显示：菜单打开时 label=“关闭”
do {
    let label = isMenuVisible ? "关闭" : "菜单"
    if ui.buttonAt(label, rectPx: r) {
        isMenuVisible.toggle()
        demoScene.onMenuVisibilityChanged(isVisible: isMenuVisible, rawPressedKeys: rawInput.pressedKeys)
    }
}
```

#### After（DebugMenu：模型 + Registry + Renderer；HUD 仅菜单关闭时显示）

```swift
// File: GameEngine_Ver_1/Runtime/EngineRuntime.swift  Function: EngineRuntime.tickRenderFrame()
// After: 菜单内容由 provider 注册（DebugMenuRegistry）聚合，Renderer 按导航栈渲染；
//       菜单打开时隐藏 HUD，关闭入口改为面板内按钮；可见性变更收敛到 setMenuVisible(...)。

private let debugMenuRegistry = DebugMenuRegistry()
private var debugMenuState = DebugMenuState()

// init(): 注册 provider（可插拔扩展点）
debugMenuRegistry.register(provider: demoScene)

// ESC toggle（统一走 toggleMenuVisible）
if rawInput.pressedKeys.contains(escKeyCode), !prevPressedKeys.contains(escKeyCode) {
    toggleMenuVisible(rawPressedKeys: rawInput.pressedKeys)
}

let menuVisibleBeforeUI = debugMenuState.isVisible

if debugMenuState.isVisible {
    ui.dimBackground()

    let sections = debugMenuRegistry.sections()
    let title = DebugMenuRenderer.currentTitle(sections: sections, state: &debugMenuState)
    ui.beginMenuPanel(title: "\(title)##debugMenu.panel", rectPx: panel)

    // 关闭入口在菜单面板内部
    if ui.button("关闭 / Close##debugMenu.action.close") {
        setMenuVisible(false, rawPressedKeys: rawInput.pressedKeys)
    }

    // 导航栈 + 节点渲染（Root -> Section -> Page）
    DebugMenuRenderer.renderContents(ui: ui, sections: sections, state: &debugMenuState)
    ui.endPanel()
}

// HUD 仅在菜单关闭时显示（打开菜单后左上角不显示按钮）
if !debugMenuState.isVisible {
    if ui.buttonAt("菜单##debugMenu.hud.open", rectPx: r) {
        setMenuVisible(true, rawPressedKeys: rawInput.pressedKeys)
    }
}
```

#### 可见性收敛（避免遗漏 onMenuVisibilityChanged 的副作用）

```swift
// File: GameEngine_Ver_1/Runtime/EngineRuntime.swift  Function: setMenuVisible(_:rawPressedKeys:)
// 功能：统一处理菜单开关副作用：输入历史同步 + 关闭时重置导航栈。

private func setMenuVisible(_ visible: Bool, rawPressedKeys: Set<InputSystem.KeyCode>) {
    guard debugMenuState.isVisible != visible else { return }
    debugMenuState.isVisible = visible
    if !visible {
        debugMenuState.resetNavigation()
    }
    demoScene.onMenuVisibilityChanged(isVisible: visible, rawPressedKeys: rawPressedKeys)
}
```

### 2) Scene 菜单：从 `buildMenu(ui:)` 改为 provider 输出 `DebugMenuSection / DebugMenuNode`

- **File**: `GameEngine_Ver_1/Runtime/Nier2BScene.swift`

#### Before（场景直接用 `ImmediateUI` 顺序拼接）

```swift
// File: GameEngine_Ver_1/Runtime/Nier2BScene.swift  Function: Nier2BScene.buildMenu(ui:)
// Before: 菜单项直接依赖 ImmediateUI 的 checkbox，并在这里手动读写 World 渲染组件。

func buildMenu(ui: ImmediateUI) {
    if var r = world.renderables[characterEntity] {
        var axes = r.debugDrawAxes
        if ui.checkbox("显示坐标轴 (Axes)", value: &axes) {
            r.debugDrawAxes = axes
            world.renderables[characterEntity] = r
        }

        var skel = r.debugDrawSkeleton
        if ui.checkbox("显示骨架 (Skeleton)", value: &skel) {
            r.debugDrawSkeleton = skel
            world.renderables[characterEntity] = r
        }
    }
}
```

#### After（场景实现 provider：只提供数据节点；渲染由 Renderer 统一负责）

```swift
// File: GameEngine_Ver_1/Runtime/Nier2BScene.swift  Function: Nier2BScene.debugMenuSections()
// After: 以 DebugMenuSection/Node 描述菜单结构；闭包捕获实时状态（get/set），让菜单系统可聚合/可分层。

final class Nier2BScene: DebugMenuSectionProviding {
    func debugMenuSections() -> [DebugMenuSection] {
        [
            DebugMenuSection(
                id: "nier2b.render",
                title: "渲染 / Render",
                order: 100,
                nodes: { [weak self] in
                    self?.debugMenuRenderNodes() ?? []
                }
            ),
        ]
    }

    private func debugMenuRenderNodes() -> [DebugMenuNode] {
        [
            .toggleBool(
                id: "nier2b.render.axes",
                title: "显示坐标轴 (Axes)",
                get: { [weak self] in
                    guard let self, let r = self.world.renderables[self.characterEntity] else { return false }
                    return r.debugDrawAxes
                },
                set: { [weak self] newValue in
                    guard let self, var r = self.world.renderables[self.characterEntity] else { return }
                    r.debugDrawAxes = newValue
                    self.world.renderables[self.characterEntity] = r
                }
            ),
            .toggleBool(
                id: "nier2b.render.skeleton",
                title: "显示骨架 (Skeleton)",
                get: { [weak self] in
                    guard let self, let r = self.world.renderables[self.characterEntity] else { return false }
                    return r.debugDrawSkeleton
                },
                set: { [weak self] newValue in
                    guard let self, var r = self.world.renderables[self.characterEntity] else { return }
                    r.debugDrawSkeleton = newValue
                    self.world.renderables[self.characterEntity] = r
                }
            ),
        ]
    }
}
```

### 3) ImmediateUI：支持 `"显示文本##稳定ID"`，把“显示文本”与“交互 ID”解耦

- **File**: `GameEngine_Ver_1/Rendering/ImmediateUI.swift`

#### Before（label 既是显示文本，也是交互 ID 种子）

```swift
// File: GameEngine_Ver_1/Rendering/ImmediateUI.swift  Function: ImmediateUI.button(_:widthPx:)
// Before: makeId(label) 与 drawText(label) 绑定在一起；模块化后 label 重名会导致控件交互冲突。

@discardableResult
func button(_ label: String, widthPx: CGFloat? = nil) -> Bool {
    let id = makeId(label)
    // ...
    drawText(label, topLeftPx: /* ... */, color: style.text)
    return clicked
}
```

#### After（解析 `##`：只显示前半段，ID 使用后半段）

```swift
// File: GameEngine_Ver_1/Rendering/ImmediateUI.swift  Function: splitLabel(_:)
// 功能：ImGui 风格隐藏 ID：label = "<display>##<stableId>"。
// - display: 绘制到屏幕上
// - stableId: 用于 makeId(...)，保证控件 ID 稳定且可避免重名冲突

private func splitLabel(_ label: String) -> (display: String, idSeed: String) {
    guard let r = label.range(of: "##") else { return (label, label) }
    let display = String(label[..<r.lowerBound])
    let idPart = String(label[r.upperBound...])
    let idSeed = idPart.isEmpty ? display : idPart
    return (display, idSeed)
}
```

```swift
// File: GameEngine_Ver_1/Rendering/ImmediateUI.swift  Function: ImmediateUI.button(_:widthPx:)
// After: drawText(display)；makeId(idSeed)。

@discardableResult
func button(_ label: String, widthPx: CGFloat? = nil) -> Bool {
    let (display, idSeed) = splitLabel(label)
    let id = makeId(idSeed)
    // ...
    drawText(display, topLeftPx: /* ... */, color: style.text)
    return clicked
}
```

### 4) DebugMenu 新增模块：模型/注册表/渲染器（导航栈）

#### 数据模型（Section + Node + State）

```swift
// File: GameEngine_Ver_1/Runtime/DebugMenu/DebugMenuModel.swift  Type: DebugMenuNode/DebugMenuSection/DebugMenuState
// 功能：以纯数据描述菜单结构；State 维护导航路径（root -> section -> page...）。

struct DebugMenuSection {
    let id: String
    let title: String
    let order: Int
    let nodes: () -> [DebugMenuNode]
}

enum DebugMenuNode {
    case page(id: String, title: String, children: [DebugMenuNode])
    case action(id: String, title: String, run: () -> Void)
    case toggleBool(id: String, title: String, get: () -> Bool, set: (Bool) -> Void)
}

struct DebugMenuState {
    var isVisible: Bool = false
    var path: [String] = [] // empty = root
}
```

#### 注册式聚合（provider 可插拔）

```swift
// File: GameEngine_Ver_1/Runtime/DebugMenu/DebugMenuRegistry.swift  Type: DebugMenuRegistry
// 功能：聚合多个 DebugMenuSectionProviding 的 sections，并按 order/title/id 排序。

protocol DebugMenuSectionProviding: AnyObject {
    func debugMenuSections() -> [DebugMenuSection]
}

final class DebugMenuRegistry {
    func register(provider: DebugMenuSectionProviding) { /* ... */ }
    func sections() -> [DebugMenuSection] { /* ... */ }
}
```

#### 渲染器（Root 列表 + Back + push/pop）

```swift
// File: GameEngine_Ver_1/Runtime/DebugMenu/DebugMenuRenderer.swift  Function: DebugMenuRenderer.renderContents(...)
// 功能：把 sections + state.path 渲染为 ImmediateUI 调用；支持进入子页/返回（导航栈）。

static func renderContents(ui: ImmediateUI, sections: [DebugMenuSection], state: inout DebugMenuState) {
    if state.canGoBack, ui.button("返回 / Back##debugMenu.nav.back") {
        state.pop()
    }

    if state.path.isEmpty {
        for s in sections {
            if ui.button("\(s.title)##debugMenu.section.\(s.id)") {
                state.push(s.id)
            }
        }
        return
    }

    let ctx = resolveContext(sections: sections, state: &state)
    for n in ctx.nodes {
        switch n {
        case .page(let id, let title, _):
            if ui.button("\(title)##\(id)") { state.push(id) }
        case .action(let id, let title, let run):
            if ui.button("\(title)##\(id)") { run() }
        case .toggleBool(let id, let title, let get, let set):
            var v = get()
            if ui.checkbox("\(title)##\(id)", value: &v) { set(v) }
        }
    }
}
```

## Verification

- **swiftc typecheck**（在当前环境无完整 Xcode，仅 CommandLineTools）：
  - `swiftc -typecheck -sdk "$(xcrun --sdk macosx --show-sdk-path)" GameEngine_Ver_1/**/*.swift` 通过（无新增编译错误）。

