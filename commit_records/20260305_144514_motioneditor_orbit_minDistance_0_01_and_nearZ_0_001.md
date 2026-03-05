# 20260305_144514_motioneditor_orbit_minDistance_0_01_and_nearZ_0_001

## 目的

MotionEditor 的 orbit 相机在贴近观察（缩放到很近）时，原先的最近距离限制过大；同时 near clipping plane 没有同步缩小会导致近距离观察时被近裁剪面切掉。

本次修改：

- 将 **最小缩放/最近距离**从 `0.2` 调整为 `0.01`
- 将 **nearZ** 从 `0.02` 同步调整为 `0.001`

---

## 修改点（前/后对照）

### 1) Orbit 最小距离（minDistance）

#### Before

```swift
// Path: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Type: MotionEditorPhase1Runtime
// Purpose: orbit 相机配置（缩放最小距离）
private let orbitConfig: OrbitCameraControllerConfig = .init(minDistance: 0.2)
```

#### After

```swift
// Path: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Type: MotionEditorPhase1Runtime
// Purpose: orbit 相机配置（缩放最小距离）— 支持更近距离观察
private let orbitConfig: OrbitCameraControllerConfig = .init(minDistance: 0.01)
```

---

### 2) 透视镜头近裁剪面（nearZ）

#### Before

```swift
// Path: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Type: MotionEditorPhase1Runtime
// Purpose: 透视镜头参数（nearZ/farZ）
private var lens: PerspectiveLens = .init(nearZ: 0.02, farZ: 100.0)
```

#### After

```swift
// Path: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Type: MotionEditorPhase1Runtime
// Purpose: 透视镜头参数（nearZ/farZ）— minDistance 下降后同步下调 nearZ，避免近裁剪
private var lens: PerspectiveLens = .init(nearZ: 0.001, farZ: 100.0)
```

---

## 行为变化（验收要点）

1. 在 MotionEditor 中，使用滚轮/触控板 magnify/捏合缩放时，orbit 相机能缩放到更近（`distance >= 0.01`）。
2. 贴近观察时，模型不应被 near plane 明显切掉（nearZ 同步降低为 `0.001`）。

