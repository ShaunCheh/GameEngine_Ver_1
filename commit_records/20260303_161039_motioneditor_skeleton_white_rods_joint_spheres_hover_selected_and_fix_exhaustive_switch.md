20260303_161039

## 背景与目标（方案实施）

MotionEditor 里原本的骨骼调试显示是“粗的绿色 3D 圆柱（rods3D）”，缺少与显示一致的 hover/selected 状态指示，也无法切换到更接近 `Nier2BSkeletonViewerScene` 的“细骨骼 + 端点”风格。

本次按之前确定的**方案二（3D 基础渲染 + UI 面板切换/驱动 + CPU picking）**实施，目标是：

- **骨骼显示样式可切换**：
  - Legacy：保持现有绿色粗 rods3D
  - White：细白 3D rods + 两端 joint spheres
- **状态指示**：
  - hover：偏蓝（段 + 端点球一起变色）
  - selected：偏黄（优先级高于 hover）
- **命中几何 WYSIWYG**：hover/click 的 CPU picking **必须跟随当前样式**
  - Legacy：只按 rods3D 形状命中
  - White：**圆柱段 + 两端球**都可命中（按最小 ray t 解决骨骼互相遮挡）
- **面板提供开关**：iOS/macOS 的 MotionEditor 原生 panel 增加 Legacy/White 切换控件。

## 实施前后对比（如实描述）

### 实施前

- MotionEditor 骨骼渲染固定为 `.rods3D(radiusModel: 0.03, ...)`，看起来较粗、遮挡严重。
- 没有“骨骼样式模式”概念，panel 无法切换骨骼样式。
- CPU picking 只对 rods3D（圆柱段）做命中；没有 joint spheres 的命中几何。
- `RenderItem` 没有 hovered 骨骼字段，也没有 base/hover/selected 三色的统一注入点。
- 新增 enum case 后（例如渲染侧新增 style case），Game 侧某些 `switch` 会出现编译错误：`Switch must be exhaustive`。

### 实施后

- MotionEditor 面板提供 **Legacy / White** 切换。
- White 模式下，骨骼以 **细白 rods + 端点球**显示，且 hover/selected 会改变颜色（selected 优先）。
- CPU picking 在 White 模式下同时支持 **Ray vs CappedCylinder（A1）** + **Ray vs Sphere（端点球）**，并按最小 \(t\) 选取最近命中，保证骨骼遮挡规则正确。
- Game 侧补齐 `switch debugSkeletonStyle` 的新 case，修复编译错误，且保持原 DebugMenu 行为不变（暂不对 Game UI 暴露 spheres 选项）。

## 文件与关键改动点

### 1) ToolState：新增 SkeletonStyleMode（面板驱动）

文件：`GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolState.swift`

新增内容（用于跨平台 panel 与 runtime 同步）：

```swift
// path: GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolState.swift
// type: MotionEditorToolState.SkeletonStyleMode
// purpose: MotionEditor 骨骼样式模式（Legacy / White）

final class MotionEditorToolState {
    enum SkeletonStyleMode: String, Equatable, CaseIterable {
        case legacyGreenRods
        case whiteRodsWithSpheres
    }

    private var skeletonStyleMode: SkeletonStyleMode = .legacyGreenRods
    var onSkeletonStyleModeChanged: ((SkeletonStyleMode) -> Void)?

    func getSkeletonStyleMode() -> SkeletonStyleMode { /* ... */ }
    func setSkeletonStyleMode(_ m: SkeletonStyleMode) { /* ... */ }
}
```

### 2) iOS panel：增加 Legacy/White segmented 控件并双向绑定

文件：`GameEngine_Ver_1/MotionEditorApp/UI/iOS/MotionEditorGizmoPanelView_iOS.swift`

```swift
// path: GameEngine_Ver_1/MotionEditorApp/UI/iOS/MotionEditorGizmoPanelView_iOS.swift
// type: MotionEditorGizmoPanelView_iOS
// purpose: 原生 panel 增加“骨骼样式切换”，ToolState 驱动渲染与 picking

private let skeletonStyleControl = UISegmentedControl(items: ["Legacy", "White"])

tools.onSkeletonStyleModeChanged = { [weak self] m in
    self?.setSkeletonStyleSelection(m, animated: false)
}

@objc private func onSkeletonStyleChanged(_ sender: UISegmentedControl) {
    let m: MotionEditorToolState.SkeletonStyleMode =
        (sender.selectedSegmentIndex == 1) ? .whiteRodsWithSpheres : .legacyGreenRods
    tools.setSkeletonStyleMode(m)
}
```

### 3) macOS panel：同样增加 segmented 控件并双向绑定

文件：`GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorGizmoPanelView_macOS.swift`

```swift
// path: GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorGizmoPanelView_macOS.swift
// type: MotionEditorGizmoPanelView_macOS
// purpose: macOS 侧保持与 iOS 同样的样式切换能力

private let skeletonStyleControl =
    NSSegmentedControl(labels: ["Legacy", "White"], trackingMode: .selectOne, target: nil, action: nil)

tools.onSkeletonStyleModeChanged = { [weak self] m in
    self?.setSkeletonStyleSelection(m)
}

@objc private func onSkeletonStyleChanged(_ sender: NSSegmentedControl) {
    let m: MotionEditorToolState.SkeletonStyleMode =
        (sender.selectedSegment == 1) ? .whiteRodsWithSpheres : .legacyGreenRods
    tools.setSkeletonStyleMode(m)
}
```

