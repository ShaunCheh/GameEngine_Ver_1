---
name: flycamera_6dof_translation
overview: "Switch fly camera movement to true 6DoF translation: WASD moves along camera forward/right (including vertical component), E/Q moves along world up/down. Remove the XZ-projection (planar) movement from fly mode."
todos:
  - id: rewrite-fly-wasd-6dof
    content: Update `Nier2BScene.updateFly` to use `flyCamera.forward/right` (no XZ projection) for WASD, keep worldUp for E/Q.
    status: pending
  - id: remove-planar-cache
    content: Remove `flyMoveForwardXZCached` and related projection code/comments from fly movement.
    status: pending
  - id: lint-verify
    content: Run lints on `Nier2BScene.swift` and do quick manual behavior sanity checks.
    status: pending
  - id: write-commit-record
    content: Write a `commit_records/` markdown record for switching fly movement to 6DoF.
    status: pending
isProject: false
---

# FlyCamera: switch movement to 6DoF

## Goal

- In **fly mode** (`Nier2BScene.cameraMode == .fly`), change movement to **6DoF translation**:
  - `W/S`: move along **camera forward/back** (world vector from `flyCamera.forward`)
  - `A/D`: move along **camera left/right** (world vector from `flyCamera.right`)
  - `E/Q`: move up/down along **worldUp = (0,1,0)**
- Remove the current “planar XZ projection” movement so looking up/down affects W/S direction as expected in 6DoF.

## Current code to change

- File: `GameEngine_Ver_1/Runtime/Nier2BScene.swift`
- Function: `updateFly(input:dt:)`
- Current behavior projects `flyCamera.forward` onto XZ and caches `flyMoveForwardXZCached`.

## Implementation steps

1. **Rewrite WASD movement basis** in `updateFly`:
  - Replace `forwardXZ/rightXZ` with:
    - `let forward = simd_normalize(flyCamera.forward)`
    - `let right = simd_normalize(flyCamera.right)`
  - Keep `worldUp = (0,1,0)` for E/Q.
  - Apply:
    - `W += forward`, `S -= forward`, `D += right`, `A -= right`, `E += worldUp`, `Q -= worldUp`
  - Normalize the combined `move` to avoid diagonal speedup, then:
    - `flyCamera.position += move * (flyMoveSpeedUnitsPerSec * dt)`
2. **Remove planar-only state**:
  - Delete `flyMoveForwardXZCached` property from `Nier2BScene` (and the projection code block in `updateFly`).
  - Update comments in `updateFly` to describe 6DoF translation.
3. **Sanity checks**
  - Lint `Nier2BScene.swift`.
  - Quick manual behavior check:
    - Look up ~90° then hold `W`: position.y increases.
    - Look up ~90° then hold `S`: position.y decreases.
    - `E/Q` always change Y regardless of look direction.
4. **Commit record**
  - Add a new `commit_records/YYYYMMDD_HHMMSS_flycamera_6dof_movement.md` documenting before/after snippets (focus on `updateFly`).

