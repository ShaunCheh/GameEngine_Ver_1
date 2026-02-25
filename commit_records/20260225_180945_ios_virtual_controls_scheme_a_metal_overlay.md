20260225_180945_ios_virtual_controls_scheme_a_metal_overlay

## 时间戳（来自系统 `date` 命令）

```bash
# File: commit_records/20260225_180945_ios_virtual_controls_scheme_a_metal_overlay.md
# Command: date +%Y%m%d_%H%M%S
20260225_180945
```

## 目标 / 背景

- 在 iOS 上实现**自绘虚拟按键（Metal UI overlay）**，替代系统 `GCVirtualController` 的不稳定多指行为（A 键 stuck / release 延迟）。
- 虚拟按键模块只接收“落在它上面”的触摸输入（hit-test + capture），并输出：
  - 左下 DPad：移动（W/A/S/D）
  - 右下 A：跳跃（Space=49）
  - 右侧拖动 Look：转镜头（注入 `pointerDeltaPx`）
- 显示/隐藏由 Scene 决定：`sceneStack.top.wantsVirtualController == true` 且**菜单不在顶层**时显示。

## 修改概览（文件清单）

- 新增：`GameEngine_Ver_1/Rendering/RenderUIBuilder.swift`
- 新增：`GameEngine_Ver_1/Runtime/VirtualControlsSystem.swift`
- 修改：`GameEngine_Ver_1/Rendering/RenderUI.swift`
- 修改：`GameEngine_Ver_1/Runtime/EngineRuntime.swift`
- 修改：`GameEngine_Ver_1/Runtime/Scenes/GameScene.swift`
- 修改：`GameEngine_Ver_1/Runtime/Nier2BScene.swift`
- 修改：`GameEngine_Ver_1/Systems/ThirdPersonControllerSystem.swift`
- 修改：`GameEngine_Ver_1/Platforms/iOS/iOSViewController.swift`

---

## 修改前 / 修改后（关键代码）

### A) `GameScene`：新增 `wantsVirtualController`（Scene 驱动虚拟按键显隐）

#### 修改前

```swift
// File: GameEngine_Ver_1/Runtime/Scenes/GameScene.swift
// Type: protocol GameScene
// 功能（修改前）：SceneStack 只有 pointer capture 意图；没有“是否需要虚拟按键”的 scene 信号。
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

#### 修改后

```swift
// File: GameEngine_Ver_1/Runtime/Scenes/GameScene.swift
// Type: protocol GameScene
// 功能（修改后）：新增 wantsVirtualController（默认 false），由 Scene 决定是否显示 iOS 虚拟按键。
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

extension GameScene {
    var wantsVirtualController: Bool { false }
}
```

---

### B) `Nier2BScene`：相机切换抽成函数 + DebugMenu 暴露开关 + `wantsVirtualController`

#### B1) `update(...)`：将 F/T 切换从“巨型 switch”抽为 `setFlyEnabled / setThirdPersonEnabled`

##### 修改前（节选）

```swift
// File: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Type: Nier2BScene
// Function: update(input:viewportRectPxTopLeft:)
// 功能（修改前）：F/T 切换逻辑写在 update 内部，依赖 worldUp 本地变量，并包含大段重复的同步逻辑。
#if os(macOS)
let prevKeys = prevPressedKeys
let worldUp = SIMD3<Float>(0, 0, 1)

let toggleFlyKeyCode = 3
if input.pressedKeys.contains(toggleFlyKeyCode), !prevKeys.contains(toggleFlyKeyCode) {
    switch cameraMode {
    case .fly:
        cameraMode = .orbit
        camera.setOrientation(flyCamera.orientation)
        camera.target = flyCamera.position + flyCamera.forward * camera.distance
    case .orbit:
        cameraMode = .fly
        flyCamera.position = camera.eye
        flyCamera.orientation = camera.orientation
    case .thirdPerson:
        cameraMode = .fly
        let pivot = thirdRig.pivot(for: objectPosition, worldUp: worldUp)
        flyCamera.position = thirdRig.eye
        if let q = makeNoRollOrientation(eye: thirdRig.eye, center: pivot, worldUp: worldUp) {
            flyCamera.orientation = q
        }
    }
}

