20260217_143818

## 变更目标（Stage B：相机系统化）

把相机从 `Scene` 私有状态迁移到 **World + Systems（ECS-lite）**：

- 用 `CameraEntity + CameraStore` 承载相机状态（Orbit/Fly/ThirdPerson）。
- 把 Orbit 的输入映射（zoom/rotate/pan/roll）收敛到 `CameraControllerSystem`/`OrbitCameraControllerSystem`。
- 把 pointer-capture（锁定鼠标到屏幕中心）的意图作为 **系统输出** 写到 World（便于后续 `EngineRuntime`/Presentation 读取）。

> 时间戳来自系统命令：`date +"%Y%m%d_%H%M%S"` → `20260217_143818`

## 文件变更清单

- **修改**
  - `GameEngine_Ver_1/World/World.swift`
  - `GameEngine_Ver_1/Runtime/CubeDemoScene.swift`
  - `GameEngine_Ver_1/Runtime/Nier2BScene.swift`
- **新增（本次 Stage B 新文件）**
  - `GameEngine_Ver_1/World/CameraStore.swift`
  - `GameEngine_Ver_1/Systems/OrbitCameraControllerSystem.swift`
  - `GameEngine_Ver_1/Systems/CameraControllerSystem.swift`

---

## 1) World 增加 CameraStore

### Before

```swift
// File: GameEngine_Ver_1/World/World.swift
// Type: World
// Before: 只有 Transform / Renderable 等基础组件。
var transforms: [EntityId: Transform] = [:]
var renderables: [EntityId: RenderableComponent] = [:]
```

### After

```swift
// File: GameEngine_Ver_1/World/World.swift
// Type: World
// After: 增加 world.cameras 作为相机组件存储（Stage B 基础设施）。
var transforms: [EntityId: Transform] = [:]
var renderables: [EntityId: RenderableComponent] = [:]
var cameras: CameraStore = .init()
```

---

## 2) 新增 CameraStore（CameraEntity + Rig + Lens + Intent）

### Before

```swift
// File: GameEngine_Ver_1/World/CameraStore.swift
// Before: （文件不存在）
```

### After（关键结构）

```swift
// File: GameEngine_Ver_1/World/CameraStore.swift
// Types: CameraMode / OrbitCameraRig / OrbitCameraInputState / CameraStore
// Purpose:
// - 把相机状态（模式/镜头/rig/input state）放进 World
// - pointerCaptureWantsLockedCenter 是系统输出（供 Runtime/Presentation 使用）

enum CameraMode: Equatable {
    case orbit
    case fly
    case thirdPerson
}

struct OrbitCameraRig {
    var target: SIMD3<Float>
    var distance: Float
    private(set) var orientation: simd_quatf

    var right: SIMD3<Float> { orientation.act(SIMD3<Float>(1, 0, 0)) }
    var up: SIMD3<Float> { orientation.act(SIMD3<Float>(0, 0, 1)) }
    var forward: SIMD3<Float> { orientation.act(SIMD3<Float>(0, 1, 0)) }

    var eye: SIMD3<Float> { target - forward * distance }
    var viewMatrix: simd_float4x4 { simd_float4x4.lookAtRH(eye: eye, center: target, up: up) }

    mutating func rotate(yawRadians: Float, pitchRadians: Float, rollRadians: Float = 0) { /* ... */ }
}

struct OrbitCameraInputState {
    var touchPositionsPx: [Int: CGPoint] = [:]
}

struct CameraStore {
    var active: EntityId? = nil
    var modes: [EntityId: CameraMode] = [:]
    var pointerCaptureWantsLockedCenter: [EntityId: Bool] = [:]

    var lenses: [EntityId: PerspectiveLens] = [:]

    var orbitRigs: [EntityId: OrbitCameraRig] = [:]
    var orbitInput: [EntityId: OrbitCameraInputState] = [:]

    var flyCameras: [EntityId: FlyCamera] = [:]
    var thirdPersonRigs: [EntityId: ThirdPersonCameraRig] = [:]
}
```

---

## 3) 新增 OrbitCameraControllerSystem：收敛 Orbit 输入映射

### Before

```swift
// File: GameEngine_Ver_1/Systems/OrbitCameraControllerSystem.swift
// Before: （文件不存在）
```

### After（关键逻辑：zoom/rotate/pan/roll）

