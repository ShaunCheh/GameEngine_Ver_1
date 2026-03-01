20260301_204643_game_tick_heartbeat_and_fix_missing_return

本记录用于总结两类修改：
- **添加 Game tick 计数打印（heartbeat）**：用于验证切换/后台策略下 Game 的 tick 是否仍在推进。
- **修复编译错误**：`Missing return in instance method expected to return 'RenderFrame'`。

时间戳来源（系统命令）：

```bash
# Command: date +%Y%m%d_%H%M%S
20260301_204643
```

---

## 一、添加 tick 计数打印（heartbeat）

### 修改前
文件：`GameEngine_Ver_1/Runtime/Nier2BGameInstance.swift`

`tickFrame(ctx:)` 是“单表达式函数体”，只调用并隐式返回 `impl.tickFrame(ctx:)`：

```swift
// File: GameEngine_Ver_1/Runtime/Nier2BGameInstance.swift
// Class: Nier2BGameInstance
// Function: tickFrame(ctx:)
// Purpose (before): 直接把 tick 交给 SceneStackGameInstance（单表达式 => 可省略 return）
func tickFrame(ctx: GameHostFrameContext) -> RenderFrame {
    impl.tickFrame(ctx: ctx)
}
```

### 修改后
新增 Debug 计数器，并做节流打印（每 60 帧一次，避免刷屏）。仅在 DEBUG 下生效。

```swift
// File: GameEngine_Ver_1/Runtime/Nier2BGameInstance.swift
// Class: Nier2BGameInstance
// Function: tickFrame(ctx:)
// Purpose (after): Game tick 心跳；用于确认 tick 推进（尤其在 MainShell 切换/暂停/后台继续时）
// Notes:
// - 仅 DEBUG 生效
// - 每 60 帧打印一次，降低日志噪音
func tickFrame(ctx: GameHostFrameContext) -> RenderFrame {
    #if DEBUG
    debugTickCounter &+= 1
    if (debugTickCounter % 60) == 0 {
        print("[GameTick] Nier2BGameInstance tick=\\(debugTickCounter) inputSerial=\\(ctx.rawInput.serial)")
    }
    #endif
    return impl.tickFrame(ctx: ctx)
}
```

---

## 二、编译错误：Missing return（为什么会发生 & 如何修复）

### 错误现象
当在 `tickFrame(ctx:) -> RenderFrame` 中加入多条语句（计数、自增、`if`）后，如果最后不显式 `return`，会报：

```text
Missing return in instance method expected to return 'RenderFrame'
```

### 根因（结合修改前后）
- **修改前**：函数体是“单表达式”（只有 `impl.tickFrame(ctx:)` 一行），Swift 允许隐式返回该表达式，所以即使不写 `return` 也能编译通过。
- **修改后**：函数体包含多条语句，不再是“单表达式函数体”，Swift 不会再做隐式返回，因此必须显式 `return` 一个 `RenderFrame`。

### 修复
把最后一行改为显式返回：

```swift
return impl.tickFrame(ctx: ctx)
```

