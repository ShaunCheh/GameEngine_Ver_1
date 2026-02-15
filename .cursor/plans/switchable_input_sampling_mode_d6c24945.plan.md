---
name: switchable_input_sampling_mode
overview: Make `InputSystem` switchable between event-driven (current dirty-driven drain) and frame-sampled (commit once per render frame). Wire `EngineRuntime` to call a per-frame commit in frame-sampled mode, enabling state-driven inputs (held keys) without relying on OS key repeat.
todos:
  - id: inputsystem-mode
    content: Implement `InputSamplingMode`, `commitFrame()`, and mode-conditional draining in `GameEngine_Ver_1/Input/InputSystem.swift`.
    status: pending
  - id: runtime-wire
    content: Add init parameter + call `input.commitFrame()` in `GameEngine_Ver_1/Runtime/EngineRuntime.swift`.
    status: pending
  - id: verify
    content: Lint + quick manual sanity check (eventDriven unchanged; frameSampled advances serial per frame).
    status: pending
isProject: false
---

# Switchable input sampling (eventDriven vs frameSampled)

## Goal

- Allow switching between:
  - **eventDriven**: current behavior — `InputDirty` triggers a snapshot drain/update.
  - **frameSampled**: snapshot is **committed once per render frame**, regardless of new events.
- Keep existing input ingress + store accumulation logic unchanged.

## Current baseline (what we’re changing)

- `InputIngress` publishes `InputSystem.InputDirty()` on every input event.
- `InputSystem` subscribes to `InputDirty` and immediately drains the store, increments `serial`, updates `current`.
- `EngineRuntime.tickRenderFrame()` drains the event bus and then reads `input.current`.

Key code:

- `GameEngine_Ver_1/Input/InputSystem.swift`: `events.subscribe(InputDirty.self) { drainSnapshot(); serial++ }`
- `GameEngine_Ver_1/Runtime/EngineRuntime.swift`: `events.drain(); demoScene.update(input: input.current, ...)`

## Approach (recommended)

- Add `InputSamplingMode` to `InputSystem` and make snapshot draining a reusable internal function.
- In **eventDriven** mode: keep draining in the `InputDirty` handler (same as today).
- In **frameSampled** mode: the `InputDirty` handler **does not drain**; instead, `EngineRuntime` calls `input.commitFrame()` once per render frame, and that call drains/increments `serial`.

```mermaid
flowchart LR
  PlatformEvents-->InputIngress
  InputIngress-->Store[InputAccumulatorStore]
  InputIngress-->EventBus
  EventBus-->InputDirty
  InputDirty-->InputSystem
  EngineRuntime-->EventBusDrain
  EngineRuntime-->CommitFrame

  InputSystem-->|eventDriven: drain on InputDirty|DrainEvent[drainSnapshot]
  CommitFrame-->|frameSampled: drain once per frame|DrainFrame[drainSnapshot]
  DrainEvent-->Current[InputSystem.current]
  DrainFrame-->Current
```



## Planned changes

### 1) `InputSystem`: add mode + per-frame commit

File: `GameEngine_Ver_1/Input/InputSystem.swift`

- Add:
  - `enum InputSamplingMode { case eventDriven, frameSampled }`
  - stored `samplingMode` + `setSamplingMode(_:)`
  - `func commitFrame()`:
    - **no-op** in `eventDriven`
    - drains store + increments `serial` + updates `current` in `frameSampled`
- Refactor snapshot creation into one shared helper (`commitSnapshot()`), used by both code paths.
- Modify `InputDirty` subscription:
  - `eventDriven`: call `commitSnapshot()` (preserves current behavior)
  - `frameSampled`: do not drain (so we don’t double-drain per frame)

### 2) `EngineRuntime`: wire per-frame commit

File: `GameEngine_Ver_1/Runtime/EngineRuntime.swift`

- Add optional init parameter `inputSamplingMode: InputSystem.InputSamplingMode = .eventDriven` and pass it into `InputSystem`.
- In `tickRenderFrame()`:
  - keep `events.drain()`
  - call `input.commitFrame()` before `demoScene.update(...)` (safe in eventDriven since it’s a no-op)

### 3) Switching surface

- Expose switching via API (no UI required):
  - `runtime.input.setSamplingMode(.frameSampled)` or `.eventDriven`
- Optional (not required): add a small `EngineRuntime.setInputSamplingMode(...)` wrapper if you prefer not to touch `runtime.input` from outside.

## Notes / expected behavior

- In `frameSampled`, `serial` will increment every render frame. Scenes that guard on `serial` will therefore run `update(...)` every frame (good for state-driven input like held keys).
- In `eventDriven`, behavior remains unchanged.
- Existing arrow-key movement (currently per-snapshot tick) will feel different if you flip to `frameSampled` (it becomes per-frame). If you want stable units/sec later, we can introduce `dt` and switch that movement to dt-based.

## Verification

- Ensure no missed deltas in `eventDriven` (mouse drag/orbit/pan/zoom/roll still correct).
- Switch to `frameSampled` and confirm:
  - `serial` changes each frame
  - held-key state can be consumed every frame without relying on key repeat
- Run lints for modified files.

