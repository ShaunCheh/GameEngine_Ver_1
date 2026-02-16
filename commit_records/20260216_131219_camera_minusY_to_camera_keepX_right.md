20260216_131219_camera_minusY_to_camera_keepX_right

## Summary

- **保持 Z-up**：worldUp 固定为 +Z。
- **将“指向镜头”的方向改为 -Y**：默认相机位于 world 的 **-Y 侧**（从原点指向相机的向量为 -Y）。
- **保证默认视角下 +X 在屏幕右侧**：将 view/projection 约定切回 **RH 且“前方 -Z”**（标准约定），并同步修正依赖该约定的 grab-pan 射线、yaw 符号与平面投影叉乘顺序。

> 备注：本记录是对 `20260216_123605_zup_world_coordinate_system_migration.md` 的后续调整。\n

---

## 1) 修改一：让“指向镜头”的方向为 -Y（默认相机在 -Y 侧）

### Before（相机在 +Y 侧；指向镜头为 +Y）

```swift
// Path: GameEngine_Ver_1/Runtime/OrbitCamera.swift
// Purpose (before):
// - 在上一次迁移（view forward=+Z）后：
//   - 相机默认 forward = world -Y
//   - 相机 eye = target + world +Y * distance
//   => 指向镜头为 +Y
static let defaultOrientation: simd_quatf =
    simd_quatf(angle: Float.pi * 0.5, axis: SIMD3<Float>(1, 0, 0))

var forward: SIMD3<Float> { orientation.act(SIMD3<Float>(0, 0, 1)) } // local +Z
var eye: SIMD3<Float> { target - forward * distance }
```

### After（相机在 -Y 侧；指向镜头为 -Y）

```swift
// Path: GameEngine_Ver_1/Runtime/OrbitCamera.swift
// Purpose (after):
// - 切回标准 view forward=-Z 后：
//   - local +Z 映射为“从 target 指向 eye”的方向
//   - 令 local +Z -> world -Y，即可让“指向镜头”为 -Y
// - 同时保持 Z-up：camera.up -> world +Z
static let defaultOrientation: simd_quatf =
    simd_quatf(angle: Float.pi * 0.5, axis: SIMD3<Float>(1, 0, 0))

var forward: SIMD3<Float> { orientation.act(SIMD3<Float>(0, 0, -1)) } // local -Z
var eye: SIMD3<Float> { target + orientation.act(SIMD3<Float>(0, 0, distance)) }
```

（补充）FlyCamera 的默认起点也移动到 -Y 侧，避免未同步时落在 +Y：

```swift
// Path: GameEngine_Ver_1/Runtime/FlyCamera.swift
// Function: init(...)
// Purpose (after): 默认 position 在 world -Y 侧；并与 OrbitCamera 的默认 orientation 对齐。
init(
    position: SIMD3<Float> = SIMD3<Float>(0, -3, 0),
    orientation: simd_quatf = {
        let qX90 = simd_quatf(angle: Float.pi * 0.5, axis: SIMD3<Float>(1, 0, 0))
        return simd_normalize(qX90)
    }()
) { /* ... */ }
```

---

## 2) 修改二：保持 Z-up 与 -Y 指向镜头，同时让 +X 在屏幕右侧（修正 view/projection 与依赖逻辑）

### 2.1 SimdMath：view/projection 从 “前方 +Z” 切回 “前方 -Z”（RH）

#### Before（前方 +Z）

```swift
// Path: GameEngine_Ver_1/SimdMath.swift
// Function: lookAtRH(eye:center:up:)
// Purpose (before): 视空间前方 +Z（objects in front => view z > 0），right = up × forward。
let r = simd_normalize(simd_cross(up, f))
let u = simd_cross(f, r)
let col2 = SIMD4<Float>(r.z, u.z, f.z, 0)
let col3 = SIMD4<Float>(-simd_dot(r, eye), -simd_dot(u, eye), -simd_dot(f, eye), 1)

// Path: GameEngine_Ver_1/SimdMath.swift
// Function: perspectiveRH_ZO(...)
// Purpose (before): w_clip = +z_view（前方 +Z）。
let col2 = SIMD4<Float>(0, 0, zScale, 1)
```

#### After（前方 -Z，恢复标准 RH 约定）

```swift
// Path: GameEngine_Ver_1/SimdMath.swift
// Function: lookAtRH(eye:center:up:)
// Purpose (after): 视空间前方 -Z（objects in front => view z < 0），标准 RH lookAt。
let s = simd_normalize(simd_cross(f, up))
let u = simd_cross(s, f)
let col2 = SIMD4<Float>(s.z, u.z, -f.z, 0)
let col3 = SIMD4<Float>(-simd_dot(s, eye), -simd_dot(u, eye), simd_dot(f, eye), 1)

// Path: GameEngine_Ver_1/SimdMath.swift
// Function: perspectiveRH_ZO(...)
// Purpose (after): w_clip = -z_view（前方 -Z）。
let col2 = SIMD4<Float>(0, 0, zScale, -1)
```

同时把 `PerspectiveLens` 注释同步切回：

```swift
// Path: GameEngine_Ver_1/Camera/PerspectiveLens.swift
// Purpose (after): 前方 -Z（objects in front => view z < 0）。
/// - In view space, objects in front of the camera have negative z (RH convention).
```

### 2.2 Grab-pan：rayDirVS 的 z 从 +1 切回 -1

```swift
// Path: GameEngine_Ver_1/Runtime/CubeDemoScene.swift
// Function: rayDirVS(fromPx:)
// Purpose (after): view forward=-Z，所以射线 dirVS.z = -1。
var d = SIMD3<Float>(ndcX * tanHalfFovX, ndcY * tanHalfFovY, -1)

// Path: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Function: rayDirVS(fromPx:)
var d = SIMD3<Float>(ndcX * tanHalfFovX, ndcY * tanHalfFovY, -1)
```

### 2.3 yaw 符号与“右向量”叉乘顺序：对齐标准 view forward=-Z

```swift
// Path: GameEngine_Ver_1/Runtime/CubeDemoScene.swift
// Function: applyScreenSpaceOrbitDrag(dxPx:dyPx:pitchSign:)
// Purpose (after): 恢复 yaw = -dx（与 view forward=-Z 的旧交互一致）。
let yawRad = -dxPx * rotationSpeedRadPerPx

// Path: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Function: updateFly(input:dt:)
// Purpose (after): Fly yaw 恢复为 -dx（绕 worldUp=+Z）。
let yaw = -dx * flyLookSpeedRadPerPx
```

```swift
// Path: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Purpose (after):
// - 现在默认“远离镜头的方向”为 world +Y（into scene），-Y 指向镜头。
// - 在 world XY 投影下，right = forward × up（RH）。
private var cachedMoveForwardXY = SIMD3<Float>(0, 1, 0) // worldForward
let rightXY = simd_normalize(simd_cross(forwardXY, planeNormal)) // planeNormal = worldUp = +Z
```

