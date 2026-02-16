20260216_123605_zup_world_coordinate_system_migration

## Summary

- **世界坐标系统一为 Z-up（右手系）**：
  - +Z 向上（Up）
  - +X 向右（Right）
  - **-Y 向前（Forward）**，因此 +Y 为后（Back）
- **视空间（View space）约定切换为“前方 +Z”**（仍为右手系、深度 \([0,1]\)）：用于避免在“Z-up 且 -Y forward”下出现镜像/左右反转。
- 同步修正所有依赖旧约定（“前方 -Z”）的代码：`lookAtRH`、`perspectiveRH_ZO`、Orbit/Fly 相机的 `forward/eye`、grab-pan 的 `rayDirVS.z`、以及若干输入映射的符号与叉乘顺序。

## 目标坐标系（After）

- **World（世界）**：RH，+Z up，+X right，-Y forward
- **View（相机视空间）**：RH，**camera forward = +Z**（objects in front => \(z>0\)）
- **Camera local（相机局部轴）**：+X right，+Y up，+Z forward

---

## 1) SimdMath：lookAtRH 改为“view forward = +Z”

### Before（旧约定：objects in front => view z < 0）

```swift
// Path: GameEngine_Ver_1/SimdMath.swift
// Function: lookAtRH(eye:center:up:)
// Purpose (before):
// - RH lookAt，且约定“相机前方是 -Z”（objects in front => view z < 0）。
static func lookAtRH(eye: SIMD3<Float>, center: SIMD3<Float>, up: SIMD3<Float>) -> simd_float4x4 {
    let f = simd_normalize(center - eye)
    let s = simd_normalize(simd_cross(f, up))
    let u = simd_cross(s, f)

    let col0 = SIMD4<Float>(s.x, u.x, -f.x, 0)
    let col1 = SIMD4<Float>(s.y, u.y, -f.y, 0)
    let col2 = SIMD4<Float>(s.z, u.z, -f.z, 0)
    let col3 = SIMD4<Float>(
        -simd_dot(s, eye),
        -simd_dot(u, eye),
        simd_dot(f, eye),
        1
    )
    return simd_float4x4(col0, col1, col2, col3)
}
```

### After（新约定：objects in front => view z > 0，且 right = up × forward）

```swift
// Path: GameEngine_Ver_1/SimdMath.swift
// Function: lookAtRH(eye:center:up:)
// Purpose (after):
// - RH lookAt，且约定“相机前方是 +Z”（objects in front => view z > 0）。
// - 采用 right = up × forward，保持在 Z-up / -Y forward 世界里不出现镜像。
static func lookAtRH(eye: SIMD3<Float>, center: SIMD3<Float>, up: SIMD3<Float>) -> simd_float4x4 {
    let f = simd_normalize(center - eye)
    let r = simd_normalize(simd_cross(up, f))
    let u = simd_cross(f, r)

    let col0 = SIMD4<Float>(r.x, u.x, f.x, 0)
    let col1 = SIMD4<Float>(r.y, u.y, f.y, 0)
    let col2 = SIMD4<Float>(r.z, u.z, f.z, 0)
    let col3 = SIMD4<Float>(
        -simd_dot(r, eye),
        -simd_dot(u, eye),
        -simd_dot(f, eye),
        1
    )
    return simd_float4x4(col0, col1, col2, col3)
}
```

---

## 2) SimdMath：perspectiveRH_ZO 改为“w = +z_view（前方 +Z）”

### Before（旧约定：w = -z_view）

```swift
// Path: GameEngine_Ver_1/SimdMath.swift
// Function: perspectiveRH_ZO(fovyRadians:aspect:nearZ:farZ:)
// Purpose (before):
// - RH + depth [0,1]，但视空间前方是 -Z，所以 w_clip = -z_view。
let zScale = farZ / (nearZ - farZ)
let wzScale = (nearZ * farZ) / (nearZ - farZ)

let col2 = SIMD4<Float>(0, 0, zScale, -1)
let col3 = SIMD4<Float>(0, 0, wzScale, 0)
```

### After（新约定：w = +z_view；near->0, far->1）

```swift
// Path: GameEngine_Ver_1/SimdMath.swift
// Function: perspectiveRH_ZO(fovyRadians:aspect:nearZ:farZ:)
// Purpose (after):
// - RH + depth [0,1]，且视空间前方是 +Z，所以 w_clip = +z_view。
// - z=near -> 0, z=far -> 1
let zScale = farZ / (farZ - nearZ)
let wzScale = (-nearZ * farZ) / (farZ - nearZ)

let col2 = SIMD4<Float>(0, 0, zScale, 1) // w_clip = +z_view
let col3 = SIMD4<Float>(0, 0, wzScale, 0)
```

---

## 3) PerspectiveLens：同步更新注释（前方 +Z）

### Before

```swift
// Path: GameEngine_Ver_1/Camera/PerspectiveLens.swift
// Purpose (before): 注释写死“前方 -Z”。
/// - In view space, objects in front of the camera have negative z (RH convention).
```

### After

```swift
// Path: GameEngine_Ver_1/Camera/PerspectiveLens.swift
// Purpose (after): 注释改为“前方 +Z”。
/// - In view space, objects in front of the camera have positive z.
```

---

## 4) OrbitCamera：local +Z 作为 forward，并用默认姿态对齐 Z-up / -Y forward

### Before（local forward = -Z；eye = target + orientation*(0,0,distance)）

