---
name: arrowkeys_camera_truck_schemeA
overview: Add arrow-key STL object movement using Scheme A (event-driven, uses key repeat) in camera-local axes (same basis as yaw/pitch). Works with current `InputSystem` dirty-driven snapshot + `serial` consume-once guard.
todos:
  - id: add-arrow-move-nier2b
    content: Add arrow-key STL object movement (Scheme A) in `Nier2BScene.update` using `camera.right/up` and translating the object position (`objectPosition`).
    status: completed
  - id: add-arrow-move-cube
    content: Optional: add same arrow-key object movement (Scheme A) in `CubeDemoScene.update` if we also want the cube to be movable; not required for STL-only.
    status: completed
  - id: lint-verify
    content: Run lints on modified files; quick manual sanity check on macOS key repeat behavior.
    status: completed
isProject: false
---

# ArrowKeys: STL-object move in camera axes (SchemeA)

## Goal

- Add arrow key response so:
  - `→` moves the **STL model object** toward camera-right (not world-right, not model-right)
  - `←` moves the object toward camera-left
  - `↑/↓` move the object along the **same camera-local basis** (default: camera-up / camera-down)
- Implementation uses **Scheme A**: movement happens on input snapshot updates driven by key repeat.

## Why Scheme A fits current input sampling

- `InputSystem.current` only updates when an `InputDirty` event is published; it is not committed every frame.
- Both `CubeDemoScene.update(...)` and `Nier2BScene.update(...)` currently early-return when `input.serial` is unchanged.
- macOS arrow keys generate repeated `keyDown` events (repeat) → `InputIngress.onKey(...)` publishes `InputDirty` every time → `serial` increments → Scene `update(...)` runs repeatedly.
  - Files:
    - `GameEngine_Ver_1/Input/InputSystem.swift`
    - `GameEngine_Ver_1/Platforms/macOS/macOSViewController.swift`
    - `GameEngine_Ver_1/Runtime/CubeDemoScene.swift`
    - `GameEngine_Ver_1/Runtime/Nier2BScene.swift`

## Implementation plan

- **Key codes (macOS NSEvent.keyCode)**:
  - left: `123`, right: `124`, down: `125`, up: `126`
- **Where to apply**:
  - Add logic inside the existing `serial` guard block in:
    - `GameEngine_Ver_1/Runtime/Nier2BScene.swift` `update(input:viewportRectPxTopLeft:)`
- **Movement space (same as rotation axes)**:
  - Use `OrbitCamera.right` and `OrbitCamera.up` (camera-local basis in world space) and translate the **STL object's position** (`objectPosition`), not the camera:

```swift
// object translate in camera-local axes (world-space vectors derived from current camera orientation)
let step: Float = /* units per key-repeat tick; scale by camera.distance if desired */
var mx: Float = 0
var my: Float = 0
if input.pressedKeys.contains(123) { mx -= 1 } // left
if input.pressedKeys.contains(124) { mx += 1 } // right
if input.pressedKeys.contains(125) { my -= 1 } // down
if input.pressedKeys.contains(126) { my += 1 } // up
if mx != 0 || my != 0 {
    objectPosition += camera.right * (mx * step) + camera.up * (my * step)
}
```

- **Step sizing** (default choice):
  - Use a small constant step scaled by distance, e.g. `step = 0.03 * camera.distance` (tunable), since Scheme A’s effective speed depends on OS key-repeat rate.
- **Non-goals**:
  - No dt-based continuous motion (Scheme B); no iOS hardware keyboard wiring.

## Verification

- Hold arrow keys on macOS:
  - STL object translates along camera-local right/up even after orbiting/rolling (axes rotate with the camera, but we're moving the object).
  - No changes to existing mouse/touch orbit/pan/zoom/roll.
- Run diagnostics/lints for modified files:
  - `GameEngine_Ver_1/Runtime/Nier2BScene.swift`

## Follow-up option

- If you later want stable “units/sec” regardless of OS repeat rate, we can switch to Scheme B by splitting the `serial` consume-once logic (delta inputs once, pressedKeys every frame) and adding `dt`.

