20260305_172944_motioneditor_orbit_zoom_mindistance_logs_maxdistance

### 背景 / 目标
- **问题现象**：iPad 上双指捏合缩放“到一定程度缩不动”，且用户感知 `minDistance` 调整后“最小缩放看起来没有变化”。
- **目标**：
  - 把 orbit 相机的 **最小可缩放距离**下调，允许更近距离观察；
  - 增加 **pinch 缩放链路日志**，明确每次捏合的 `magnificationDelta`、distance 变化、是否触发 clamp；
  - 把 **maxDistance** 以及相关的 **farZ** 上调，避免缩远方向一直 `HIT_MAX` 卡死/远裁剪造成误判。

---

### 修改 1：下调 `minDistance` + 上调 `maxDistance` + 上调 `farZ`（MotionEditor Phase1）

#### 修改前

```swift
// Path: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Type: MotionEditorPhase1Runtime
// Function: (property initialization, used by tick/makeFrame camera update)
// Purpose: Orbit camera lens/config defaults (before tuning)
private var orbitRig: OrbitCameraRig
private var orbitInputState: OrbitCameraInputState = .init()
private var lens: PerspectiveLens = .init(nearZ: 0.001, farZ: 100.0)
private let orbitConfig: OrbitCameraControllerConfig = .init(minDistance: 0.01)
```

#### 修改后

```swift
// Path: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Type: MotionEditorPhase1Runtime
// Function: (property initialization, used by tick/makeFrame camera update)
// Purpose:
// - 下调 minDistance：允许更近距离缩放
// - 上调 maxDistance：避免缩远方向过早 HIT_MAX
// - 上调 farZ：拉远后不被远裁剪误导（看起来像“缩放不生效”）
private var orbitRig: OrbitCameraRig
private var orbitInputState: OrbitCameraInputState = .init()
private var lens: PerspectiveLens = .init(nearZ: 0.001, farZ: 2000.0)
private let orbitConfig: OrbitCameraControllerConfig = .init(minDistance: 0.001, maxDistance: 200.0)
```

---

### 修改 2：增加双指捏合（pinch/magnify）缩放日志（Orbit 控制器共享代码）

#### 修改前

```swift
// Path: GameEngine_Ver_1/SharedHost/Camera/OrbitCameraControllerSystem.swift
// Type: OrbitCameraControllerSystem
// Function: step(rig:lens:inputState:input:viewportRectPxTopLeft:config:)
// Purpose: Zoom (pinch / magnify) distance integration without debug logs
// 1) Zoom (pinch / magnify)
if input.magnificationDelta != 0 {
    rig.distance -= Float(input.magnificationDelta) * config.zoomSpeedUnitsPerMagnifyDelta
    rig.distance = max(config.minDistance, min(config.maxDistance, rig.distance))
}
```

#### 修改后

```swift
// Path: GameEngine_Ver_1/SharedHost/Camera/OrbitCameraControllerSystem.swift
// Type: OrbitCameraControllerSystem
// Function: step(rig:lens:inputState:input:viewportRectPxTopLeft:config:)
// Purpose:
// - 打印 pinch 缩放的“未夹紧/已夹紧”distance，以及是否 HIT_MIN/HIT_MAX
// - 帮助定位“minDistance 看起来没变化”到底是 clamp 还是输入方向问题
#if DEBUG
private static var zoomDbgRemaining: Int = 240
#endif

// 1) Zoom (pinch / magnify)
if input.magnificationDelta != 0 {
    let pre = rig.distance
    let delta = Float(input.magnificationDelta) * config.zoomSpeedUnitsPerMagnifyDelta
    let unclamped = pre - delta
    let clamped = max(config.minDistance, min(config.maxDistance, unclamped))
    rig.distance = clamped

#if DEBUG
    if zoomDbgRemaining > 0 {
        zoomDbgRemaining -= 1
        let didClampMin = (clamped <= config.minDistance + 1e-6)
        let didClampMax = (clamped >= config.maxDistance - 1e-6)
        print(
            "[OrbitZoomDbg]"
            + " magDelta=\\(input.magnificationDelta)"
            + " speed=\\(config.zoomSpeedUnitsPerMagnifyDelta)"
            + " dist \\(pre) -> \\(clamped)"
            + " unclamped=\\(unclamped)"
            + " clamp[min=\\(config.minDistance) max=\\(config.maxDistance)]"
            + (didClampMin ? " HIT_MIN" : "")
            + (didClampMax ? " HIT_MAX" : "")
            + " lens[near=\\(lens.nearZ) far=\\(lens.farZ)]"
        )
    }
#endif
}
```

---

### 验证方式（基于日志）
- **看是否卡在上限**：出现 `HIT_MAX` 且 `dist X -> X`（不变）说明被 `maxDistance` 夹住。
- **看是否卡在下限**：出现 `HIT_MIN` 且 `dist X -> X`（不变）说明被 `minDistance` 夹住。
- **确认配置是否生效**：日志里的 `clamp[min=... max=...]` 会直接打印当前生效的数值。

