20260215_211715_arrowkeys_project_to_world_xy

## Summary

- **方向键“投影平面”从 world XZ 改为 world XY（Z=0）**：与当前渲染的灰色网格平面一致。
- **默认策略**：`ArrowMoveMapping.projectedXYForwardRight`
  - `←/→`：相机 `right` 投影到 world XY 后的左右
  - `↑/↓`：相机 `forward` 投影到 world XY 后的前进/后退
- **退化处理**：当 `camera.forward` 在 XY 的投影接近 0 时，使用 `cachedMoveForwardXY` 保持稳定方向。

## 1) Nier2BScene：将 projectedXZForwardRight 改为 projectedXYForwardRight

### Before（投影到 world XZ，worldUp=(0,1,0)）

```swift
// Path: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Function: update(input:viewportRectPxTopLeft:)
// Purpose (before):
// - projectedXZForwardRight：
//   - forward = camera.forward 投影到 XZ（去掉 Y）
//   - right = cross(forwardXZ, worldUp)
// - 约束：移动不改变 world Y（像在“地面”上走）
case .projectedXZForwardRight:
    let worldUp = SIMD3<Float>(0, 1, 0)
    var f = camera.forward
    f -= worldUp * simd_dot(f, worldUp) // project to XZ
    // ...
    let forwardXZ = cachedMoveForwardXZ
    let rightXZ = simd_normalize(simd_cross(forwardXZ, worldUp))
```

### After（投影到 world XY，planeNormal=(0,0,1)）

```swift
// Path: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Function: update(input:viewportRectPxTopLeft:)
// Purpose (after):
// - projectedXYForwardRight：
//   - forward = camera.forward 投影到 XY（去掉 Z）
//   - right = cross(forwardXY, planeNormal)
// - 约束：移动不改变 world Z（与 Renderer 当前的 world XY 网格 Z=0 对齐）
case .projectedXYForwardRight:
    let planeNormal = SIMD3<Float>(0, 0, 1)
    var f = camera.forward
    f -= planeNormal * simd_dot(f, planeNormal) // project to XY
    let fLen2 = simd_length_squared(f)
    if fLen2 > 1e-10 {
        cachedMoveForwardXY = f / sqrt(fLen2)
    }
    let forwardXY = cachedMoveForwardXY
    let rightXY = simd_normalize(simd_cross(forwardXY, planeNormal))
```

## Notes

- 当前网格由 `Renderer.makeWorldXYGridLineVertices` 生成，所有点满足 `z=0`，因此方向键投影到 world XY 能与网格平面保持一致。
- 仍保留 `cameraRightUp` 旧策略，DEBUG 下按 `M` 可切换做手感对比。

