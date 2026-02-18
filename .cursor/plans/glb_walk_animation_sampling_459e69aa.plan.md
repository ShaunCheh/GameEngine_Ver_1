---
name: glb_walk_animation_sampling
overview: "Implement Scheme A: drive walking animation from GLB animations by sampling joint TRS each frame and emitting `jointMatricesModel` for GPU skinning, using in-place locomotion (root motion removed) while world movement stays driven by the character controller/collision."
todos:
  - id: add-gltf-animation-loader
    content: Create `GltfAnimationLoader` to list and sample glTF animations (TRS, LINEAR/STEP).
    status: pending
  - id: add-animation-store
    content: Add `AnimationStore` + `LocomotionAnimatorComponent` to World for per-entity anim state.
    status: pending
  - id: locomotion-animation-system
    content: Implement `LocomotionAnimationSystem` that samples walk clip and writes `jointMatricesModel` (in-place).
    status: pending
  - id: nier2b-integration
    content: Wire animator into `Nier2BScene` (DEBUG list clips, auto-select walk, drive by speedXY; respect ragdoll).
    status: pending
  - id: perf-polish
    content: Add caching to avoid per-frame allocations of joint arrays/palettes if needed.
    status: pending
isProject: false
---

## Goal

- When the character moves (based on controller velocity), the skinned GLB mesh plays a walk clip.
- When the character stops, skinning returns to `.restPose` (or an idle clip if present).
- Do **not** use root motion for world translation; keep world movement driven by the existing sphere/COL character controller.

## Existing pipeline to reuse

- Renderer already prioritizes explicit palettes:
  - If `RenderItem.jointMatricesModel` is present, it is used for GPU skinning; otherwise `.restPose` uses cached rest palette.
  - Source: `RenderGatherSystem` currently passes `world.ragdolls.jointMatricesModel[id]` into `RenderItem.jointMatricesModel`.
    - Files:
      - `GameEngine_Ver_1/Systems/RenderGatherSystem.swift`
      - `GameEngine_Ver_1/Rendering/Renderer.swift`

## Implementation approach

### 1) Add a minimal glTF animation loader (DEBUG list + runtime sampling)

- Add `GameEngine_Ver_1/Gltf/GltfAnimationLoader.swift`.
- Responsibilities:
  - Decode `animations[]`, `samplers[]`, `channels[]` from GLB JSON.
  - Read time inputs (SCALAR float) + output values (VEC3 for translation/scale, VEC4 for rotation) from accessors.
  - Support interpolation:
    - Implement `LINEAR` (and `STEP` as a simple fallback).
    - Treat `CUBICSPLINE` as unsupported for now (log in DEBUG, fall back to linear/step).
  - Build a compact clip representation:
    - `clipDurationSec`
    - Per targeted node: curves for T/R/S.
  - Provide:
    - `listAnimations(resourceName:)` for DEBUG printing (index/name/duration).
    - `samplePose(resourceName:clipIndex:tSec:) -> (nodeLocalTRSOverrides)`.

### 2) Add a locomotion animator component + store

- Add `GameEngine_Ver_1/World/AnimationStore.swift`.
- Define:
  - `LocomotionAnimatorComponent`:
    - `glbResourceName: String` (e.g. "fbx-nier")
    - `walkClipIndex: Int?` (selected automatically)
    - `idleClipIndex: Int?` (optional)
    - `t: Float` (time accumulator)
    - thresholds: `moveSpeedStart`, `moveSpeedStop` (hysteresis)
    - `enabled: Bool`
    - `inPlace: Bool = true` (enforce XY root motion removal)
  - `AnimationStore` in `World` with `[EntityId: LocomotionAnimatorComponent]`.

### 3) Implement `LocomotionAnimationSystem`

- Add `GameEngine_Ver_1/Systems/LocomotionAnimationSystem.swift`.
- Step function:
  - Inputs: `world`, `entity`, `dt`, `speedXY` (from controller/collider).
  - If ragdoll active for this entity, do nothing (ragdoll owns palette).
  - Choose state:
    - `walk` when `speedXY` above threshold; otherwise `idle/rest`.
  - Accumulate time and sample clip.
  - Build joint-space pose:
    - Use `GltfSkinningLoader` (`inverseBindMatrices`, `jointMatricesRestPose`) and `GltfSkeletonLoader` (`jointParents`, plus `skins[0].joints` order).
    - Reconstruct `restGlobal` and `restLocal` exactly like `RagdollPoseSystem` does.
    - Apply sampled local TRS overrides to the corresponding joints (map animation nodeIndex -> jointIndex via `skins[0].joints`).
    - For in-place:
      - For each root joint (parent=-1), set local translation XY to rest (or 0) while keeping Z (optional).
    - Propagate globals and generate palette:
      - `jointMatrix[j] = jointGlobalModel[j] * inverseBind[j]`.
  - Write palette to `world.ragdolls.jointMatricesModel[entity]` (reuse existing plumbing).
  - When not walking (and no idle clip), clear the override by setting `world.ragdolls.jointMatricesModel[entity] = nil` so `.restPose` is used.

### 4) Integrate into `Nier2BScene`

- In `init()`:
  - Attach `LocomotionAnimatorComponent` to `characterEntity`.
  - In DEBUG, call `GltfAnimationLoader.listAnimations("fbx-nier")` so clip indices/names are visible.
  - Auto-select clip index:
    - First animation whose name contains "walk" (case-insensitive), else index 0.
    - If an animation name contains "idle" set that as idle (optional).
- In `updateThirdPerson` fixed-step:
  - You already compute a mode-independent `velocityAfter`.
  - Compute `speedXY = length(SIMD2(velocityAfter.x, velocityAfter.y))` and pass it to `LocomotionAnimationSystem`.
- Ensure ragdoll toggles keep precedence:
  - When entering ragdoll, locomotion should stop writing palettes.
  - When exiting ragdoll, locomotion can resume; if not moving, palette remains nil (rest pose).

## Debugging/validation

- Console output (DEBUG): animation list printed once at startup.
- Visual: when holding WASD, the character should play walk; releasing keys returns to rest pose (or idle if provided).
- Confirm no sliding:
  - World translation remains controlled by physics; root motion XY from animation is suppressed.

## Notes / limitations (initial version)

- Only supports TRS node animations; ignores morph targets and materials.
- Only supports LINEAR/STEP interpolation; CUBICSPLINE is skipped/logged.
- Animation sampling runs on CPU and allocates palettes; we will cache arrays to reduce per-frame allocations if needed.