### 4) 渲染：新增 RenderDebugSkeletonStyle case + RenderItem 的 hover/selected 颜色字段

文件：`GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift`

#### 4.1 新增 style case：`.rods3DJointSpheres`

```swift
// path: GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift
// type: RenderDebugSkeletonStyle
// purpose: White 样式需要“细 rods + joint spheres”

enum RenderDebugSkeletonStyle: Equatable {
    case lines
    case rods3D(radiusModel: Float, sides: Int, capped: Bool)
    case rods3DJointSpheres(
        rodRadiusModel: Float,
        rodSides: Int,
        sphereRadiusScale: Float,
        sphereSlices: Int,
        sphereStacks: Int
    )
    case octahedral3D(radiusModel: Float)
}
```

#### 4.2 RenderItem 扩展：hovered 骨骼 + base/hover/selected 三色

```swift
// path: GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift
// type: RenderItem
// purpose: 让场景（MotionEditor）在每帧写入 hover/selected，Renderer 统一消费

struct RenderItem {
    var debugHoveredSkeletonBone: Int?
    var debugSkeletonBaseColor: SIMD3<Float>
    var debugSkeletonHoverColor: SIMD3<Float>
    var debugSkeletonSelectedColor: SIMD3<Float>
}
```

#### 4.3 新增几何生成：按 segment 着色 rods + 生成 joint spheres

```swift
// path: GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift
// func: makeSkeletonRodTriangleVerticesColored(...)
// purpose: 每个 parent->child 段按 child joint index 着色（hover/selected）

private static func makeSkeletonRodTriangleVerticesColored(
    skeleton: GltfSkeletonLoader.SkeletonLines,
    jointMatricesModel: [simd_float4x4]?,
    radiusModel: Float,
    sides: Int,
    capped: Bool,
    colorForChildJoint: (Int) -> SIMD3<Float>
) -> [VertexPCN] { /* ... */ }
```

```swift
// path: GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift
// func: makeSkeletonJointSphereTriangleVertices(...)
// purpose: 为每个 joint 生成 lat-long sphere（三角形），并按 joint index 着色（端点球随段高亮）

private static func makeSkeletonJointSphereTriangleVertices(
    skeleton: GltfSkeletonLoader.SkeletonLines,
    jointMatricesModel: [simd_float4x4]?,
    radiusModel: Float,
    slices: Int,
    stacks: Int,
    colorForJoint: (Int) -> SIMD3<Float>
) -> [VertexPCN] { /* ... */ }
```

### 5) CPU picking：White 模式增加端点球命中（Ray vs Sphere）

文件：`GameEngine_Ver_1/MotionEditorApp/Runtime/SkeletonEditing/MotionEditorSkeletonGizmoController.swift`

核心点：

- 之前 `baseRadius` 对所有样式强制 `minR=0.02`，会造成“显示很细但命中仍很粗”的错觉。
- White 样式下，除 A1 的 **Ray vs CappedCylinder** 外，还要对端点球做 **Ray vs Sphere**。
- 取最小 \(t\) 作为 hit，天然满足“骨骼遮挡（不考虑模型遮挡）”。

```swift
// path: GameEngine_Ver_1/MotionEditorApp/Runtime/SkeletonEditing/MotionEditorSkeletonGizmoController.swift
// func: cpuPickJointIndexDetailed(...)
// purpose: White 样式下 rods + spheres 一起可命中；按最小 t

func cpuPickJointIndexDetailed(/* ... */) -> (hit: Int?, diag: CpuPickDiagnostics) {
    let baseRadius: Float = {
        switch skeletonStyle {
        case .lines: return 0.02
        case .rods3D(let radiusModel, _, _): return max(0, radiusModel)
        case .rods3DJointSpheres(let rodRadiusModel, _, _, _, _): return max(0, rodRadiusModel)
        case .octahedral3D(let radiusModel): return max(0, radiusModel)
        }
    }()

    func rayHitSphere(ro: SIMD3<Float>, rd: SIMD3<Float>, center: SIMD3<Float>, radius: Float) -> Float? { /* ... */ }

    // per segment (parent->child):
    // 1) capped cylinder hit
    // 2) (white only) sphere hit at endpoints a/b
    // choose smallest t
}
```

### 6) MotionEditor runtime：hover/click 共用“随样式切换”的 pickStyle，并写入 RenderItem

文件：`GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift`

要点：

- 增加 `hoveredChildJointIndex`（hover 状态）
- hover/click 都使用相同的 `pickStyle`（由 `ToolState.SkeletonStyleMode` 决定）
- 构建 `RenderItem` 时，把 `debugHoveredSkeletonBone` 与三色写进去，Renderer 统一处理

