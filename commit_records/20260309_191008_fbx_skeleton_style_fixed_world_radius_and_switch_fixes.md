# 20260309_191008_fbx_skeleton_style_fixed_world_radius_and_switch_fixes

## 背景

本次修改聚焦于 `MotionEditor` 中 imported FBX 的骨骼显示样式。

问题现象：

- imported FBX 想显示成和 `fbx-nier.glb` 类似的白色骨棒样式。
- 仅把颜色改成白色后，视觉上仍然像白色细线。
- 根因不是 `line batch` 没切走，而是骨棒半径仍然处于 `MODEL space`，会继续受到 `RenderItem.modelMatrix` 中模型缩放的影响。
- 用户要求进一步收敛为：骨骼粗细不能跟随模型缩放，必须使用固定值。

最终落地方案：

- 为 `Renderer` 新增 `fixed world radius` 语义的骨架样式。
- imported FBX 统一走这个新样式。
- 同时补齐所有依赖 `RenderDebugSkeletonStyle` 的 `switch`、菜单映射、gizmo / picking 半径换算，保证编译通过且显示与交互一致。

## 1. MotionEditor 侧切换 imported FBX 到固定粗细骨架

### 修改前

imported FBX 的骨架样式跟普通白骨棒共用 `MODEL space` 半径语义；一旦 `fbxPreviewMeshScale` 或 `e.modelGlobal` 带缩放，骨棒视觉厚度会一起缩小。

```swift
// 文件: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: buildFrame(...)
// 旧逻辑: imported FBX 沿用 MODEL space 的 rods3DJointSpheres，半径会继续受 modelMatrix 缩放影响
let (skelStyle, baseColor, hoverColor, selectedColor): (RenderDebugSkeletonStyle, SIMD3<Float>, SIMD3<Float>, SIMD3<Float>) = {
    switch skeletonStyleMode {
    case .whiteRodsWithSpheres:
        return (
            .rods3DJointSpheres(
                rodRadiusModel: 0.012,
                rodSides: 10,
                sphereRadiusScale: 1.2,
                sphereSlices: 10,
                sphereStacks: 8
            ),
            SIMD3<Float>(0.95, 0.95, 0.95),
            SIMD3<Float>(0.10, 0.80, 1.0),
            SIMD3<Float>(1.0, 0.92, 0.10)
        )
    default:
        fatalError("省略其余分支")
    }
}()

let s = simd_float4x4.scaleUniform(fbxPreviewMeshScale)
let m = e.modelGlobal * s

RenderItem(
    mesh: .fbxTemp(name: e.name),
    modelMatrix: m,
    debugDrawSkeleton: importedPreviewRenderActive && selectedPreviewContext?.index == i,
    debugSkeletonStyle: skelStyle
)
```

### 修改后

imported FBX 单独走 `rods3DJointSpheresFixedWorld`，骨棒半径固定为 `0.012 world units`，不再跟模型缩放联动。同时保留 imported FBX 自己的白色 base / hover / selected 配色，不影响 `fbx-nier.glb`。

```swift
// 文件: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: importedPreviewSkeletonStyle()
// 新逻辑: imported FBX 使用固定 world-space 半径的骨棒样式
private func importedPreviewSkeletonStyle() -> RenderDebugSkeletonStyle {
    .rods3DJointSpheresFixedWorld(
        rodRadiusWorld: 0.012,
        rodSides: 10,
        sphereRadiusScale: 1.2,
        sphereSlices: 10,
        sphereStacks: 8
    )
}
```