let toggleThirdPersonKeyCode = 17
if input.pressedKeys.contains(toggleThirdPersonKeyCode), !prevKeys.contains(toggleThirdPersonKeyCode) {
    switch cameraMode {
    // ...（orbit/thirdPerson/fly 三分支，包含 motor reset、rig sync、physics body sync 等大量逻辑）...
    default: break
    }
}
#endif
```

##### 修改后（节选）

```swift
// File: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Type: Nier2BScene
// Function: update(input:viewportRectPxTopLeft:)
// 功能（修改后）：F/T 切换收敛到 setFlyEnabled / setThirdPersonEnabled，减少重复并复用到 DebugMenu。
#if os(macOS)
let prevKeys = prevPressedKeys

let toggleFlyKeyCode = 3
if input.pressedKeys.contains(toggleFlyKeyCode), !prevKeys.contains(toggleFlyKeyCode) {
    setFlyEnabled(cameraMode != .fly)
    print("[CameraMode] \(cameraMode)")
}

let toggleThirdPersonKeyCode = 17
if input.pressedKeys.contains(toggleThirdPersonKeyCode), !prevKeys.contains(toggleThirdPersonKeyCode) {
    setThirdPersonEnabled(cameraMode != .thirdPerson, pressedKeysForSync: input.pressedKeys)
    print("[CameraMode] \(cameraMode)")
}
#endif
```

#### B2) DebugMenu：新增 “相机 / Camera” 分组并挂载 Fly/ThirdPerson 开关

##### 修改前

```swift
// File: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Type: Nier2BScene
// Function: debugMenuSections()
// 功能（修改前）：只有“渲染 / Render”分组。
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
```

##### 修改后（节选）

```swift
// File: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Type: Nier2BScene
// Function: debugMenuSections() / debugMenuCameraNodes()
// 功能（修改后）：新增“相机 / Camera”分组，暴露 Fly/ThirdPerson 切换（同时驱动 wantsVirtualController）。
func debugMenuSections() -> [DebugMenuSection] {
    [
        DebugMenuSection(
            id: "nier2b.camera",
            title: "相机 / Camera",
            order: 90,
            nodes: { [weak self] in
                self?.debugMenuCameraNodes() ?? []
            }
        ),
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

private func debugMenuCameraNodes() -> [DebugMenuNode] {
    [
        .toggleBool(
            id: "nier2b.camera.fly",
            title: "飞行相机 / Fly (F)",
            get: { [weak self] in
                self?.cameraMode == .fly
            },
            set: { [weak self] newValue in
                self?.setFlyEnabled(newValue)
            }
        ),
        .toggleBool(
            id: "nier2b.camera.thirdPerson",
            title: "第三人称 / Third Person (T)",
            get: { [weak self] in
                self?.cameraMode == .thirdPerson
            },
            set: { [weak self] newValue in
                self?.setThirdPersonEnabled(newValue, pressedKeysForSync: [])
            }
        ),
    ]
}
```

#### B3) 新增 `wantsVirtualController`（第三人称时返回 true）

##### 修改前

```swift
// File: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Type: Nier2BScene
// 功能（修改前）：没有 wantsVirtualController。
var wantsPointerLockedToCenter: Bool {
    world.cameras.pointerCaptureWantsLockedCenter[cameraEntity] ?? (cameraMode == .fly || cameraMode == .thirdPerson)
}
```

##### 修改后

```swift
// File: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Type: Nier2BScene
// 功能（修改后）：第三人称时显示 iOS 虚拟按键。
var wantsPointerLockedToCenter: Bool {
    world.cameras.pointerCaptureWantsLockedCenter[cameraEntity] ?? (cameraMode == .fly || cameraMode == .thirdPerson)
}

var wantsVirtualController: Bool {
    cameraMode == .thirdPerson
}
```

---

### C) `ThirdPersonControllerSystem`：跨平台消费 WASD/Space（让 iOS 合成按键真正驱动移动/跳跃）

#### 修改前

```swift
// File: GameEngine_Ver_1/Systems/ThirdPersonControllerSystem.swift
// Type: enum ThirdPersonControllerSystem
// Function: computeIntent(world:input:entity:)
// 功能（修改前）：WASD/Space 仅在 #if os(macOS) 内生效；iOS 上 pressedKeys（即使被合成）也不会产生移动/跳跃意图。
#if os(macOS)
let kA = 0, kS = 1, kD = 2, kW = 13
if input.pressedKeys.contains(kD) { move.x += 1 }
if input.pressedKeys.contains(kA) { move.x -= 1 }
if input.pressedKeys.contains(kW) { move.y += 1 }
if input.pressedKeys.contains(kS) { move.y -= 1 }

let kSpace = 49
jumpEdge = input.pressedKeys.contains(kSpace) && !c.prevPressedKeys.contains(kSpace)
#endif
```

#### 修改后

```swift
// File: GameEngine_Ver_1/Systems/ThirdPersonControllerSystem.swift
// Type: enum ThirdPersonControllerSystem
// Function: computeIntent(world:input:entity:)
// 功能（修改后）：将按键消费提升为跨平台（保持与 macOS keycode 对齐），iOS 虚拟按键合成的 pressedKeys 可直接驱动 intent。
let kA = 0, kS = 1, kD = 2, kW = 13
if input.pressedKeys.contains(kD) { move.x += 1 }
if input.pressedKeys.contains(kA) { move.x -= 1 }
if input.pressedKeys.contains(kW) { move.y += 1 }
if input.pressedKeys.contains(kS) { move.y -= 1 }

let kSpace = 49
jumpEdge = input.pressedKeys.contains(kSpace) && !c.prevPressedKeys.contains(kSpace)
```

---

### D) `RenderUIDrawList`：新增合并工具（菜单/HUD drawList + 虚拟按键 drawList）

#### 修改前

```swift
// File: GameEngine_Ver_1/Rendering/RenderUI.swift
// Type: struct RenderUIDrawList / struct RenderUIFrame
// 功能（修改前）：没有 append/merge，UI overlay 只能来自单一 drawList 构建路径。
struct RenderUIDrawList: Equatable {
    var vertices: [RenderUIVertex]
    var indices: [UInt32]
    var cmds: [RenderUIDrawCmd]

    init(vertices: [RenderUIVertex] = [], indices: [UInt32] = [], cmds: [RenderUIDrawCmd] = []) {
        self.vertices = vertices
        self.indices = indices
        self.cmds = cmds
    }

    var isEmpty: Bool { vertices.isEmpty || indices.isEmpty || cmds.isEmpty }
}

/// Optional UI overlay payload for a single `RenderFrame`.
struct RenderUIFrame {
    var drawList: RenderUIDrawList
    var atlasTexture: MTLTexture

    init(drawList: RenderUIDrawList, atlasTexture: MTLTexture) {
        self.drawList = drawList
        self.atlasTexture = atlasTexture
    }
}
```

#### 修改后（新增 extension）

```swift
// File: GameEngine_Ver_1/Rendering/RenderUI.swift
// Type: extension RenderUIDrawList
// 功能（修改后）：追加 other drawList 时重基 indices 与 cmd.indexOffset，支持多个 UI 来源合并绘制。
extension RenderUIDrawList {
    mutating func append(_ other: RenderUIDrawList) {
        guard !other.vertices.isEmpty, !other.indices.isEmpty, !other.cmds.isEmpty else { return }

        let vertexBase = UInt32(vertices.count)
        let indexBase = indices.count

        vertices.append(contentsOf: other.vertices)
        indices.append(contentsOf: other.indices.map { $0 &+ vertexBase })

        for c in other.cmds {
            cmds.append(RenderUIDrawCmd(
                indexOffset: indexBase + c.indexOffset,
                indexCount: c.indexCount,
                scissorRectPxTopLeft: c.scissorRectPxTopLeft
            ))
        }
    }

    static func merged(_ a: RenderUIDrawList, _ b: RenderUIDrawList) -> RenderUIDrawList {
        var out = a
        out.append(b)
        return out
    }
}
```

---

### E) 新增 `RenderUIBuilder`：直接构建 `RenderUIDrawList`（不依赖 ImmediateUI）

#### 修改前

```text
# File: GameEngine_Ver_1/Rendering/RenderUIBuilder.swift
# 功能（修改前）：文件不存在。
(不存在)
```

#### 修改后（完整文件）

```swift
// File: GameEngine_Ver_1/Rendering/RenderUIBuilder.swift
// Type: struct RenderUIBuilder
// 功能（修改后）：提供 rect/circle/text 基础绘制，输出单 cmd 的 RenderUIDrawList（scissor=nil）。
import CoreGraphics
import simd

struct RenderUIBuilder {
    private let solidUV: SIMD2<Float>
    private let fontAtlas: CoreTextFontAtlas?

    private(set) var vertices: [RenderUIVertex] = []
    private(set) var indices: [UInt32] = []

    init(fontAtlas: CoreTextFontAtlas?) {
        self.fontAtlas = fontAtlas
        self.solidUV = fontAtlas?.solidUV ?? SIMD2<Float>(0, 0)
    }

    var isEmpty: Bool { vertices.isEmpty || indices.isEmpty }

    mutating func addFilledRect(_ rect: CGRect, color: SIMD4<Float>) {
        guard rect.width > 0, rect.height > 0 else { return }

        let x0 = Float(rect.minX), y0 = Float(rect.minY)
        let x1 = Float(rect.maxX), y1 = Float(rect.maxY)
        let base = UInt32(vertices.count)

        vertices.append(RenderUIVertex(posPx: SIMD2<Float>(x0, y0), uv: solidUV, color: color))
        vertices.append(RenderUIVertex(posPx: SIMD2<Float>(x1, y0), uv: solidUV, color: color))
        vertices.append(RenderUIVertex(posPx: SIMD2<Float>(x1, y1), uv: solidUV, color: color))
        vertices.append(RenderUIVertex(posPx: SIMD2<Float>(x0, y1), uv: solidUV, color: color))
        indices.append(contentsOf: [base, base + 1, base + 2, base, base + 2, base + 3])
    }

    mutating func addStrokeRect(_ rect: CGRect, color: SIMD4<Float>, thickness: CGFloat) {
        let t = max(1, thickness)
        addFilledRect(CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: t), color: color)
        addFilledRect(CGRect(x: rect.minX, y: rect.maxY - t, width: rect.width, height: t), color: color)
        addFilledRect(CGRect(x: rect.minX, y: rect.minY, width: t, height: rect.height), color: color)
        addFilledRect(CGRect(x: rect.maxX - t, y: rect.minY, width: t, height: rect.height), color: color)
    }

    mutating func addFilledCircle(centerPx c: CGPoint, radiusPx r: CGFloat, color: SIMD4<Float>, segments: Int = 28) {
        let seg = max(8, segments)
        let rr = max(0.5, r)

        let base = UInt32(vertices.count)
        vertices.append(RenderUIVertex(
            posPx: SIMD2<Float>(Float(c.x), Float(c.y)),
            uv: solidUV,
            color: color
        ))

        for i in 0...seg {
            let t = Double(i) / Double(seg) * (Double.pi * 2.0)
            let x = c.x + CGFloat(cos(t)) * rr
            let y = c.y + CGFloat(sin(t)) * rr
            vertices.append(RenderUIVertex(
                posPx: SIMD2<Float>(Float(x), Float(y)),
                uv: solidUV,
                color: color
            ))
        }

        for i in 0..<seg {
            let i0 = base
            let i1 = base + 1 + UInt32(i)
            let i2 = base + 2 + UInt32(i)
            indices.append(contentsOf: [i0, i1, i2])
        }
    }

    mutating func addText(_ text: String, topLeftPx: CGPoint, color: SIMD4<Float>) {
        guard let fontAtlas else { return }
        fontAtlas.appendText(text, topLeftPx: topLeftPx, color: color, vertices: &vertices, indices: &indices)
    }

    mutating func addCenteredText(_ text: String, centerPx: CGPoint, color: SIMD4<Float>) {
        guard let fontAtlas else { return }
        let size = fontAtlas.measure(text: text)
        let topLeft = CGPoint(x: centerPx.x - size.width * 0.5,
                              y: centerPx.y - size.height * 0.5)
        addText(text, topLeftPx: topLeft, color: color)
    }

    func finishDrawList() -> RenderUIDrawList {
        guard !vertices.isEmpty, !indices.isEmpty else { return RenderUIDrawList() }
        return RenderUIDrawList(
            vertices: vertices,
            indices: indices,
            cmds: [RenderUIDrawCmd(indexOffset: 0, indexCount: indices.count, scissorRectPxTopLeft: nil)]
        )
    }
}
```

---

### F) 新增 `VirtualControlsSystem`：多指 hit-test/capture + 合成输入 + 自绘 UI

#### 修改前

```text
# File: GameEngine_Ver_1/Runtime/VirtualControlsSystem.swift
# 功能（修改前）：文件不存在。
(不存在)
```

#### 修改后（完整文件）

```swift
// File: GameEngine_Ver_1/Runtime/VirtualControlsSystem.swift
// Type: final class VirtualControlsSystem
// Function: step(input:display:windowSizePx:fontAtlas:)
// 功能（修改后）：只捕获落在虚拟控件区域的 touch；输出 syntheticPressedKeys / syntheticPointerDeltaPx / consumedTouchIds / drawList。
import CoreGraphics
import simd

final class VirtualControlsSystem {
    struct FrameOutput {
        var syntheticPressedKeys: Set<InputSystem.KeyCode> = []
        var syntheticPointerDeltaPx: CGPoint = .zero
        var consumedTouchIds: Set<Int> = []
        var drawList: RenderUIDrawList = RenderUIDrawList()
    }

    struct Config: Equatable {
        var marginPx: CGFloat = 18
        var dpadRadiusPx: CGFloat = 84
        var dpadThumbRadiusPx: CGFloat = 34
        var dpadDeadzoneRatio: CGFloat = 0.22

        var jumpRadiusPx: CGFloat = 58

        var lookRegionXMinRatio: CGFloat = 0.5
        var lookSensitivity: CGFloat = 1.0
    }

    var config = Config()

    private var dpadTouchId: Int? = nil
    private var dpadTouchPosPx: CGPoint = .zero

    private var jumpTouchId: Int? = nil
    private var jumpIsDown: Bool = false

    private var lookTouchId: Int? = nil
    private var lookLastPosPx: CGPoint = .zero

    func resetAll() {
        dpadTouchId = nil
        dpadTouchPosPx = .zero
        jumpTouchId = nil
        jumpIsDown = false
        lookTouchId = nil
        lookLastPosPx = .zero
    }

    func step(
        input: InputSystem.InputSnapshot,
        display: PresentationSystem.DisplayState,
        windowSizePx: CGSize,
        fontAtlas: CoreTextFontAtlas
    ) -> FrameOutput {
        var out = FrameOutput()
        guard windowSizePx.width > 1, windowSizePx.height > 1 else { return out }

        var jumpPressedThisFrame = false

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

        let lookRegion = CGRect(
            x: windowSizePx.width * config.lookRegionXMinRatio,
            y: 0,
            width: windowSizePx.width * (1 - config.lookRegionXMinRatio),
            height: windowSizePx.height
        )

        func dist2(_ a: CGPoint, _ b: CGPoint) -> CGFloat {
            let dx = a.x - b.x
            let dy = a.y - b.y
            return dx * dx + dy * dy
        }
        func insideCircle(_ p: CGPoint, _ c: CGPoint, r: CGFloat) -> Bool {
            dist2(p, c) <= r * r
        }
        func clampVector(_ v: CGPoint, maxLen: CGFloat) -> CGPoint {
            let len2 = v.x * v.x + v.y * v.y
            if len2 <= maxLen * maxLen { return v }
            let len = sqrt(max(1e-6, len2))
            let k = maxLen / len
            return CGPoint(x: v.x * k, y: v.y * k)
        }

        for t in input.touches {
            let p = t.positionPx
            switch t.phase {
            case .began:
                if dpadTouchId == nil, insideCircle(p, dpadCenter, r: dpadRadiusPx * 1.15) {
                    dpadTouchId = t.id
                    dpadTouchPosPx = p
                    out.consumedTouchIds.insert(t.id)
                } else if jumpTouchId == nil, insideCircle(p, jumpCenter, r: jumpRadiusPx * 1.15) {
                    jumpTouchId = t.id
                    jumpIsDown = true
                    jumpPressedThisFrame = true
                    out.consumedTouchIds.insert(t.id)
                } else if lookTouchId == nil, lookRegion.contains(p),
                          !insideCircle(p, jumpCenter, r: jumpRadiusPx * 1.25),
                          !insideCircle(p, dpadCenter, r: dpadRadiusPx * 1.25) {
                    lookTouchId = t.id
                    lookLastPosPx = p
                    out.consumedTouchIds.insert(t.id)
                }

            case .moved:
                if t.id == dpadTouchId {
                    dpadTouchPosPx = p
                    out.consumedTouchIds.insert(t.id)
                } else if t.id == jumpTouchId {
                    jumpIsDown = true
                    out.consumedTouchIds.insert(t.id)
                } else if t.id == lookTouchId {
                    let dx = (p.x - lookLastPosPx.x) * config.lookSensitivity
                    let dy = (p.y - lookLastPosPx.y) * config.lookSensitivity
                    out.syntheticPointerDeltaPx.x += dx
                    out.syntheticPointerDeltaPx.y += dy
                    lookLastPosPx = p
                    out.consumedTouchIds.insert(t.id)
                }

            case .ended, .cancelled:
                if t.id == dpadTouchId {
                    dpadTouchId = nil
                    dpadTouchPosPx = .zero
                    out.consumedTouchIds.insert(t.id)
                }
                if t.id == jumpTouchId {
                    jumpTouchId = nil
                    jumpIsDown = false
                    out.consumedTouchIds.insert(t.id)
                }
                if t.id == lookTouchId {
                    lookTouchId = nil
                    lookLastPosPx = .zero
                    out.consumedTouchIds.insert(t.id)
                }
            }
        }

        let kA = 0, kS = 1, kD = 2, kW = 13
        let kSpace = 49

        if let _ = dpadTouchId {
            let vRaw = CGPoint(x: dpadTouchPosPx.x - dpadCenter.x, y: dpadTouchPosPx.y - dpadCenter.y)
            let v = clampVector(vRaw, maxLen: dpadRadiusPx)
            let dead = dpadRadiusPx * max(0, min(0.9, config.dpadDeadzoneRatio))
            if v.x > dead { out.syntheticPressedKeys.insert(kD) }
            if v.x < -dead { out.syntheticPressedKeys.insert(kA) }
            if v.y < -dead { out.syntheticPressedKeys.insert(kW) }
            if v.y > dead { out.syntheticPressedKeys.insert(kS) }
        }

        if jumpIsDown || jumpPressedThisFrame {
            out.syntheticPressedKeys.insert(kSpace)
        }

        var b = RenderUIBuilder(fontAtlas: fontAtlas)
        do {
            let strokeWidthPx: CGFloat = max(1, s)
            let bg = SIMD4<Float>(0.0, 0.0, 0.0, 0.22)
            let stroke = SIMD4<Float>(1.0, 1.0, 1.0, 0.22)
            let thumb = SIMD4<Float>(1.0, 1.0, 1.0, 0.18)
            b.addFilledCircle(centerPx: dpadCenter, radiusPx: dpadRadiusPx + strokeWidthPx, color: stroke, segments: 40)
            b.addFilledCircle(centerPx: dpadCenter, radiusPx: dpadRadiusPx, color: bg, segments: 40)

            let vRaw = CGPoint(x: dpadTouchPosPx.x - dpadCenter.x, y: dpadTouchPosPx.y - dpadCenter.y)
            let v = (dpadTouchId != nil) ? clampVector(vRaw, maxLen: dpadRadiusPx - dpadThumbRadiusPx) : .zero
            let thumbCenter = CGPoint(x: dpadCenter.x + v.x, y: dpadCenter.y + v.y)
            b.addFilledCircle(centerPx: thumbCenter, radiusPx: dpadThumbRadiusPx, color: thumb)
        }

        do {
            let strokeWidthPx: CGFloat = max(1, s)
            let base = SIMD4<Float>(0.15, 0.55, 1.0, jumpIsDown ? 0.42 : 0.26)
            let stroke = SIMD4<Float>(1.0, 1.0, 1.0, 0.20)
            b.addFilledCircle(centerPx: jumpCenter, radiusPx: jumpRadiusPx + strokeWidthPx, color: stroke, segments: 40)
            b.addFilledCircle(centerPx: jumpCenter, radiusPx: jumpRadiusPx, color: base, segments: 40)
            b.addCenteredText("A", centerPx: jumpCenter, color: SIMD4<Float>(1, 1, 1, 0.85))
        }

        out.drawList = b.finishDrawList()
        return out
    }
}
```

---

### G) `EngineRuntime`：集成虚拟按键（注入 sceneInput + 合并 UI drawList + focusLost 重置）

#### 修改前（节选）

```swift
// File: GameEngine_Ver_1/Runtime/EngineRuntime.swift
// Type: EngineRuntime
// Function: tickRenderFrame()
// 功能（修改前）：UI drawList 只有 ImmediateUI；sceneInput 不存在“虚拟按键”合成注入。
let drawList = ui.endFrame()
if !drawList.isEmpty {
    uiFrame = RenderUIFrame(drawList: drawList, atlasTexture: uiFontAtlas.texture)
}

// ... for scene updates ...
s.update(input: sceneInput, viewportRectPxTopLeft: mainViewportRectPx)
```

#### 修改后（节选）

```swift
// File: GameEngine_Ver_1/Runtime/EngineRuntime.swift
// Type: EngineRuntime
// Function: tickRenderFrame() / onFocusLost()
// 功能（修改后）：iOS 下创建 VirtualControlsSystem；在菜单不在顶层且 top scene wantsVirtualController 时 step；合并 drawList；注入 keys+lookDelta，并剔除 consumed touches；focusLost 时清空虚拟按键状态。
#if os(iOS)
private var virtualControls = VirtualControlsSystem()
#endif

var virtualControlsOut: VirtualControlsSystem.FrameOutput? = nil
#if os(iOS)
let wantsVirtualControls = (!isMenuOnTopNow && sceneStack.top.wantsVirtualController)
if wantsVirtualControls {
    virtualControlsOut = virtualControls.step(
        input: rawInput,
        display: display,
        windowSizePx: windowSizePx,
        fontAtlas: uiFontAtlas
    )
} else {
    virtualControls.resetAll()
}
#endif

let immediateDrawList = ui.endFrame()
var mergedDrawList = RenderUIDrawList()
if !immediateDrawList.isEmpty {
    mergedDrawList.append(immediateDrawList)
}
if let vc = virtualControlsOut, !vc.drawList.isEmpty {
    mergedDrawList.append(vc.drawList)
}
if !mergedDrawList.isEmpty {
    uiFrame = RenderUIFrame(drawList: mergedDrawList, atlasTexture: uiFontAtlas.texture)
}

// Update scenes ...
#if os(iOS)
if let vc = virtualControlsOut, !sceneStack.isInputBlockedBelow(index: idx) {
    if !vc.consumedTouchIds.isEmpty, !sceneInput.touches.isEmpty {
        sceneInput.touches.removeAll(where: { vc.consumedTouchIds.contains($0.id) })
    }
    if ObjectIdentifier(s) == ObjectIdentifier(sceneStack.top) {
        sceneInput.pressedKeys.formUnion(vc.syntheticPressedKeys)
        sceneInput.pointerDeltaPx.x += vc.syntheticPointerDeltaPx.x
        sceneInput.pointerDeltaPx.y += vc.syntheticPointerDeltaPx.y
    }
}
#endif

func onFocusLost() {
    input.resetAll()
#if os(iOS)
    virtualControls.resetAll()
#endif
    presentation.enqueuePointerCapture(.free)
    presentation.flushControlCommands()
}
```

---

### H) iOS 生命周期：退后台时清输入（避免 touch 终止事件缺失导致状态残留）

#### 修改前

```swift
// File: GameEngine_Ver_1/Platforms/iOS/iOSViewController.swift
// Type: iOSViewController
// Function: viewDidLoad()
// 功能（修改前）：仅监听 didBecomeActive 刷新 presentation sample；不会在 willResignActive 主动清输入。
NotificationCenter.default.addObserver(
    self,
    selector: #selector(onAppDidBecomeActive),
    name: UIApplication.didBecomeActiveNotification,
    object: nil
)
```

#### 修改后

```swift
// File: GameEngine_Ver_1/Platforms/iOS/iOSViewController.swift
// Type: iOSViewController
// Function: viewDidLoad() / onAppWillResignActive()
// 功能（修改后）：监听 willResignActive 并调用 runtime.onFocusLost()，确保虚拟按键/输入状态被复位。
NotificationCenter.default.addObserver(
    self,
    selector: #selector(onAppDidBecomeActive),
    name: UIApplication.didBecomeActiveNotification,
    object: nil
)
NotificationCenter.default.addObserver(
    self,
    selector: #selector(onAppWillResignActive),
    name: UIApplication.willResignActiveNotification,
    object: nil
)

@objc private func onAppWillResignActive() {
    runtime.onFocusLost()
}
```

---

## 验证要点（iOS 真机）

- 第三人称模式下（`Nier2BScene.wantsVirtualController == true`）：
  - 左下 DPad：持续移动
  - 右下 A：可连续点击多次跳跃，不应出现 stuck
  - 右侧 Look：可在双拇指场景下拖动转镜头
- 菜单在顶层时：
  - 虚拟按键不显示（`!isMenuOnTopNow`）
  - 不消费触摸，不影响菜单交互