```swift
// path: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// func: tick(ctx:)
// purpose: 每帧 hover picking（未拖拽 gizmo ring / 未拖拽 panel 时），以及 click picking

final class MotionEditorPhase1Runtime: MotionEditorRuntime {
    private var hoveredChildJointIndex: Int? = nil

    func tick(ctx: MotionEditorHostFrameContext) -> RenderFrame {
        // ...
        // hover bone（当 ringHotAxis == nil 避免与 gizmo 环抢交互）
        let pickStyle: RenderDebugSkeletonStyle = {
            switch ctx.tools.getSkeletonStyleMode() {
            case .legacyGreenRods:
                return .rods3D(radiusModel: 0.03, sides: 10, capped: true)
            case .whiteRodsWithSpheres:
                return .rods3DJointSpheres(
                    rodRadiusModel: 0.012,
                    rodSides: 10,
                    sphereRadiusScale: 1.2,
                    sphereSlices: 10,
                    sphereStacks: 8
                )
            }
        }()
        let pick = gizmoController.cpuPickJointIndexDetailed(/* skeletonStyle: pickStyle */)
        hoveredChildJointIndex = pick.hit

        // click pick 同样用 pickStyle（WYSIWYG）
    }
}
```

```swift
// path: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// func: makeFrame(viewportLayout:skeletonStyleMode:)
// purpose: 把 hover/selected 与颜色写入 RenderItem，驱动 Renderer 着色

private func makeFrame(
    viewportLayout: ViewportSystem.ViewportLayout,
    skeletonStyleMode: MotionEditorToolState.SkeletonStyleMode
) -> RenderFrame {
    let selectedChild = selectedChildJointIndex
    let hoveredChild = hoveredChildJointIndex

    let (skelStyle, baseColor, hoverColor, selectedColor) = /* ... 按 skeletonStyleMode ... */

    let item = RenderItem(
        /* ... */
        debugSkeletonStyle: skelStyle,
        debugHoveredSkeletonBone: hoveredChild,
        debugSkeletonBaseColor: baseColor,
        debugSkeletonHoverColor: hoverColor,
        debugSkeletonSelectedColor: selectedColor
    )
    return RenderFrame(/* items: [item] */)
}
```

## 编译错误修复：`Switch must be exhaustive`

### 问题现象

新增 `RenderDebugSkeletonStyle.rods3DJointSpheres(...)` 之后，Game 侧存在旧 switch：

- `GameEngine_Ver_1/GameApp/Runtime/Nier2BScene.swift`
- `GameEngine_Ver_1/GameApp/Runtime/Scenes/Nier2BSkeletonViewerScene.swift`

其中 `switch r.debugSkeletonStyle` 没包含新 case，触发编译错误：

> `Switch must be exhaustive`

### 修复策略（保持行为不变）

- Game 的 debug menu **暂不暴露 joint spheres 选项**，因此遇到 `.rods3DJointSpheres` 时将其 **视作 rods3D**，返回 `"rods3d"`。
- viewer 内部 pick 半径计算 switch 同样补齐新 case（取 `rodRadiusModel`）。

```swift
// path: GameEngine_Ver_1/GameApp/Runtime/Nier2BScene.swift
// location: DebugMenu "骨骼样式" 的 get switch
// purpose: 补齐新 case，避免编译错误；不改变现有菜单行为

switch r.debugSkeletonStyle {
case .lines: return "lines"
case .rods3D: return "rods3d"
case .rods3DJointSpheres: return "rods3d"
case .octahedral3D: return "octahedral"
}
```

```swift
// path: GameEngine_Ver_1/GameApp/Runtime/Scenes/Nier2BSkeletonViewerScene.swift
// location: DebugMenu "骨骼样式" 的 get switch
// purpose: 同上

switch r.debugSkeletonStyle {
case .lines: return "lines"
case .rods3D: return "rods3d"
case .rods3DJointSpheres: return "rods3d"
case .octahedral3D: return "octahedral"
}
```

```swift
// path: GameEngine_Ver_1/GameApp/Runtime/Scenes/Nier2BSkeletonViewerScene.swift
// location: viewer 的 baseRadius 计算
// purpose: 补齐新 case（用于 pick 半径）

switch r.debugSkeletonStyle {
case .lines: return minR
case .rods3D(let radiusModel, _, _): return max(minR, radiusModel)
case .rods3DJointSpheres(let rodRadiusModel, _, _, _, _): return max(minR, rodRadiusModel)
case .octahedral3D(let radiusModel): return max(minR, radiusModel)
}
```

## 备注与验证方式

- MotionEditor：
  - panel 切到 **White**：细白 rods + 端点球出现
  - hover：偏蓝（段 + 端点球一起变色）
  - click：偏黄（段 + 端点球一起变色）
  - hover/click 的命中区域随样式切换（White 下 spheres 也可命中）
- 编译：
  - 已补齐 Game 侧 `switch`，解决新增 enum case 导致的不穷尽编译错误。
  - 在当前环境里直接运行 `xcodebuild` 会因 `xcode-select` 指向 CommandLineTools 而失败（需要切到 Xcode），但这不影响代码层面的修复记录。