```swift
// File: GameEngine_Ver_1/Systems/OrbitCameraControllerSystem.swift
// Type: OrbitCameraControllerSystem
// Function: step(...)
// Purpose:
// - 统一 Orbit 控制（原本在 CubeDemoScene / Nier2BScene 中重复）
// - 复用既有算法：抓取平移（grab-pan）、屏幕空间 yaw/pitch、双指旋转->roll

struct OrbitCameraControllerConfig: Equatable {
    var minDistance: Float = 1.2
    var maxDistance: Float = 12.0
    var rotationSpeedRadPerPx: Float = 0.005
    var zoomSpeedUnitsPerMagnifyDelta: Float = 6.0
    var rollSpeedRadPerRad: Float = 1.0
    var touchPitchSign: Float = -1
    var mousePitchSign: Float = 1
}

enum OrbitCameraControllerSystem {
    static func step(
        rig: inout OrbitCameraRig,
        lens: PerspectiveLens,
        inputState: inout OrbitCameraInputState,
        input: InputSystem.InputSnapshot,
        viewportRectPxTopLeft: CGRect,
        config: OrbitCameraControllerConfig
    ) {
        // 1) zoom: magnificationDelta -> distance
        // 2) rotate: 单指/左键拖拽 -> yaw/pitch（pitch sign 依平台配置）
        // 2.5) pan: scroll / 两指拖拽 -> grab-pan（保持抓取点跟随光标/质心）
        // 3) roll: rotationDeltaRad -> roll（相机 roll 取负号保持“直接操控”的视觉方向）
        /* ... */
    }
}
```

> 注：iOS 两指平移与单指旋转共享同一份 `touchPositionsPx`，本次实现通过 `consumeTouchDeltas(...)` 在同一轮事件中先算 delta 再更新缓存，避免“先更新导致另一条路径读不到 prev”的覆盖问题。

---

## 4) 新增 CameraControllerSystem：写出 pointer-capture intent，并在 Orbit 模式驱动 OrbitController

### Before

```swift
// File: GameEngine_Ver_1/Systems/CameraControllerSystem.swift
// Before: （文件不存在）
```

### After

```swift
// File: GameEngine_Ver_1/Systems/CameraControllerSystem.swift
// Type: CameraControllerSystem
// Function: step(world:input:viewportRectPxTopLeft:orbitConfig:)
// Purpose:
// - 每帧写出 pointer capture 意图：fly/thirdPerson -> lockedCenter
// - orbit 模式下委托给 OrbitCameraControllerSystem 统一处理输入

enum CameraControllerSystem {
    static func step(
        world: inout World,
        input: InputSystem.InputSnapshot,
        viewportRectPxTopLeft: CGRect,
        orbitConfig: OrbitCameraControllerConfig
    ) {
        guard let cam = world.cameras.active else { return }
        let mode = world.cameras.modes[cam] ?? .orbit

        // System output: pointer capture intent.
        world.cameras.pointerCaptureWantsLockedCenter[cam] = (mode == .fly || mode == .thirdPerson)

        // Orbit controls (shared across scenes).
        guard mode == .orbit else { return }

        var rig = world.cameras.orbitRigs[cam] ?? OrbitCameraRig(target: SIMD3<Float>(0, 0, 0), distance: 3)
        var orbitInput = world.cameras.orbitInput[cam] ?? OrbitCameraInputState()
        let lens = world.cameras.lenses[cam] ?? PerspectiveLens()

        OrbitCameraControllerSystem.step(/* ... */)

        world.cameras.orbitRigs[cam] = rig
        world.cameras.orbitInput[cam] = orbitInput
    }
}
```

---

## 5) CubeDemoScene 迁移：Scene 不再持有 OrbitCamera；改为 CameraEntity + System 驱动

### Before（关键：Scene 持有 OrbitCamera，并在 update 内部直接处理输入）

```swift
// File: GameEngine_Ver_1/Runtime/CubeDemoScene.swift
// Before: Scene 私有状态包含 OrbitCamera + lens + 手势处理（zoom/rotate/pan/roll）

private let camera = OrbitCamera(target: SIMD3<Float>(0, 0, 0), distance: 3.0)
private let lens = PerspectiveLens()

func update(input: InputSystem.InputSnapshot, viewportRectPxTopLeft: CGRect) {
    // 1) Zoom (pinch / magnify)
    // 2) Rotation (drag)
    // 2.5) Pan (scroll / two-finger)
    // 3) Roll (rotation gesture)
    // ...（细节实现略；本次被收敛到 OrbitCameraControllerSystem）...
    updateViewMatrix()
}
```

### After（关键：创建 cameraEntity 写入 world.cameras；update 只调用系统）

```swift
// File: GameEngine_Ver_1/Runtime/CubeDemoScene.swift
// After: Scene 只负责组装 World（含 cameraEntity），并调用 CameraControllerSystem

private var world: World
private let cameraEntity: EntityId
private let orbitConfig = OrbitCameraControllerConfig()

init() {
    var w = World()
    /* ... cube entity ... */
    let camera = w.createEntity()
    w.cameras.active = camera
    w.cameras.modes[camera] = .orbit
    w.cameras.pointerCaptureWantsLockedCenter[camera] = false
    w.cameras.lenses[camera] = PerspectiveLens()
    w.cameras.orbitRigs[camera] = OrbitCameraRig(target: SIMD3<Float>(0, 0, 0), distance: 3.0)
    w.cameras.orbitInput[camera] = OrbitCameraInputState()
    self.world = w
    self.cameraEntity = camera
}

func update(input: InputSystem.InputSnapshot, viewportRectPxTopLeft: CGRect) {
    CameraControllerSystem.step(world: &world,
                                input: input,
                                viewportRectPxTopLeft: viewportRectPxTopLeft,
                                orbitConfig: orbitConfig)
    updateViewMatrix()
}
```

