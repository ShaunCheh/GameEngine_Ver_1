---
name: zup_world_coordinate_migration
overview: Migrate engine to a consistent right-handed Z-up world coordinate system (X right, -Y forward) without mirrored camera behavior by updating view/projection conventions and all dependent camera/input math.
todos:
  - id: add-world-axes
    content: Add `WorldAxes` constants (+Z up, -Y forward) and use them where we mean world axes.
    status: pending
  - id: update-lookat-and-projection
    content: Update `SimdMath.lookAtRH` + `SimdMath.perspectiveRH_ZO` (and `PerspectiveLens` comments) to the new Z-forward view convention (no mirroring when facing -Y).
    status: pending
  - id: update-cameras
    content: Update `OrbitCamera` and `FlyCamera` basis/eye math to match the new view convention; update `FlyCamera.removeRoll` reconstruction cross-order/columns.
    status: pending
  - id: fix-grab-pan-rays
    content: Update grab-pan ray directions in `CubeDemoScene` and `Nier2BScene` from z=-1 to z=+1 and re-validate intersection sign logic.
    status: pending
  - id: fix-world-plane-projections
    content: Fix projected-XY right-vector cross order and cached forward defaults (e.g., arrow key mapping) for the new world axes.
    status: pending
  - id: verify-culling
    content: Verify triangle winding/culling after the change; adjust `Renderer.drawFrame` frontFacing/cullMode if needed.
    status: pending
isProject: false
---

# Z-up (RH) World Coordinate Migration

## Goal

- Make the engine’s **canonical world basis**:
  - **Right-handed**
  - **+Z up**
  - **+X right**
  - **-Y forward** (so +Y is back)
- Ensure that when the camera faces **world forward (-Y)** with **up=+Z**, **screen-right corresponds to world +X** (no mirroring).

## Key design choice (confirmed)

- We will do the “full” migration: update **view/projection conventions** so the camera can face world forward (-Y) with correct +X right / +Z up.
  - This implies updating `lookAt` cross-order and the perspective matrix, plus updating any code that assumes “view forward = -Z”.

## Files to change

- Math:
  - `[GameEngine_Ver_1/SimdMath.swift](GameEngine_Ver_1/SimdMath.swift)`
  - `[GameEngine_Ver_1/Camera/PerspectiveLens.swift](GameEngine_Ver_1/Camera/PerspectiveLens.swift)`
- Cameras:
  - `[GameEngine_Ver_1/Runtime/OrbitCamera.swift](GameEngine_Ver_1/Runtime/OrbitCamera.swift)`
  - `[GameEngine_Ver_1/Runtime/FlyCamera.swift](GameEngine_Ver_1/Runtime/FlyCamera.swift)`
- Scene code that assumes view-ray `z = -1`:
  - `[GameEngine_Ver_1/Runtime/CubeDemoScene.swift](GameEngine_Ver_1/Runtime/CubeDemoScene.swift)`
  - `[GameEngine_Ver_1/Runtime/Nier2BScene.swift](GameEngine_Ver_1/Runtime/Nier2BScene.swift)`
- Rendering state to verify after the change:
  - `[GameEngine_Ver_1/Rendering/Renderer.swift](GameEngine_Ver_1/Rendering/Renderer.swift)`

## Implementation outline

- **World axes constants**
  - Add a small central definition (new file) like `WorldAxes`:
    - `right = (1,0,0)`, `up = (0,0,1)`, `forward = (0,-1,0)`, `back = (0,1,0)`.
  - Replace ad-hoc `SIMD3<Float>(0,1,0)` / `SIMD3<Float>(0,0,1)` in “world up/forward” contexts.
- **Update view convention (critical)**
  - Update `simd_float4x4.lookAtRH(...)` to a Z-forward RH lookAt:
    - Use `right = normalize(cross(up, f))` (not `cross(f, up)`)
    - Use basis `(right, upOrtho, f)` (no `-f`)
    - Translation becomes `(-dot(right,eye), -dot(upOrtho,eye), -dot(f,eye))`.
  - Update `simd_float4x4.perspectiveRH_ZO(...)` so **objects in front have +Z in view space**:
    - Use `w_clip = +z_view` (col2.w = `+1`) and map `near -> 0`, `far -> 1`.
  - Update comments in `SimdMath.swift` and `PerspectiveLens.swift` to reflect new view-space semantics.
- **Update camera basis code to match the new view convention**
  - `OrbitCamera` / `FlyCamera`:
    - Update `forward` definition if needed to stay consistent with the new `lookAt` (so camera.forward matches “in front = +Z in view”).
    - Update `OrbitCamera.eye` computation so that `distance` moves the eye along **camera back direction** consistently.
  - `FlyCamera.removeRoll(worldUp:)`:
    - Change basis reconstruction to match new handedness order:
      - `rightNoRoll = normalize(cross(upNoRoll, f))`
      - `upOrtho = cross(f, rightNoRoll)`
      - Build orientation from columns `(rightNoRoll, upOrtho, f)`.
- **Fix grab-pan ray math for the new view forward**
  - In both scenes’ `rayDirVS(fromPx:)`, change the “forward” ray from `z = -1` to `z = +1`.
  - Keep the plane-intersection math but re-validate sign assumptions (`t > 0` should remain true when target is in front).
- **Fix any “right from forward/up” cross-order in world-plane projections**
  - Example: `Nier2BScene` arrow-move projected-XY mapping currently uses `cross(forwardXY, planeNormal)`; with Z-up and -Y forward this should become `cross(planeNormal, forwardXY)` to keep +X as “right”.
  - Update `cachedMoveForwardXY` default to world forward on XY plane: `(0,-1,0)`.
- **Renderer validation (winding/culling)**
  - After changing view/projection, verify whether the scene becomes inside-out.
  - If needed, adjust `Renderer.drawFrame`:
    - `enc.setFrontFacing(.counterClockwise/.clockwise)`
    - `enc.setCullMode(.back/.front/.none)`

## Test/verification checklist

- Cube + STL render correctly (not mirrored, not inside-out).
- Grid remains on **world XY** (z=0), and +Z is “up”.
- Fly mode:
  - yaw axis behaves as **worldZ**;
  - mouse-look does not introduce roll;
  - W moves toward the direction the camera faces (and at default it faces world -Y).
- Orbit mode:
  - drag rotation remains stable;
  - grab-pan still tracks cursor correctly.
- `CamDbg` yaw/pitch/roll remain finite; near “looking straight up/down” yaw is expected to be ill-defined.

