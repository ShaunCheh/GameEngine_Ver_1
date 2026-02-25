20260225_182730_ios_third_person_touch_look_vertical_invert_fix

## 时间戳（来自系统 `date` 命令）

```bash
# File: commit_records/20260225_182730_ios_third_person_touch_look_vertical_invert_fix.md
# Command: date +%Y%m%d_%H%M%S
20260225_182730
```

## 问题

- iOS 上 Third Person 模式中，右侧 Look 区域拖动时，**手指上下移动与相机上下移动的对应关系反了**。

## 根因（输入符号约定不匹配）

- `InputSnapshot.TouchPoint.positionPx` 与 UI 坐标系一致：**左上为原点，y 向下为正**。
- `Nier2BScene.updateThirdPerson(...)` 直接把 `input.pointerDeltaPx.y` 传给 `ThirdPersonCameraRig.applyMouseLook(dxPx:dyPx:)`。
- 但 `VirtualControlsSystem` 在合成 Look 的 `syntheticPointerDeltaPx.y` 时，使用了 `dy = (p.y - lookLastPosPx.y)`，导致 iOS 触摸的“上/下拖动”与第三人称相机的预期 UX 相反。

---

## 修改前 / 修改后（关键代码）

### `VirtualControlsSystem.step(...)`：反转 Look 的纵向 `dy` 合成（仅影响 iOS 自绘虚拟按键 Look 区域）

#### 修改前

```swift
// File: GameEngine_Ver_1/Runtime/VirtualControlsSystem.swift
// Type: VirtualControlsSystem
// Function: step(input:display:windowSizePx:fontAtlas:)
// 功能（修改前）：Look 区域拖动时，dy 使用 (currY - prevY)，导致上下方向与预期相反。
} else if t.id == lookTouchId {
    let dx = (p.x - lookLastPosPx.x) * config.lookSensitivity
    let dy = (p.y - lookLastPosPx.y) * config.lookSensitivity
    out.syntheticPointerDeltaPx.x += dx
    out.syntheticPointerDeltaPx.y += dy
    lookLastPosPx = p
    out.consumedTouchIds.insert(t.id)
}
```

#### 修改后

```swift
// File: GameEngine_Ver_1/Runtime/VirtualControlsSystem.swift
// Type: VirtualControlsSystem
// Function: step(input:display:windowSizePx:fontAtlas:)
// 功能（修改后）：Look 区域拖动时，dy 改为 (prevY - currY)，反转纵向映射，修正手指上下与相机上下的对应关系。
} else if t.id == lookTouchId {
    let dx = (p.x - lookLastPosPx.x) * config.lookSensitivity
    // Touch UX: invert vertical look so "finger up/down" matches expected camera up/down on iOS.
    let dy = (lookLastPosPx.y - p.y) * config.lookSensitivity
    out.syntheticPointerDeltaPx.x += dx
    out.syntheticPointerDeltaPx.y += dy
    lookLastPosPx = p
    out.consumedTouchIds.insert(t.id)
}
```

