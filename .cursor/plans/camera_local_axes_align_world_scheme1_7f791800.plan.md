---
name: camera_local_axes_align_world_scheme1
overview: Align `OrbitCamera`/`FlyCamera` local coordinate axes with the current world basis (X right, Y depth, Z up) while keeping render view-space convention (RH, forward = -Z) unchanged.
todos:
  - id: orbitcamera_local_axes
    content: Update OrbitCamera local axes to X/Y/Z = right/forward/up; change eye formula; set default orientation identity; update docs.
    status: pending
  - id: flycamera_local_axes
    content: Update FlyCamera local axes to X/Y/Z = right/forward/up; update removeRoll to rebuild columns (right, forward, up); set default orientation identity.
    status: pending
  - id: verify_no_leftover_axis_assumptions
    content: Grep for remaining old local-axis assumptions and confirm no other files need updates.
    status: pending
  - id: sanity_run_and_lints
    content: Run lints on edited files and do a quick manual run to validate orbit/fly behaviors.
    status: pending
isProject: false
---

# Camera local axes align to world (Scheme 1)

## Goal

- Keep the current **world basis**:
  - **RH**
  - **+Z up**
  - **+X right**
  - **-Y points to camera** (so **+Y is into scene**)
- Change **camera local axes** to match world semantics (camera is a world entity):
  - local **+X right**, local **+Y forward(depth)**, local **+Z up**
- Keep **render/view-space** convention unchanged (RH, objects in front have **view z < 0**), so shaders/projection/grab-pan math stays standard.

## Files to change

- `[GameEngine_Ver_1/Runtime/OrbitCamera.swift](GameEngine_Ver_1/Runtime/OrbitCamera.swift)`
- `[GameEngine_Ver_1/Runtime/FlyCamera.swift](GameEngine_Ver_1/Runtime/FlyCamera.swift)`
- Verify call-sites only (expected no code edits):
  - `[GameEngine_Ver_1/Runtime/Nier2BScene.swift](GameEngine_Ver_1/Runtime/Nier2BScene.swift)`
  - `[GameEngine_Ver_1/Runtime/CubeDemoScene.swift](GameEngine_Ver_1/Runtime/CubeDemoScene.swift)`

## Implementation steps

- **OrbitCamera local basis update** (`OrbitCamera.swift`)
  - Replace basis getters:
    - `up`: from `act((0,1,0))` → `act((0,0,1))`
    - `forward`: from `act((0,0,-1))` → `act((0,1,0))`
    - `right` stays `act((1,0,0))`
  - Update derived `eye`:
    - from `target + orientation.act((0,0,distance))` → `target - forward * distance`
  - Set default orientation to **identity** (since local axes now equal world axes at rest).
  - Update doc comments to reflect new local axes.
- **FlyCamera local basis update + removeRoll rebuild** (`FlyCamera.swift`)
  - Replace basis getters:
    - `up`: `act((0,0,1))`
    - `forward`: `act((0,1,0))`
  - Keep view matrix creation as `lookAtRH(eye, eye+forward, up)`.
  - Update `removeRoll(worldUp:)`:
    - Keep preserving `f = normalize(forward)`.
    - Build RH basis with forward/up:
      - `right = normalize(cross(f, upNoRoll))`
      - `upOrtho = cross(right, f)`
    - Rebuild `orientation` from columns **(right, forward, up)** because local axes are now X/Y/Z.
  - Change default orientation to **identity**; keep default position on world -Y side `(0,-3,0)`.
- **Repo-wide verification**
  - Search for any remaining hard-coded camera-local axis constants (`act((0,1,0))`, `act((0,0,-1))`, `act((0,0,distance))`) and ensure they are only in the updated camera files.

## Verification checklist

- Default orbit camera:
  - `eye` starts on world **-Y** side.
  - Axis debug: +X right, +Z up.
- Orbit rotation/pan/roll still behave as before.
- Fly mode:
  - WASD continues to move along camera forward/right.
  - Mouse look still feels correct (signs unchanged; adjust if needed after a quick run).
- No lints in edited files.

## Optional follow-up

- Add a small `WorldAxes` constants file to avoid repeating `(1,0,0)/(0,1,0)/(0,0,1)` across code; do after the core change is stable.