```swift
// 文件: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: buildFrame(...)
// 新逻辑: imported FBX 使用独立 skeleton style，并且 skeleton 显示开关独立命名
let selectedPreviewContext = currentSelectedFbxPreviewContext()
let importedPreviewSkeletonRenderActive: Bool = {
    guard let selected = selectedPreviewContext,
          fbxPreviewSkinByTempName[selected.entry.name] != nil else { return false }
    return true
}()

let importedPreviewBaseColor = SIMD3<Float>(0.95, 0.95, 0.95)
let importedPreviewHoverColor = SIMD3<Float>(0.10, 0.80, 1.0)
let importedPreviewSelectedColor = SIMD3<Float>(1.0, 0.92, 0.10)

let s = simd_float4x4.scaleUniform(fbxPreviewMeshScale)
let m = e.modelGlobal * s
let importedPreviewSkelStyle = importedPreviewSkeletonStyle()

RenderItem(
    mesh: .fbxTemp(name: e.name),
    modelMatrix: m,
    debugDrawSkeleton: importedPreviewSkeletonRenderActive && selectedPreviewContext?.index == i,
    debugSkeletonStyle: importedPreviewSkelStyle,
    debugSkeletonBaseColor: importedPreviewBaseColor,
    debugSkeletonHoverColor: importedPreviewHoverColor,
    debugSkeletonSelectedColor: importedPreviewSelectedColor
)
```

## 2. Renderer 新增 fixed-world 半径骨架样式

### 修改前

`RenderDebugSkeletonStyle` 只有 `MODEL space` 半径语义，`rods3DJointSpheres` 的 `rodRadiusModel` 会和骨架顶点一起再乘 `item.modelMatrix`。

```swift
// 文件: GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift
// 函数: RenderDebugSkeletonStyle
// 旧逻辑: 只有 MODEL space 半径，没有“固定世界粗细”语义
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

### 修改后

新增 `rods3DJointSpheresFixedWorld`，明确把 imported FBX 的骨骼粗细定义在 `WORLD space`。

```swift
// 文件: GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift
// 函数: RenderDebugSkeletonStyle
// 新逻辑: 新增固定 world-space 半径的骨架样式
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
    case rods3DJointSpheresFixedWorld(
        rodRadiusWorld: Float,
        rodSides: Int,
        sphereRadiusScale: Float,
        sphereSlices: Int,
        sphereStacks: Int
    )
    case octahedral3D(radiusModel: Float)
}
```

## 3. Renderer 从“model-space 出骨棒”改为“world-space 出骨棒”

### 修改前

旧分支直接在 `MODEL space` 下生成 rod / sphere 几何，之后再统一乘 `viewModel`。因此即使 imported FBX 想显示白骨棒，半径也仍然跟随模型缩放一起变化。

```swift
// 文件: GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift
// 函数: drawRectPass(...)
// 旧逻辑: rods3DJointSpheres 直接使用 model-space 半径出几何
case .rods3DJointSpheres(let rodRadiusModel, let rodSides, let sphereRadiusScale, let sphereSlices, let sphereStacks):
    let rodVertices = Self.makeSkeletonRodTriangleVerticesColored(
        skeleton: skelLines,
        jointMatricesModel: skinMats,
        radiusModel: rodRadiusModel,
        sides: rodSides,
        capped: true,
        colorForChildJoint: colorForChildJoint
    )
    let sphereVertices = Self.makeSkeletonJointSphereTriangleVertices(
        skeleton: skelLines,
        jointMatricesModel: skinMats,
        radiusModel: rodRadiusModel * max(0.01, sphereRadiusScale),
        slices: sphereSlices,
        stacks: sphereStacks,
        colorForJoint: colorForJoint
    )
```

### 修改后

新增 `rods3DJointSpheresFixedWorld` 分支：

- 先把 joint 位置从 skeleton/palette 计算出来。
- 再通过 `objectToWorld: item.modelMatrix` 转到 world space。
- 最后用固定 `rodRadiusWorld` 生成 rod / sphere 顶点。

这样骨架位置仍然跟随模型和 pose，但粗细不会再跟着模型缩放变化。

```swift
// 文件: GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift
// 函数: drawRectPass(...)
// 新逻辑: fixed-world 样式先转 world-space 关节位置，再按固定 world 半径出几何
case .rods3DJointSpheresFixedWorld(let rodRadiusWorld, let rodSides, let sphereRadiusScale, let sphereSlices, let sphereStacks):
    let jointPositionsWorld = Self.makeSkeletonJointPositions(
        skeleton: skelLines,
        jointMatricesModel: skinMats,
        objectToWorld: item.modelMatrix
    )
    let rodVertices = Self.makeSkeletonRodTriangleVerticesColored(
        jointParents: parents,
        jointPositions: jointPositionsWorld,
        radius: rodRadiusWorld,
        sides: rodSides,
        capped: true,
        colorForChildJoint: colorForChildJoint
    )
    let sphereVertices = Self.makeSkeletonJointSphereTriangleVertices(
        jointPositions: jointPositionsWorld,
        radius: rodRadiusWorld * max(0.01, sphereRadiusScale),
        slices: sphereSlices,
        stacks: sphereStacks,
        colorForJoint: colorForJoint
    )
