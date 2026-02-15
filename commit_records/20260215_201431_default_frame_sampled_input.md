20260215_201431_default_frame_sampled_input

## Summary

- **默认输入采样模式切到帧采样**：将 `InputSystem` 与 `EngineRuntime` 的默认 `samplingMode/inputSamplingMode` 从 `.eventDriven` 改为 `.frameSampled`。
- **效果**：不额外传参的情况下，`EngineRuntime.tickRenderFrame()` 每帧都会 `commitFrame()` 生效，从而 **`InputSnapshot.serial` 每帧递增**，Scene 的 `serial guard` 每帧都会通过（更适合持续按键/摇杆等 state 输入）。

## 1) InputSystem：默认 samplingMode 改为 frameSampled

### Before（默认 eventDriven）

```swift
// Path: GameEngine_Ver_1/Input/InputSystem.swift
// Function: init(store:events:samplingMode:)
// Purpose (before): 默认使用 eventDriven（InputDirty 到来即 commitSnapshot）。
init(store: InputAccumulatorStore, events: EventBus, samplingMode: InputSamplingMode = .eventDriven) {
    self.store = store
    self.samplingMode = samplingMode
    // ...
}
```

### After（默认 frameSampled）

```swift
// Path: GameEngine_Ver_1/Input/InputSystem.swift
// Function: init(store:events:samplingMode:)
// Purpose (after):
// - 默认使用 frameSampled：InputDirty 仅用于“有新输入”信号，实际 drain 由 commitFrame() 在帧边界统一执行。
init(store: InputAccumulatorStore, events: EventBus, samplingMode: InputSamplingMode = .frameSampled) {
    self.store = store
    self.samplingMode = samplingMode
    // ...
}
```

## 2) EngineRuntime：默认 inputSamplingMode 改为 frameSampled

### Before（默认 eventDriven）

```swift
// Path: GameEngine_Ver_1/Runtime/EngineRuntime.swift
// Function: init(mtkView:viewportPolicy:inputSamplingMode:makePresentationFeed:makePresentationControl:)
// Purpose (before): EngineRuntime 默认使用事件驱动输入采样。
init(
    mtkView: MTKView,
    viewportPolicy: ViewportSystem.ViewportPolicy,
    inputSamplingMode: InputSystem.InputSamplingMode = .eventDriven,
    makePresentationFeed: PresentationFeedFactory,
    makePresentationControl: PresentationControlFactory
) {
    // ...
}
```

### After（默认 frameSampled）

```swift
// Path: GameEngine_Ver_1/Runtime/EngineRuntime.swift
// Function: init(mtkView:viewportPolicy:inputSamplingMode:makePresentationFeed:makePresentationControl:)
// Purpose (after):
// - EngineRuntime 默认使用帧采样输入模式。
// - 配合 tickRenderFrame() 里的 input.commitFrame()，每帧都会产生新的 serial。
init(
    mtkView: MTKView,
    viewportPolicy: ViewportSystem.ViewportPolicy,
    inputSamplingMode: InputSystem.InputSamplingMode = .frameSampled,
    makePresentationFeed: PresentationFeedFactory,
    makePresentationControl: PresentationControlFactory
) {
    // ...
}
```