---

## 6) Nier2BScene 迁移：相机状态进入 World；Orbit 输入迁移到系统；pointer-capture 意图从 World 读

### Before（关键：Scene 私有 OrbitCamera + lens + enum CameraMode + touchPositions）

```swift
// File: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Before: Scene 私有相机状态（OrbitCamera + lens + mode + touch tracking）。

private let camera = OrbitCamera(target: SIMD3<Float>(0, 0, 0), distance: 3.0)
private let lens = PerspectiveLens()
private let lighting = RenderLightingRig.headlightPoint()

private enum CameraMode: Equatable {
    case orbit
    case fly
    case thirdPerson
}
private var cameraMode: CameraMode = .orbit
private var flyCamera = FlyCamera()
private var thirdRig = ThirdPersonCameraRig()

private var touchPositionsPx: [Int: CGPoint] = [:]
```

### After（关键：World + cameraEntity + CameraStore 组件；mode/rig/lens/fly/third 通过 world.cameras 读写）

```swift
// File: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// After: 相机状态迁入 world.cameras；Scene 通过 computed property 访问/写回。

private var world: World
private let cameraEntity: EntityId
private let orbitConfig = OrbitCameraControllerConfig()

private var cameraMode: CameraMode {
    get { world.cameras.modes[cameraEntity] ?? .orbit }
    set { world.cameras.modes[cameraEntity] = newValue }
}

private var camera: OrbitCameraRig {
    get { world.cameras.orbitRigs[cameraEntity] ?? OrbitCameraRig(target: SIMD3<Float>(0, 0, 0), distance: 3) }
    set { world.cameras.orbitRigs[cameraEntity] = newValue }
}

private var lens: PerspectiveLens {
    get { world.cameras.lenses[cameraEntity] ?? PerspectiveLens() }
    set { world.cameras.lenses[cameraEntity] = newValue }
}

private var flyCamera: FlyCamera { /* world.cameras.flyCameras[...] */ }
private var thirdRig: ThirdPersonCameraRig { /* world.cameras.thirdPersonRigs[...] */ }
```

### Nier2BScene.init：创建 cameraEntity 并初始化组件

```swift
// File: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Function: init()
// Purpose: 初始化 world + camera entity，并保持原先默认 orbit 状态。

var w = World()
let cam = w.createEntity()
w.cameras.active = cam
w.cameras.modes[cam] = .orbit
w.cameras.pointerCaptureWantsLockedCenter[cam] = false
w.cameras.lenses[cam] = PerspectiveLens()
w.cameras.orbitRigs[cam] = OrbitCameraRig(target: SIMD3<Float>(0, 0, 0), distance: 3.0)
w.cameras.orbitInput[cam] = OrbitCameraInputState()
w.cameras.flyCameras[cam] = FlyCamera()
w.cameras.thirdPersonRigs[cam] = ThirdPersonCameraRig()
self.world = w
self.cameraEntity = cam
```

### Nier2BScene.update：每帧先执行 CameraControllerSystem（写 intent + 处理 orbit 输入）

```swift
// File: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Function: update(input:viewportRectPxTopLeft:)
// Purpose: 系统化相机控制（orbit 输入收敛、pointer capture intent 输出）。

CameraControllerSystem.step(
    world: &world,
    input: input,
    viewportRectPxTopLeft: viewportRectPxTopLeft,
    orbitConfig: orbitConfig
)
```

### wantsPointerLockedToCenter：从 world.cameras 的系统输出读取

```swift
// File: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Property: wantsPointerLockedToCenter
// Purpose: 让 EngineRuntime 仍可通过 Scene property 读取，但数据来源已变为“系统输出”。

var wantsPointerLockedToCenter: Bool {
    world.cameras.pointerCaptureWantsLockedCenter[cameraEntity]
        ?? (cameraMode == .fly || cameraMode == .thirdPerson)
}
```

> 说明：Fly/ThirdPerson 的“控制逻辑”目前仍在 `Nier2BScene.updateFly/updateThirdPerson` 内（未完全搬到系统），但其状态已迁入 `world.cameras.flyCameras/thirdPersonRigs`，为后续继续系统化铺路。

---

## 行为验收点（本次实现的预期效果）

- Orbit 相机的 zoom/rotate/pan/roll 行为从 Scene 中移除，集中到 `OrbitCameraControllerSystem`，并由 `CameraControllerSystem` 调用（避免 Cube/Nier 两处重复实现）。
- pointer capture 意图成为 **World 的系统输出**（`pointerCaptureWantsLockedCenter`），并可被 `EngineRuntime` 间接读取（经由 `demoScene.wantsPointerLockedToCenter`）。