```

### 同步抽出的公共 helper

为了同时支持 `MODEL space` 和 `WORLD space` 两种生成路径，`Renderer` 内部把 joint 位置计算和 rod / sphere 出几何逻辑做了抽取，避免复制两套大块代码。

```swift
// 文件: GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift
// 函数: makeSkeletonJointPositions(...), makeSkeletonRodTriangleVertices(...), makeSkeletonJointSphereTriangleVertices(...)
// 新逻辑: 抽公共 helper，支持 model-space 与 world-space 两种顶点生成路径
private static func makeSkeletonJointPositions(
    skeleton: GltfSkeletonLoader.SkeletonLines,
    jointMatricesModel: [simd_float4x4]?,
    objectToWorld: simd_float4x4
) -> [SIMD3<Float>] {
    let posModel = makeSkeletonJointPositions(skeleton: skeleton, jointMatricesModel: jointMatricesModel)
    var out: [SIMD3<Float>] = []
    out.reserveCapacity(posModel.count)
    for p in posModel {
        let hp = simd_mul(objectToWorld, SIMD4<Float>(p.x, p.y, p.z, 1))
        out.append(SIMD3<Float>(hp.x, hp.y, hp.z))
    }
    return out
}

private static func makeSkeletonRodTriangleVerticesColored(
    jointParents: [Int],
    jointPositions: [SIMD3<Float>],
    radius: Float,
    sides: Int,
    capped: Bool,
    colorForChildJoint: (Int) -> SIMD3<Float>
) -> [VertexPCN] {
    // 省略具体三角形展开代码
}

private static func makeSkeletonJointSphereTriangleVertices(
    jointPositions: [SIMD3<Float>],
    radius: Float,
    slices: Int,
    stacks: Int,
    colorForJoint: (Int) -> SIMD3<Float>
) -> [VertexPCN] {
    // 省略具体球面三角形展开代码
}
```

## 4. Gizmo / Picking 兼容 fixed-world 半径

### 修改前

`MotionEditorSkeletonGizmoController` 和 `Nier2BSkeletonViewerScene` 的 picking 半径逻辑只认识 `MODEL space` 样式。如果只补渲染，不补交互，显示和点击范围会不一致。

```swift
// 文件: GameEngine_Ver_1/MotionEditorApp/Runtime/SkeletonEditing/MotionEditorSkeletonGizmoController.swift
// 函数: pickJointFromScreen(...)
// 旧逻辑: 只支持 model-space 半径样式
let baseRadius: Float = {
    switch skeletonStyle {
    case .lines:
        return 0.02
    case .rods3D(let radiusModel, _, _):
        return max(0, radiusModel)
    case .rods3DJointSpheres(let rodRadiusModel, _, _, _, _):
        return max(0, rodRadiusModel)
    case .octahedral3D(let radiusModel):
        return max(0, radiusModel)
    }
}()
```

### 修改后

新增 `approxUniformScale(_:)`，把 `fixed world` 半径换算回等效 `MODEL space` 半径，再参与 CPU picking / gizmo 命中体积计算。

```swift
// 文件: GameEngine_Ver_1/MotionEditorApp/Runtime/SkeletonEditing/MotionEditorSkeletonGizmoController.swift
// 函数: pickJointFromScreen(...)
// 新逻辑: fixed-world 样式先换算成等效 model-space 半径，保证显示与拾取一致
@inline(__always)
func approxUniformScale(_ m: simd_float4x4) -> Float {
    let x = SIMD3<Float>(m.columns.0.x, m.columns.0.y, m.columns.0.z)
    let y = SIMD3<Float>(m.columns.1.x, m.columns.1.y, m.columns.1.z)
    let z = SIMD3<Float>(m.columns.2.x, m.columns.2.y, m.columns.2.z)
    let sx = simd_length(x)
    let sy = simd_length(y)
    let sz = simd_length(z)
    return max(1e-4, (sx + sy + sz) / 3)
}

