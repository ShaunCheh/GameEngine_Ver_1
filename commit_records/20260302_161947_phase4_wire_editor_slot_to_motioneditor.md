20260302_161947_phase4_wire_editor_slot_to_motioneditor

## 目的

把 MainShell 的 **Editor slot** 从旧的“复用 GameHost + EditorStubGameInstance”切换为真正的 **MotionEditor**：

- Editor 模式使用 `MotionEditorEngine : ShellEngine`
- 运行 `MotionEditorPhase1Runtime`（加载 `fbx-nier.glb`、显示骨骼、Orbit 相机交互与 `Nier2BSkeletonViewerScene` 保持一致）

## 修改前

Editor 模式仍走旧链路：`EngineRuntimeShellEngine` + `EditorStubGameInstance()`（本质仍是 Game 侧 `GameInstance`/Scene 体系）。

### iOS（before）

```swift
// File: GameEngine_Ver_1/MainShell/Platforms/iOS/MainShellViewController_iOS.swift
// Function: ensureEditorEngine()
// Purpose: MainShell 的 editor slot（旧实现：复用 EngineRuntimeShellEngine + EditorStubGameInstance）
private func ensureEditorEngine() -> EngineRuntimeShellEngine? {
    if let existing = editorEngine { return existing }
    let eng = EngineRuntimeShellEngine(
        mtkView: mtkView,
        viewportPolicy: .singleFullScreen(.fitNoCrop),
        game: EditorStubGameInstance()
    )
    editorEngine = eng
    return eng
}
```

### macOS（before）

```swift
// File: GameEngine_Ver_1/MainShell/Platforms/macOS/MainShellViewController_macOS.swift
// Function: ensureEditorEngine()
// Purpose: MainShell 的 editor slot（旧实现：复用 EngineRuntimeShellEngine + EditorStubGameInstance）
private func ensureEditorEngine() -> EngineRuntimeShellEngine? {
    if let existing = editorEngine { return existing }
    let eng = EngineRuntimeShellEngine(
        mtkView: mtkView,
        viewportPolicy: .singleFullScreen(.fitNoCrop),
        game: EditorStubGameInstance()
    )
    editorEngine = eng
    return eng
}
```

## 修改后

Editor 模式改为真正的 MotionEditor：`MotionEditorEngine(runtime: MotionEditorPhase1Runtime())`。

同时，Shell 层对 Editor 的强引用类型也从 `EngineRuntimeShellEngine?` 改为 `MotionEditorEngine?`（但对上层 `AppCoordinator` 仍然是 `ShellEngine` 语义：切换/绑定/输入 ingress 都不需要额外改动）。

### iOS（after）

```swift
// File: GameEngine_Ver_1/MainShell/Platforms/iOS/MainShellViewController_iOS.swift
// Property: editorEngine
// Purpose: editor slot 缓存真正的 MotionEditorEngine（不再是 EngineRuntimeShellEngine）
private var editorEngine: MotionEditorEngine?

// File: GameEngine_Ver_1/MainShell/Platforms/iOS/MainShellViewController_iOS.swift
// Function: ensureEditorEngine()
// Purpose: 创建/缓存 MotionEditorEngine，并注入 Phase1 runtime（fbx-nier.glb + skeleton + orbit camera）
private func ensureEditorEngine() -> MotionEditorEngine? {
    if let existing = editorEngine { return existing }
    let eng = MotionEditorEngine(
        mtkView: mtkView,
        viewportPolicy: .singleFullScreen(.fitNoCrop),
        runtime: MotionEditorPhase1Runtime()
    )
    editorEngine = eng
    return eng
}
```

### macOS（after）

```swift
// File: GameEngine_Ver_1/MainShell/Platforms/macOS/MainShellViewController_macOS.swift
// Property: editorEngine
// Purpose: editor slot 缓存真正的 MotionEditorEngine（不再是 EngineRuntimeShellEngine）
private var editorEngine: MotionEditorEngine?

// File: GameEngine_Ver_1/MainShell/Platforms/macOS/MainShellViewController_macOS.swift
// Function: ensureEditorEngine()
// Purpose: 创建/缓存 MotionEditorEngine，并注入 Phase1 runtime（fbx-nier.glb + skeleton + orbit camera）
private func ensureEditorEngine() -> MotionEditorEngine? {
    if let existing = editorEngine { return existing }
    let eng = MotionEditorEngine(
        mtkView: mtkView,
        viewportPolicy: .singleFullScreen(.fitNoCrop),
        runtime: MotionEditorPhase1Runtime()
    )
    editorEngine = eng
    return eng
}
```

## 行为变化（验收点）

- 点击右上角切换到 **Editor** 后：
  - `mtkView.ingress` 会被替换为 `MotionEditorEngine.inputIngress`
  - 平台绑定走 `MotionEditorEngine.bind(...)`（而不是旧的 GameHost adapter）
  - 渲染内容来自 `MotionEditorPhase1Runtime`（`fbx-nier.glb` + 骨骼 debug overlay + orbit 相机交互）

## 关联阶段

- Phase2: `MotionEditorRuntime` + `MotionEditorPhase1Runtime`
- Phase3: `MotionEditorEngine : ShellEngine`
- Phase4（本文件）: MainShell editor slot 接入 MotionEditorEngine

