---
name: Fix ragdoll skin deformation
overview: Fix local mesh deformation after toggling ragdoll by computing a consistent joint global transform for all joints (driven joints from ragdoll, non-driven joints propagated from parent using rest local transforms).
todos:
  - id: pose-propagate-restlocal
    content: Refactor `RagdollPoseSystem` to compute restGlobal/restLocal, drivenGlobal, and propagate finalGlobal for all joints before building jointMatrices palette.
    status: pending
  - id: validate-r-toggle
    content: Validate in `Nier2BScene` that pressing R no longer causes local tearing on non-driven joints; run lints for modified file.
    status: pending
isProject: false
---

# Fix ragdoll partial-joint skinning deformation

## Problem

When pressing `R` (ragdoll), the mesh is driven by `world.ragdolls.jointMatricesModel[owner]`. Today `RagdollPoseSystem` starts from rest-pose palettes and only overwrites joints that have a `rag.jointToBody` mapping. Joints that are not mapped stay at **rest-pose global**, even if their parents have moved, which breaks hierarchy and causes local stretching/twisting.

Current behavior:

- `GameEngine_Ver_1/Systems/RagdollPoseSystem.swift`: `var jointMatrices = skin.jointMatricesRestPose` then `continue` when `jointToBody[j]` is missing.

## Fix approach

Compute a full, hierarchy-consistent joint global transform for **every** joint each frame:

- **Driven joints**: keep existing mapping logic (ragdoll joint position in MODEL space + rest-rotation baseline + bone-direction alignment).
- **Non-driven joints**: inherit motion from their parent by applying the joint’s **rest local transform** (so they follow parent motion but keep their own rest offsets/rotations).

This keeps partial ragdolls fast (still skipping tiny bones) but removes visual deformation.

## Implementation steps

- Update `GameEngine_Ver_1/Systems/RagdollPoseSystem.swift`:
  - Build `restGlobal[j]` for all joints:
    - `restGlobal[j] = skin.jointMatricesRestPose[j] * inverse(invBind[j])` (same reconstruction already used for `restRot`).
  - Build `restLocal[j]` for all joints:
    - if `p = skel.jointParents[j] >= 0`: `restLocal[j] = inverse(restGlobal[p]) * restGlobal[j]`
    - else: `restLocal[j] = restGlobal[j]`
  - Build `drivenGlobal[j]?` for joints that exist in `rag.jointToBody`:
    - preserve existing `jointWorldPose(...)`, `jointPosModel`, and `alignedRotationModel(...)` logic
    - `drivenGlobal[j] = T(jointPosModel) * R(rot)`
  - Build `finalGlobal[j]` by traversing the joint forest from roots (using `skel.jointParents`):
    - root: `finalGlobal = drivenGlobal ?? restGlobal`
    - child:
      - if `drivenGlobal[child]` exists: `local = inverse(finalGlobal[parent]) * drivenGlobal[child]` (preserves the driven *global* exactly)
      - else: `local = restLocal[child]`
      - `finalGlobal[child] = finalGlobal[parent] * local`
  - Write palette:
    - `jointMatrices[j] = finalGlobal[j] * invBind[j]`
    - `world.ragdolls.jointMatricesModel[owner] = jointMatrices`

## Validation

- In `Nier2BScene`, press `R` to enter ragdoll.
- Compare before/after:
  - skirt/hair/aux bones (often skipped by `minBoneLength`) should no longer “tear” or stay behind when parents move.
- Run Swift lints for `RagdollPoseSystem.swift` after edit.

## Follow-up (only if still visibly twisted)

If there is remaining local twist (roll) artifact on some limbs, add an optional second-axis constraint for rotation mapping (twist preservation), but only after verifying the hierarchy propagation fix removes the main deformation.