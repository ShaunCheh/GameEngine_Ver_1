---
name: arrowkey_mapping_strategy_projected_xz
overview: Refactor arrow-key object movement into a switchable strategy and change default mapping to ←/→ = camera-right projected to world XZ, ↑/↓ = camera-forward projected to world XZ (forward/back), with robust projection/fallback handling. Optionally add a debug hotkey to toggle strategies at runtime.
todos:
  - id: add-mapping-strategy
    content: Add `ArrowMoveMapping` enum + default `.projectedXZForwardRight` in `Nier2BScene` and (optionally) a debug toggle key with edge detection.
    status: pending
  - id: implement-xz-projection
    content: Implement XZ projection + normalization/fallback helpers for forward/right basis.
    status: pending
  - id: rewrite-arrow-move
    content: "Rewrite arrow movement: ←/→ use projected right, ↑/↓ use projected forward; move `objectPosition` accordingly."
    status: pending
  - id: lint
    content: Run lints for `Nier2BScene.swift`.
    status: pending
  - id: commit-record
    content: Write a new `commit_records/` markdown documenting the change (before/after snippets, paths, function names, comments).
    status: pending
isProject: false
---

# ArrowKeys: switchable mapping + XZ-projected forward/right

## Goal

- Change arrow-key movement (currently in `Nier2BScene` 3.4) so that:
  - `←` = left, `→` = right
  - `↑` = forward, `↓` = backward
  - Forward/right are computed from **camera axes projected onto world XZ plane** (worldUp = `(0,1,0)`).
- First refactor the current mapping into a **switchable strategy**, then make the new mapping the default.

## Current code (baseline)

- Arrow keys currently move the STL object using `camera.right` and `camera.up`:
  - File: `GameEngine_Ver_1/Runtime/Nier2BScene.swift`
  - Block: `// 3.4) Arrow keys...`
- Camera basis is available in world space:
  - File: `GameEngine_Ver_1/Runtime/OrbitCamera.swift`
  - `right/up/forward`

## Plan

### 1) Introduce a mapping strategy enum in `Nier2BScene`

File: `GameEngine_Ver_1/Runtime/Nier2BScene.swift`

- Add:
  - `private enum ArrowMoveMapping { case cameraRightUp, projectedXZForwardRight }`
  - `private var arrowMoveMapping: ArrowMoveMapping = .projectedXZForwardRight` (new default)
- Optional: add a debug toggle key (macOS) with edge detection:
  - Keep `prevPressedKeys` and toggle mapping on a chosen key (e.g. `M` keyCode 46 or `Tab` keyCode 48).

### 2) Implement XZ-plane projection helpers

- Add helper functions (inside `Nier2BScene`):
  - `projectOntoXZ(_ v: SIMD3<Float>) -> SIMD3<Float>` using `worldUp = (0,1,0)`:
    - `vProj = v - worldUp * dot(v, worldUp)`
  - `safeNormalize(_ v, fallback:)`
- Handle degeneracy:
  - If projected forward is near-zero (camera looking straight up/down), derive forward from projected right: `forward = normalize(cross(worldUp, rightProj))`.
  - If projected right is near-zero, derive right from forward: `right = normalize(cross(forwardProj, worldUp))`.

### 3) Rewrite arrow-key movement using the strategy

- Keep key codes: left=123, right=124, down=125, up=126.
- Convert input to `mx` and `my`:
  - `mx = right-left`
  - `my = up-down` (note: up=forward, down=back)
- Choose basis by strategy:
  - `.cameraRightUp`:
    - `basisX = camera.right`
    - `basisY = camera.up`
  - `.projectedXZForwardRight`:
    - `basisY = normalize(projectOntoXZ(camera.forward))` (forward)
    - `basisX = normalize(projectOntoXZ(camera.right))` (right)
    - apply the degeneracy fallbacks above
- Apply movement to STL object:
  - `objectPosition += basisX * (mx * step) + basisY * (my * step)`

### 4) Keep step sizing consistent

- Reuse the existing step logic:
  - `step = arrowKeyMoveStepPerDistance * camera.distance`

### 5) Verification

- macOS:
  - With pitch/roll, `↑/↓` moves along camera view direction projected onto XZ (no Y drift).
  - `←/→` moves along camera right projected onto XZ.
  - Strategy toggle (if added) switches between old and new mapping.
- Run lints on `GameEngine_Ver_1/Runtime/Nier2BScene.swift`.

### 6) Commit record

- Add a `commit_records/YYYYMMDD_HHMMSS_arrowkeys_mapping_strategy_projected_xz.md` with before/after code blocks and notes.