let baseRadius: Float = {
    switch skeletonStyle {
    case .lines:
        return 0.02
    case .rods3D(let radiusModel, _, _):
        return max(0, radiusModel)
    case .rods3DJointSpheres(let rodRadiusModel, _, _, _, _):
        return max(0, rodRadiusModel)
    case .rods3DJointSpheresFixedWorld(let rodRadiusWorld, _, _, _, _):
        return max(0, rodRadiusWorld / approxUniformScale(modelMatrix))
    case .octahedral3D(let radiusModel):
        return max(0, radiusModel)
    }
}()
```

同样的换算也补到了 `Nier2BSkeletonViewerScene` 的 picking 逻辑里。

```swift
// 文件: GameEngine_Ver_1/GameApp/Runtime/Scenes/Nier2BSkeletonViewerScene.swift
// 函数: pickHoveredJoint(...)
// 新逻辑: viewer 场景的 CPU picking 同步兼容 fixed-world 半径
let baseRadius: Float = {
    let minR: Float = 0.02
    switch r.debugSkeletonStyle {
    case .lines:
        return minR
    case .rods3D(let radiusModel, _, _):
        return max(minR, radiusModel)
    case .rods3DJointSpheres(let rodRadiusModel, _, _, _, _):
        return max(minR, rodRadiusModel)
    case .rods3DJointSpheresFixedWorld(let rodRadiusWorld, _, _, _, _):
        return max(minR, rodRadiusWorld / approxUniformScale(modelMatrix))
    case .octahedral3D(let radiusModel):
        return max(minR, radiusModel)
    }
}()
```

## 5. 补齐所有 exhaustive switch / 菜单映射

新增枚举分支后，所有依赖 `RenderDebugSkeletonStyle` 的菜单和映射逻辑都需要补齐 `case`，否则会直接报 `Switch must be exhaustive`。

### `Nier2BScene`

```swift
// 文件: GameEngine_Ver_1/GameApp/Runtime/Nier2BScene.swift
// 函数: makeDebugMenu()
// 新逻辑: fixed-world 样式在菜单里继续归类为 rods3d
switch r.debugSkeletonStyle {
case .lines:
    return "lines"
case .rods3D:
    return "rods3d"
case .rods3DJointSpheres:
    return "rods3d"
case .rods3DJointSpheresFixedWorld:
    return "rods3d"
case .octahedral3D:
    return "octahedral"
}
```

### `Nier2BSkeletonViewerScene`

```swift
// 文件: GameEngine_Ver_1/GameApp/Runtime/Scenes/Nier2BSkeletonViewerScene.swift
// 函数: makeDebugMenu()
// 新逻辑: viewer 菜单同样把 fixed-world 样式归类为 rods3d
switch r.debugSkeletonStyle {
case .lines:
    return "lines"
case .rods3D:
    return "rods3d"
case .rods3DJointSpheres:
    return "rods3d"
case .rods3DJointSpheresFixedWorld:
    return "rods3d"
case .octahedral3D:
    return "octahedral"
}
```

## 结果

本次与 FBX 骨骼样式相关的最终代码效果如下：

- imported FBX 预览骨架不再显示为“被模型缩小后的白色细线”。
- 骨架粗细使用固定 `world-space` 数值，不再随模型缩放变化。
- `fbx-nier.glb` 原有骨架样式未被改动。
- gizmo / picking / viewer / debug menu 都已同步兼容新样式。
- 过程中引入的 `Switch must be exhaustive` 编译错误也已一并补齐。

## 备注

实现过程中，曾短暂尝试过“根据缩放反算 `rodRadiusModel`”的补偿思路；但用户要求是“骨骼粗细不能随模型进行缩放，应该用一个固定值”，因此最终保留的正式实现是 `fixed world radius` 方案，而不是缩放补偿方案。
