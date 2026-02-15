20260215_195830_switchable_input_sampling_mode

## Summary

- **输入系统支持两种采样模式可切换**：`InputSystem` 新增 `InputSamplingMode`，支持 `eventDriven`（原行为）与 `frameSampled`（每帧 commit）。
- **保持平台入口不变**：`InputIngress` 仍然只负责累积输入并发布 `InputDirty`；差异仅在于 `InputSystem` 选择何时 `drainSnapshot()`。
- **Runtime 接线**：`EngineRuntime` 新增 `inputSamplingMode` 参数，并在每帧 `tickRenderFrame()` 调用 `input.commitFrame()`（在 eventDriven 下为 no-op）。
  - 这样 frameSampled 模式下，`InputSnapshot.serial` 会每帧递增，适配“按住键持续移动”等状态类输入。

## 1) InputSystem：从“InputDirty 立即 drain”到“可切换 drain 策略”

### Before（事件驱动：InputDirty 到来就 drain / serial++）

```swift
// Path: GameEngine_Ver_1/Input/InputSystem.swift
// Function: init(store:events:)
// Purpose (before):
// - 订阅 InputDirty：一旦有输入事件发布，就 drainSnapshot() 得到新快照。
// - serial 每次 drain 都递增；Scene 常用 serial guard 来“消费一次”。
init(store: InputAccumulatorStore, events: EventBus) {
    self.store = store
    events.subscribe(InputDirty.self) { [weak self] _ in
        guard let self else { return }
        var snap = self.store.drainSnapshot()
        self.serialCounter &+= 1
        snap.serial = self.serialCounter
        self.current = snap
    }
}
```

### After（新增 InputSamplingMode + commitFrame；eventDriven 保持原语义）

```swift
// Path: GameEngine_Ver_1/Input/InputSystem.swift
// Types: InputSamplingMode
// Purpose (after):
// - eventDriven：保持原行为（InputDirty 触发 commitSnapshot）
// - frameSampled：InputDirty 只累积，不 drain；由 EngineRuntime 每帧调用 commitFrame() 统一 drain 一次
enum InputSamplingMode: Equatable {
    /// Current behavior: commit a new snapshot when an input event arrives (InputDirty).
    case eventDriven
    /// Commit exactly once per render frame via `commitFrame()`.
    /// Input events are accumulated in the store until the next frame commit.
    case frameSampled
}
```

```swift
// Path: GameEngine_Ver_1/Input/InputSystem.swift
// Functions: init(store:events:samplingMode:) / setSamplingMode / commitFrame / commitSnapshot
// Purpose (after):
// - commitSnapshot(): drain + serial++ + 更新 current（供两种模式复用）
// - InputDirty handler 仅在 eventDriven 执行 commitSnapshot
init(store: InputAccumulatorStore, events: EventBus, samplingMode: InputSamplingMode = .eventDriven) {
    self.store = store
    self.samplingMode = samplingMode
    events.subscribe(InputDirty.self) { [weak self] _ in
        guard let self else { return }
        guard self.samplingMode == .eventDriven else { return }
        self.commitSnapshot()
    }
}

func setSamplingMode(_ mode: InputSamplingMode) {
    samplingMode = mode
}

func commitFrame() {
    guard samplingMode == .frameSampled else { return }
    commitSnapshot()
}

private func commitSnapshot() {
    var snap = store.drainSnapshot()
    serialCounter &+= 1
    snap.serial = serialCounter
    current = snap
}
```

## 2) EngineRuntime：每帧可选择 commit（frameSampled 下生效）

### Before（Runtime 只 drain EventBus，然后直接读 input.current）

```swift
// Path: GameEngine_Ver_1/Runtime/EngineRuntime.swift
// Function: tickRenderFrame()
// Purpose (before): 输入快照只会在 InputDirty 时更新；本帧不一定有新 serial。
func tickRenderFrame() {
    events.drain()
    presentation.flushControlCommands()
    demoScene.update(input: input.current, viewportRectPxTopLeft: mainViewportRectPx)
}
```

### After（新增 inputSamplingMode 参数 + tickRenderFrame 每帧调用 commitFrame）

```swift
// Path: GameEngine_Ver_1/Runtime/EngineRuntime.swift
// Function: init(...) / tickRenderFrame()
// Purpose (after):
// - 允许外部选择 inputSamplingMode（默认 eventDriven）
// - 每帧调用 input.commitFrame()
//   - eventDriven：no-op，不改变现有行为
//   - frameSampled：每帧 drainSnapshot，serial 每帧递增
init(
    mtkView: MTKView,
    viewportPolicy: ViewportSystem.ViewportPolicy,
    inputSamplingMode: InputSystem.InputSamplingMode = .eventDriven,
    makePresentationFeed: PresentationFeedFactory,
    makePresentationControl: PresentationControlFactory
) {
    self.input = InputSystem(store: inputStore, events: events, samplingMode: inputSamplingMode)
}

func tickRenderFrame() {
    events.drain()
    presentation.flushControlCommands()
    input.commitFrame()
    demoScene.update(input: input.current, viewportRectPxTopLeft: mainViewportRectPx)
}
```

## Notes

- `frameSampled` 模式会让 Scene 的 `serial` guard 每帧通过（因为 serial 每帧递增），更适合“按住键持续移动 / 手柄摇杆”等 state 输入。
- `eventDriven` 模式保持原有“有输入才 commit”的低开销语义，适合鼠标/触控 delta 类输入。