```swift
// Path: GameEngine_Ver_1/Runtime/OrbitCamera.swift
// Purpose (before): local -Z 为 forward（towards screen），eye 用 +Z*distance 推出。
var forward: SIMD3<Float> { orientation.act(SIMD3<Float>(0, 0, -1)) } // towards screen
var eye: SIMD3<Float> { target + orientation.act(SIMD3<Float>(0, 0, distance)) }
```

### After（local forward = +Z；eye = target - forward*distance；默认朝向面向 world -Y，up=+Z）

```swift
// Path: GameEngine_Ver_1/Runtime/OrbitCamera.swift
// Purpose (after):
// - local +Z 为 forward（into the scene），与 view-space +Z forward 对齐。
// - eye = target - forward * distance（相机在 target 的“后方”）。
// - defaultOrientation：Z-up world，camera faces world forward (-Y)。
static let defaultOrientation: simd_quatf =
    simd_quatf(angle: Float.pi * 0.5, axis: SIMD3<Float>(1, 0, 0))

var forward: SIMD3<Float> { orientation.act(SIMD3<Float>(0, 0, 1)) } // into the scene
var eye: SIMD3<Float> { target - forward * distance }
```

---

## 5) FlyCamera：local +Z 作为 forward，并修正 removeRoll 的 RH 叉乘顺序与基向量重建

### Before（local forward = -Z；removeRoll 用 forward×up；列向量用 (r,u,-f)）

```swift
// Path: GameEngine_Ver_1/Runtime/FlyCamera.swift
// Purpose (before):
// - local -Z 为 forward。
// - removeRoll：r = cross(f, upNoRoll)，且矩阵列第三列用 -f。
var forward: SIMD3<Float> { orientation.act(SIMD3<Float>(0, 0, -1)) }

var r = simd_cross(f, upNoRoll)
var u = simd_cross(r, f)
let m = simd_float3x3(columns: (r, u, -f))
orientation = simd_normalize(simd_quatf(m))
```

### After（local forward = +Z；RH：right = up×forward；列向量用 (r,u,f)）

```swift
// Path: GameEngine_Ver_1/Runtime/FlyCamera.swift
// Purpose (after):
// - local +Z 为 forward（into the scene）。
// - removeRoll：right = up × forward（RH，保证 right×up=forward）。
// - 列向量第三列直接使用 +f（local +Z -> world forward）。
var forward: SIMD3<Float> { orientation.act(SIMD3<Float>(0, 0, 1)) }

var r = simd_cross(upNoRoll, f)
var u = simd_cross(f, r)
let m = simd_float3x3(columns: (r, u, f))
orientation = simd_normalize(simd_quatf(m))
```

---

## 6) Grab-pan：rayDirVS 的视空间射线从 z=-1 改为 z=+1

> 由于视空间前方从 -Z 改成 +Z，屏幕射线方向的 z 分量必须同步翻转，否则平面求交会反号，pan 会失真。

### CubeDemoScene

```swift
// Path: GameEngine_Ver_1/Runtime/CubeDemoScene.swift
// Function: rayDirVS(fromPx:)
// Purpose: view forward = +Z，所以射线 dirVS.z = +1。
// Before: SIMD3<Float>(..., ..., -1)
// After : SIMD3<Float>(..., ...,  1)
var d = SIMD3<Float>(ndcX * tanHalfFovX, ndcY * tanHalfFovY, 1)
```

### Nier2BScene

```swift
// Path: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Function: rayDirVS(fromPx:)
// Purpose: view forward = +Z，所以射线 dirVS.z = +1。
var d = SIMD3<Float>(ndcX * tanHalfFovX, ndcY * tanHalfFovY, 1)
```

---

## 7) 输入映射：yaw 的符号与“右向量”的叉乘顺序对齐新坐标系

### 7.1 Orbit drag yaw：从 -dx 改为 +dx（CubeDemoScene / Nier2BScene）

```swift
// Path: GameEngine_Ver_1/Runtime/CubeDemoScene.swift
// Function: applyScreenSpaceOrbitDrag(dxPx:dyPx:pitchSign:)
// Purpose:
// - 在新 view/proj 约定下，为保持“拖右 -> 看/转右”的直觉，将 yaw 从 -dx 调整为 +dx。
let yawRad = dxPx * rotationSpeedRadPerPx
```

```swift
// Path: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Function: applyScreenSpaceOrbitDrag(dxPx:dyPx:pitchSign:)
let yawRad = dxPx * rotationSpeedRadPerPx
```

### 7.2 Fly mouse yaw：从 -dx 改为 +dx（Nier2BScene）

```swift
// Path: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Function: updateFly(input:dt:)
// Purpose: 鼠标右移 -> yaw 正向 -> 视角右转（绕 worldUp=+Z）。
let yaw = dx * flyLookSpeedRadPerPx
```

### 7.3 Arrow key “投影到 world XY” 的 right：改为 right = up × forward

```swift
// Path: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Purpose:
// - worldUp = +Z（planeNormal=(0,0,1)）
// - worldForward = -Y（cachedMoveForwardXY 默认改为 (0,-1,0)）
// - RH: right = up × forward（因此用 cross(planeNormal, forwardXY)）
private var cachedMoveForwardXY = SIMD3<Float>(0, -1, 0)
let rightXY = simd_normalize(simd_cross(planeNormal, forwardXY))
```

---

## Notes / Follow-ups

- 由于 **view/projection 的前向约定切换**，如果你运行后发现模型“里外翻转/被裁掉”，优先在 `GameEngine_Ver_1/Rendering/Renderer.swift` 检查并调整：\n
  - `enc.setFrontFacing(...)`\n
  - `enc.setCullMode(...)`\n
  以与新 mvp 变换保持一致（本次迁移未在 Renderer 里强行改动该设置）。\n

