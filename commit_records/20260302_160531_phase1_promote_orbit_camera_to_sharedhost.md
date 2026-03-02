20260302_160531_phase1_promote_orbit_camera_to_sharedhost

## 目的

为 MotionEditor（方案三）做准备：让 MotionEditor 与 Game **共用同一套 orbit 相机交互实现**，从而保证手感与 `Nier2BSkeletonViewerScene` 保持一致，同时避免 MotionEditor 依赖 `GameApp/Simulation`。

## 修改前

Orbit 相机实现分散在 GameApp：

- **控制算法**（包含 drag rotate / pinch zoom / scroll+two-finger pan / rotate gesture roll）：\n
  `GameEngine_Ver_1/GameApp/Simulation/Systems/OrbitCameraControllerSystem.swift`\n
  `OrbitCameraControllerSystem.step(...)`

- **数据结构**（orbit rig + input state）：\n
  `GameEngine_Ver_1/GameApp/Simulation/World/CameraStore.swift`\n
  `struct OrbitCameraRig` / `struct OrbitCameraInputState`

## 修改后

Orbit 相机公共件上移到 SharedHost（Game 与 MotionEditor 共用）：

- `GameEngine_Ver_1/SharedHost/Camera/OrbitCameraControllerSystem.swift`\n
  - **函数**：`OrbitCameraControllerSystem.step(rig:lens:inputState:input:viewportRectPxTopLeft:config:)`

- `GameEngine_Ver_1/SharedHost/Camera/OrbitCameraRig.swift`\n
  - **类型**：`OrbitCameraRig` / `OrbitCameraInputState`

GameApp 的 `CameraStore` 移除重复定义，继续用同名类型（现在来自 SharedHost）。

## 迁移证据（git status / name-status）

```text
# Command: git status --porcelain
# Purpose: 记录本阶段的文件移动/新增/修改形态
M  GameEngine_Ver_1/GameApp/Simulation/World/CameraStore.swift
R  GameEngine_Ver_1/GameApp/Simulation/Systems/OrbitCameraControllerSystem.swift -> GameEngine_Ver_1/SharedHost/Camera/OrbitCameraControllerSystem.swift
A  GameEngine_Ver_1/SharedHost/Camera/OrbitCameraRig.swift
```

## 关键代码片段（after）

### 1) Orbit 控制算法入口

```swift
// File: GameEngine_Ver_1/SharedHost/Camera/OrbitCameraControllerSystem.swift
// Function: OrbitCameraControllerSystem.step(...)
// Purpose: 统一的 orbit 相机交互（zoom/rotate/pan/roll），供 Game 与 MotionEditor 共用
enum OrbitCameraControllerSystem {
    static func step(
        rig: inout OrbitCameraRig,
        lens: PerspectiveLens,
        inputState: inout OrbitCameraInputState,
        input: InputSystem.InputSnapshot,
        viewportRectPxTopLeft: CGRect,
        config: OrbitCameraControllerConfig
    )
}
```

### 2) GameApp CameraStore 仍保存 orbit 状态（类型来自 SharedHost）

```swift
// File: GameEngine_Ver_1/GameApp/Simulation/World/CameraStore.swift
// Struct: CameraStore
// Purpose: World 内的相机组件存储；orbit 相关类型由 SharedHost 提供
struct CameraStore {
    var orbitRigs: [EntityId: OrbitCameraRig] = [:]
    var orbitInput: [EntityId: OrbitCameraInputState] = [:]
}
```

## 影响范围 / 验证点

- `Nier2BSkeletonViewerScene` 以及 `CubeDemoScene` 等继续调用相机控制链路（通过 `CameraControllerSystem.step`），但最终会走 SharedHost 的 `OrbitCameraControllerSystem`。\n
- 由于算法与默认参数未改动，预期交互手感不变。\n
- MotionEditor 后续可直接引用 `SharedHost/Camera`，无需依赖 `GameApp/Simulation`。

