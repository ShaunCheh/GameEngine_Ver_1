---
name: fly_mode_pointer_capture_center_lock
overview: "Implement Scheme A pointer capture: when in Fly mode on macOS, lock/hide cursor at window center and use existing pointer deltas for look; release capture when leaving Fly or losing focus. Uses PresentationSystem control port for a systematic engine->platform boundary."
todos:
  - id: presentation_pointer_capture_api
    content: Add PointerCaptureMode + requestPointerCapture + control command + enqueue/flush plumbing in PresentationSystem.
    status: pending
  - id: scene_exposes_capture_intent
    content: Expose `wantsPointerLockedToCenter` from Nier2BScene based on cameraMode==fly.
    status: completed
  - id: runtime_drives_capture
    content: EngineRuntime enqueues/flushes pointer capture mode each frame and releases on focus lost.
    status: pending
  - id: macos_backend_capture_impl
    content: Implement macOS pointer capture in MacPresentationControlBackend (warp-to-center, dissociate, hide; restore on free).
    status: pending
  - id: bind_view_to_control_backend
    content: Bind MTKView to MacPresentationControlBackend in MainViewController.viewDidAppear; iOS returns unsupported.
    status: pending
isProject: false
---

# Fly mode pointer capture (lock cursor to center)

## Goal

- In **Fly mode**, keep the macOS cursor **fixed at the window center** so it never drifts out of the window/screen.
- Continue using the current input pipeline (`NSEvent.deltaX/deltaY` → `InputSnapshot.pointerDeltaPx`) for mouse-look.
- Make it **systematic**: implement as a **PresentationSystem control request** (engine → platform effect), not ad-hoc view logic.

## Current input chain (why this is feasible)

- macOS already feeds **relative deltas** via `NSEvent.deltaX/deltaY`:
  - `macOSMTKContentView.ingestPointer` → `InputIngress.onPointerDeltaLogical` → `InputSnapshot.pointerDeltaPx` → `Nier2BScene.updateFly`.
- Fly look consumes **only** `pointerDeltaPx`, so cursor lock can be implemented purely as a platform-side effect.

## Files to change

- Presentation control API:
  - `[GameEngine_Ver_1/Presentation/PresentationCore.swift](GameEngine_Ver_1/Presentation/PresentationCore.swift)`
- Engine runtime wiring:
  - `[GameEngine_Ver_1/Runtime/EngineRuntime.swift](GameEngine_Ver_1/Runtime/EngineRuntime.swift)`
  - `[GameEngine_Ver_1/Runtime/Nier2BScene.swift](GameEngine_Ver_1/Runtime/Nier2BScene.swift)`
- Platform backends:
  - `[GameEngine_Ver_1/Platforms/macOS/MacPresentationBackends.swift](GameEngine_Ver_1/Platforms/macOS/MacPresentationBackends.swift)`
  - `[GameEngine_Ver_1/Platforms/macOS/macOSViewController.swift](GameEngine_Ver_1/Platforms/macOS/macOSViewController.swift)`
  - `[GameEngine_Ver_1/Platforms/iOS/IOSPresentationBackends.swift](GameEngine_Ver_1/Platforms/iOS/IOSPresentationBackends.swift)` (return `.unsupported`)

## Implementation details

- **1) Extend PresentationSystem control port** (`PresentationCore.swift`)
  - Add `enum PointerCaptureMode { case free, lockedCenter }`.
  - Add `requestPointerCapture(_ mode: PointerCaptureMode) -> RequestResult` to `PresentationControlPort`.
  - Add `ControlCommand.setPointerCapture(PointerCaptureMode)` + `enqueuePointerCapture(_:)`.
  - Handle the new command in `flushControlCommands()`.
- **2) Scene exposes desired capture mode** (`Nier2BScene.swift`)
  - Add a small read-only property, e.g. `var wantsPointerLockedToCenter: Bool { cameraMode == .fly }`.
- **3) EngineRuntime drives capture each frame** (`EngineRuntime.swift`)
  - After `demoScene.update(...)`, compute desired mode and call `presentation.enqueuePointerCapture(...)`.
  - Call `presentation.flushControlCommands()` again after enqueuing so the effect applies the same frame.
  - In `onFocusLost()`, enqueue `.free` and flush immediately to ensure the mouse is re-associated and cursor unhidden even if the render loop pauses.
- **4) macOS implementation: hide + dissociate + warp-to-center** (`MacPresentationBackends.swift`)
  - Update `MacPresentationControlBackend`:
    - Store `weak var window`, `weak var view` (bind both).
    - Track current capture state to make calls idempotent (avoid repeated `hide()` / `associate(false)` calls).
    - On `.lockedCenter`:
      - Warp cursor to view center (convert view center → window coords → screen coords).
      - `CGAssociateMouseAndMouseCursorPosition(false)`.
      - `NSCursor.hide()`.
    - On `.free`:
      - `CGAssociateMouseAndMouseCursorPosition(true)`.
      - `NSCursor.unhide()`.
  - Add required imports (`CoreGraphics` + `AppKit`).
- **5) Bind view to control backend** (`macOSViewController.swift`)
  - In `viewDidAppear`, change `controlBackend.bind(...)` to pass both `window` and `mtkView` so the backend can compute center.
- **6) iOS backend** (`IOSPresentationBackends.swift`)
  - Implement the new `requestPointerCapture` method returning `.unsupported`.

## Verification checklist

- Toggle Fly mode (`F`) on macOS:
  - cursor becomes hidden and stays centered;
  - mouse look still works using deltas;
  - leaving Fly mode restores cursor + normal behavior.
- Click outside / window loses focus:
  - cursor is restored and mouse is re-associated.
- No changes to orbit grab-pan behavior.

## Record

- If desired, add a `commit_records/` markdown documenting the new presentation control command and macOS backend behavior.

