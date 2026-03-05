# 20260305_132947_motioneditor_orbit_minDistance_and_nearZ_tuning

## 背景 / 问题

在 MotionEditor 中缩放相机时，缩小到一定程度后无法继续缩小。

根因是 Orbit 相机缩放在 `OrbitCameraControllerSystem.step` 中对 `rig.distance` 做了 clamp：

- `rig.distance = max(config.minDistance, min(config.maxDistance, rig.distance))`
- 默认 `minDistance = 1.2`，因此距离到达 1.2 后继续缩放会被截断，表现为“缩不动”。

同时，当允许更近距离时，需要同步调小 `PerspectiveLens.nearZ`，否则会出现 near plane 把模型切掉（近距离看起来像黑块/碎片）。

---

## 修改目标

- 将 MotionEditor 的 orbit 相机最小距离调整为 **0.2**
- 同步将透视相机近裁剪面 `nearZ` 调小到 **0.02**

---

## 修改点

### Before → After：`MotionEditorPhase1Runtime` 相机配置

#### Before

```swift
// Path: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Purpose: MotionEditor 默认相机配置（minDistance=1.2, nearZ=0.1）
private var orbitRig: OrbitCameraRig
private var orbitInputState: OrbitCameraInputState = .init()
private var lens: PerspectiveLens = .init()
private let orbitConfig: OrbitCameraControllerConfig = .init()
```

#### After

```swift
// Path: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Purpose:
// - 允许更近的 orbit 缩放（minDistance=0.2）
// - 同步调小 nearZ，避免近距离裁剪导致“黑块/碎片”
private var orbitRig: OrbitCameraRig
private var orbitInputState: OrbitCameraInputState = .init()
private var lens: PerspectiveLens = .init(nearZ: 0.02, farZ: 100.0)
private let orbitConfig: OrbitCameraControllerConfig = .init(minDistance: 0.2)
```

---

## 验收方式

在 MotionEditor 中进行缩放操作（触控 pinch / trackpad magnify）：

- 能继续缩小到 **distance≈0.2** 附近
- 近距离观察时，模型不再被 near plane 明显切掉（相比 nearZ=0.1 更稳定）

