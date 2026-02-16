20260216_133936_camera_local_axes_match_world_scheme1

## Summary

- **方案1落地**：保持现有 world 坐标（+X 右、+Y 深度/进场景、+Z 上，且 -Y 指向镜头）不变，把 **相机 local 轴语义改成与 world 一致**：\n
  - camera local +X = right\n
  - camera local +Y = forward(depth)\n
  - camera local +Z = up\n
- **渲染 view space 约定保持标准**：仍是 RH 且“前方 -Z”（`lookAtRH` / `perspectiveRH_ZO` 不动），避免牵连投影、shader、grab-pan 等大量逻辑。\n
- 同步修正 `OrbitCamera.eye` 的推导方式与 `FlyCamera.removeRoll` 的姿态重建，使其与新的 local 轴一致。\n

---

## 1) OrbitCamera：local 轴改为 (X=right, Y=forward, Z=up)，并改用 eye = target - forward * distance

### Before（local +Y=up, local -Z=forward；eye 用 local +Z 偏移）

```swift
// Path: GameEngine_Ver_1/Runtime/OrbitCamera.swift
// Purpose (before):
// - 相机 local 轴语义与 world 不一致：
//   - local +Y = up
//   - local -Z = forward
// - eye 使用 local +Z * distance 偏移（等价于 “从 target 往屏幕外走 distance”）。
// - defaultOrientation 不是 identity，需要额外旋转才能对齐 Z-up。
static let defaultOrientation: simd_quatf =
    simd_quatf(angle: Float.pi * 0.5, axis: SIMD3<Float>(1, 0, 0))

var right: SIMD3<Float> { orientation.act(SIMD3<Float>(1, 0, 0)) }
var up: SIMD3<Float> { orientation.act(SIMD3<Float>(0, 1, 0)) }
var forward: SIMD3<Float> { orientation.act(SIMD3<Float>(0, 0, -1)) } // towards screen

var eye: SIMD3<Float> { target + orientation.act(SIMD3<Float>(0, 0, distance)) }
```

### After（local 与 world 一致；defaultOrientation=identity；eye 由 forward 推导）

```swift
// Path: GameEngine_Ver_1/Runtime/OrbitCamera.swift
// Purpose (after):
// - 相机 local 轴与 world 轴语义一致（camera 作为 world 实体更直观）：
//   - local +X = right
//   - local +Y = forward(depth)
//   - local +Z = up
// - defaultOrientation = identity：local 轴在初始状态与 world 轴重合。
// - eye = target - forward * distance：相机在 target 的“后方”（沿 -forward）。
static let defaultOrientation: simd_quatf =
    simd_quatf(angle: 0, axis: SIMD3<Float>(0, 0, 1))

var right: SIMD3<Float> { orientation.act(SIMD3<Float>(1, 0, 0)) }
var up: SIMD3<Float> { orientation.act(SIMD3<Float>(0, 0, 1)) }
var forward: SIMD3<Float> { orientation.act(SIMD3<Float>(0, 1, 0)) } // into the scene

var eye: SIMD3<Float> { target - forward * distance }
```

---

## 2) FlyCamera：local 轴改为 (X=right, Y=forward, Z=up)，并在 removeRoll 按新轴重建 orientation

### Before（local +Y=up, local -Z=forward；removeRoll 用 (right, up, -forward) 重建）

```swift
// Path: GameEngine_Ver_1/Runtime/FlyCamera.swift
// Purpose (before):
// - local 轴语义与 world 不一致：
//   - up = act((0,1,0))
//   - forward = act((0,0,-1))
// - removeRoll 末尾用 (r, u, -f) 作为 local->world 旋转矩阵列向量（匹配旧 local 定义）。
var up: SIMD3<Float> { orientation.act(SIMD3<Float>(0, 1, 0)) }
var forward: SIMD3<Float> { orientation.act(SIMD3<Float>(0, 0, -1)) }

let m = simd_float3x3(columns: (r, u, -f))
orientation = simd_normalize(simd_quatf(m))
```

### After（local 与 world 一致；removeRoll 用 (right, forward, up) 重建）

```swift
// Path: GameEngine_Ver_1/Runtime/FlyCamera.swift
// Function: removeRoll(worldUp:)
// Purpose (after):
// - local 轴语义与 world 一致：
//   - up = act((0,0,1))
//   - forward = act((0,1,0))
// - removeRoll 保持 forward 不变，计算 right = forward × upNoRoll（RH），再正交化 up。\n
// - 最终用列向量 (right, forward, up) 重建 local->world orientation（对应 local +X/+Y/+Z）。
var up: SIMD3<Float> { orientation.act(SIMD3<Float>(0, 0, 1)) }
var forward: SIMD3<Float> { orientation.act(SIMD3<Float>(0, 1, 0)) }

// Local axes are (right, forward, up) = (+X, +Y, +Z).
let m = simd_float3x3(columns: (r, f, u))
orientation = simd_normalize(simd_quatf(m))
```

---

## Notes

- 本次是“系统性方案1”的实现：**world 坐标不变**，只让 camera local 的轴语义与 world 统一。\n
- `lookAtRH` / `perspectiveRH_ZO`、grab-pan 的 `rayDirVS.z`、shader 等均无需改动（仍用标准 view-space 前方 -Z）。\n

