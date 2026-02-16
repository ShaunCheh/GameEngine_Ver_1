20260216_143821_temp_disable_fly_removeRoll

## Summary

- **临时禁用 Fly 的去-roll（removeRoll）**：用于观察在不“扶正”的情况下，yaw/pitch 组合旋转会如何自然产生/累积 roll。\n
- **涉及两处修改**：\n
  - `FlyCamera`：在 `lookNoRoll(...)` 与 `lookNoRollWorldUp(...)` 里把 `removeRoll(worldUp:)` 暂时注释掉。\n
  - `Nier2BScene`：切换到 Fly 模式时，不再在入口处调用 `flyCamera.removeRoll(...)`。\n

---

## 1) FlyCamera：注释掉 lookNoRoll / lookNoRollWorldUp 末尾的 removeRoll

### Before（每次 mouse-look 后强制去 roll）

```swift
// Path: GameEngine_Ver_1/Runtime/FlyCamera.swift
// Function: lookNoRoll(yawDeltaRadians:pitchDeltaRadians:worldUp:)
// Purpose (before):
// - 先按 yaw/pitch 更新 orientation\n
// - 再 removeRoll(worldUp:)：把姿态投影回“无 roll”子空间
mutating func lookNoRoll(yawDeltaRadians: Float, pitchDeltaRadians: Float, worldUp: SIMD3<Float>) {
    if yawDeltaRadians == 0, pitchDeltaRadians == 0 { return }
    look(yawDeltaRadians: yawDeltaRadians, pitchDeltaRadians: pitchDeltaRadians)
    removeRoll(worldUp: worldUp)
}
```

```swift
// Path: GameEngine_Ver_1/Runtime/FlyCamera.swift
// Function: lookNoRollWorldUp(yawDeltaRadians:pitchDeltaRadians:worldUp:)
// Purpose (before): 同上，结束时 removeRoll(worldUp:)。
mutating func lookNoRollWorldUp(yawDeltaRadians: Float, pitchDeltaRadians: Float, worldUp: SIMD3<Float>) {
    if yawDeltaRadians == 0, pitchDeltaRadians == 0 { return }
    // ... yaw/pitch ...
    removeRoll(worldUp: worldUp)
}
```

### After（TEMP：不再去 roll）

```swift
// Path: GameEngine_Ver_1/Runtime/FlyCamera.swift
// Function: lookNoRoll(yawDeltaRadians:pitchDeltaRadians:worldUp:)
// Purpose (after):
// - TEMP：禁用 removeRoll，让 roll 自然累积，便于观察/调试。
mutating func lookNoRoll(yawDeltaRadians: Float, pitchDeltaRadians: Float, worldUp: SIMD3<Float>) {
    if yawDeltaRadians == 0, pitchDeltaRadians == 0 { return }
    look(yawDeltaRadians: yawDeltaRadians, pitchDeltaRadians: pitchDeltaRadians)
    // removeRoll(worldUp: worldUp) // TEMP: disabled for testing
}
```

```swift
// Path: GameEngine_Ver_1/Runtime/FlyCamera.swift
// Function: lookNoRollWorldUp(yawDeltaRadians:pitchDeltaRadians:worldUp:)
// Purpose (after): TEMP：同样禁用 removeRoll。
mutating func lookNoRollWorldUp(yawDeltaRadians: Float, pitchDeltaRadians: Float, worldUp: SIMD3<Float>) {
    if yawDeltaRadians == 0, pitchDeltaRadians == 0 { return }
    // ... yaw/pitch ...
    // removeRoll(worldUp: worldUp) // TEMP: disabled for testing
}
```

---

## 2) Nier2BScene：切换到 Fly 时不再“入场扶正”

### Before（进入 Fly 模式立刻去 roll）

```swift
// Path: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Function: update(input:viewportRectPxTopLeft:)  (orbit -> fly toggle)
// Purpose (before):
// - 从 orbit 同步 fly 的 eye/orientation\n
// - 进入 fly 立刻 removeRoll：强制无 roll 起步
flyCamera.position = camera.eye
flyCamera.orientation = camera.orientation
flyCamera.removeRoll(worldUp: SIMD3<Float>(0, 0, 1))
```

### After（TEMP：进入 Fly 不扶正）

```swift
// Path: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Function: update(input:viewportRectPxTopLeft:)  (orbit -> fly toggle)
// Purpose (after):
// - TEMP：不在入口处 removeRoll，让 roll 起始状态保持与 orbit 同步一致。
flyCamera.position = camera.eye
flyCamera.orientation = camera.orientation
// flyCamera.removeRoll(worldUp: SIMD3<Float>(0, 0, 1)) // TEMP: disabled for testing
```

