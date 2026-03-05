20260305_112858_motioneditor_fbx_button_left_panel_log_panel

## Summary

- **目标**：在 MotionEditor 左上角增加一个由 MotionEditor 管理的 **FBX** 按钮；点击后触发 FBX 加载（Phase0：Binary FBX→DOM），并在左侧原生面板显示可复制日志（iOS=UIKit，macOS=AppKit）。
- **架构选择**：
  - **触发**：`MotionEditorToolEvent`（UI enqueue → runtime tick drain/handle）
  - **日志**：`MotionEditorToolState` ring buffer（最多 2000 行）+ `onFbxImportLogTextChanged` observer
  - **UI**：宿主 `MotionEditorEngine` 叠加原生按钮与左侧面板（不走 ImmediateUI）
- **关键修复**：`MotionEditorPhase1Runtime.tick` 原先只按 `rawInput.serial` 是否变化决定早退，会吞掉 UIKit/AppKit 按钮产生的 ToolEvent；本次改为 **先 drain tool events，再判断是否早退**，保证点击按钮一定会触发导入与日志刷新。

## 变更文件

- `GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolEvents.swift`
- `GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolState.swift`
- `GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift`
- `GameEngine_Ver_1/MotionEditorApp/Engine/MotionEditorEngine.swift`
- `GameEngine_Ver_1/SharedHost/Importers/FBX/FBXDump.swift`
- `GameEngine_Ver_1/MotionEditorApp/UI/iOS/MotionEditorFbxImportPanelView_iOS.swift`（新增）
- `GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorFbxImportPanelView_macOS.swift`（新增）

---

## 1) ToolEvent：新增 FBX 导入触发与清日志

### Before

```swift
// Path: GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolEvents.swift
// Type: MotionEditorToolEvent
// Purpose: 仅有 gizmo slider 相关事件
enum MotionEditorToolEvent: Equatable {
    case gizmoSliderBegan(axis: MotionEditorGizmoAxis)
    case gizmoSliderChanged(axis: MotionEditorGizmoAxis, valueDeg: Float)
    case gizmoSliderEnded(axis: MotionEditorGizmoAxis)
}
```

### After

```swift
// Path: GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolEvents.swift
// Type: MotionEditorToolEvent
// Purpose:
// - 按钮触发：导入并解析 `SharedHost/Assets/Models/Raw/A2/2A.fbx`
// - 面板操作：清空日志
enum MotionEditorToolEvent: Equatable {
    case gizmoSliderBegan(axis: MotionEditorGizmoAxis)
    case gizmoSliderChanged(axis: MotionEditorGizmoAxis, valueDeg: Float)
    case gizmoSliderEnded(axis: MotionEditorGizmoAxis)

    // FBX import (Phase 0 pipeline validation).
    case fbxImportRunA2_2A
    case fbxImportClearLog
}
```

---

## 2) ToolState：新增 FBX 日志 ring buffer（可订阅刷新）

### Before

```swift
// Path: GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolState.swift
// Type: MotionEditorToolState
// Purpose: 仅有 ToolEvent 队列 + gizmo/skeleton 风格状态，无 FBX 日志缓存
final class MotionEditorToolState {
    private let lock = NSLock()
    private var queue: [MotionEditorToolEvent] = []
    // ... selectedJointIndex / gizmoFacingMode / skeletonStyleMode ...
}
```

### After

```swift
// Path: GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolState.swift
// Type: MotionEditorToolState
// Functions: getFbxImportLogText(), appendFbxImportLogLine(_), clearFbxImportLog()
// Purpose:
// - ring buffer：最多 2000 行，避免无限增长
// - 用 textCache 提供“可复制的完整文本”
// - onFbxImportLogTextChanged 供 UIKit/AppKit 面板订阅刷新
final class MotionEditorToolState {
    private let lock = NSLock()
    private var queue: [MotionEditorToolEvent] = []

    // MARK: - FBX import logs (ring buffer)
    private var fbxImportLogLines: [String] = []
    private var fbxImportLogTextCache: String = ""
    private var fbxImportLogMaxLines: Int = 2000

    var onFbxImportLogTextChanged: ((String) -> Void)?

    func getFbxImportLogText() -> String { /* ... */ }
    func clearFbxImportLog() { /* ... */ }
    func appendFbxImportLogLine(_ line: String) { /* ... */ }
}
```

---

## 3) Runtime：用 ToolEvent 触发导入，并修复“ToolEvent 被 early-return 吞掉”

### Before

```swift
// Path: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Function: tick(ctx:)
// Problem:
// - tick 开头只按 rawInput.serial 判断早退
// - ToolEvent（UIKit/AppKit 控件）与 rawInput.serial 不绑定，可能被吞掉
// - 另外：此前为 Phase0 验证在 DEBUG 下自动跑一次 debugDump
func tick(ctx: MotionEditorHostFrameContext) -> RenderFrame {
    if ctx.rawInput.serial == lastConsumedInputSerial {
        return makeFrame(viewportLayout: ctx.viewportLayout, skeletonStyleMode: ctx.tools.getSkeletonStyleMode())
    }
    lastConsumedInputSerial = ctx.rawInput.serial

#if DEBUG
    if !didDumpFbxOnce {
        didDumpFbxOnce = true
        debugDumpFbxA2Once()
    }
#endif

    let toolEvents = ctx.tools.drainEvents()
    // ... 仅处理 gizmo slider ...
}
```

### After

```swift
// Path: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Functions: tick(ctx:), runFbxImportA2_2A(tools:)
// Purpose:
// - 先 drain toolEvents，再决定是否早退：保证按钮事件不被吞掉
// - 处理 .fbxImportRunA2_2A：读取 2A.fbx → FBXBinaryParser.parse → FBXDump.makeSummaryLines → 写入 ToolState 日志
func tick(ctx: MotionEditorHostFrameContext) -> RenderFrame {
    let toolEvents = ctx.tools.drainEvents()
    let hasToolEvents = !toolEvents.isEmpty
    if ctx.rawInput.serial == lastConsumedInputSerial, !hasToolEvents {
        return makeFrame(viewportLayout: ctx.viewportLayout, skeletonStyleMode: ctx.tools.getSkeletonStyleMode())
    }
    if ctx.rawInput.serial != lastConsumedInputSerial {
        lastConsumedInputSerial = ctx.rawInput.serial
    }

    for e in toolEvents {
        switch e {
        case .fbxImportRunA2_2A:
            runFbxImportA2_2A(tools: ctx.tools)
        case .fbxImportClearLog:
            ctx.tools.clearFbxImportLog()
        case .gizmoSliderBegan, .gizmoSliderChanged, .gizmoSliderEnded:
            break
        }
    }

    // ... 原有 gizmo slider 事件处理继续保留 ...
}

private func runFbxImportA2_2A(tools: MotionEditorToolState) {
    let debugName = "A2/2A.fbx"
    tools.appendFbxImportLogLine("=== FBX Import: \\(debugName) ===")
    // ... Bundle candidates 查找 → Data(contentsOf:) → parse → 写入 dtMs 与错误信息 ...
}
```

---

## 4) Host UI：MotionEditorEngine 叠加“左上角按钮 + 左侧日志面板”

### Before

```swift
// Path: GameEngine_Ver_1/MotionEditorApp/Engine/MotionEditorEngine.swift
// Functions: bind(view:...), unbind()
// Purpose: macOS 只创建右上角 gizmoPanel；iOS bind 仅做 Presentation bind
#if os(iOS) || os(visionOS)
func bind(view: UIView, scene: UIWindowScene?, rootViewController: UIViewController?) {
    feedBackend.bind(view: view, scene: scene)
    controlBackend.bind(scene: scene, rootViewController: rootViewController)
}
#elseif os(macOS)
func bind(view: NSView, window: NSWindow) {
    // ... bind + 创建 MotionEditorGizmoPanelView_macOS ...
}
#endif
```

### After

```swift
// Path: GameEngine_Ver_1/MotionEditorApp/Engine/MotionEditorEngine.swift
// Functions:
// - bind(view: UIView,...), onFbxButtonTapped_iOS()
// - bind(view: NSView,...), onFbxButtonTapped_macOS(_:)
// Purpose:
// - iOS/macOS 都新增左上角 FBX 按钮（由 MotionEditorEngine 管理）与左侧日志面板
// - 点击按钮：显示面板 + enqueue(.fbxImportRunA2_2A)
#if os(iOS) || os(visionOS)
private var fbxButton: UIButton?
private var fbxPanel: MotionEditorFbxImportPanelView_iOS?

func bind(view: UIView, scene: UIWindowScene?, rootViewController: UIViewController?) {
    // ... bind ...
    // ... add UIButton "FBX" at top-left ...
    // ... add MotionEditorFbxImportPanelView_iOS at left (hidden by default) ...
}

@objc private func onFbxButtonTapped_iOS() {
    fbxPanel?.isHidden = false
    tools.enqueue(.fbxImportRunA2_2A)
}
#elseif os(macOS)
private var fbxButton: NSButton?
private var fbxPanel: MotionEditorFbxImportPanelView_macOS?

func bind(view: NSView, window: NSWindow) {
    // ... bind ...
    // ... add NSButton "FBX" at top-left ...
    // ... add MotionEditorFbxImportPanelView_macOS at left (hidden by default) ...
}

@objc private func onFbxButtonTapped_macOS(_ sender: NSButton) {
    fbxPanel?.isHidden = false
    tools.enqueue(.fbxImportRunA2_2A)
}
#endif
```

---

## 5) 左侧日志面板（原生，可复制）

### iOS（UIKit / UITextView）

```swift
// Path: GameEngine_Ver_1/MotionEditorApp/UI/iOS/MotionEditorFbxImportPanelView_iOS.swift
// Type: MotionEditorFbxImportPanelView_iOS
// Purpose:
// - 用 UITextView 显示日志：可选中复制（isSelectable=true）
// - 提供 Run/Clear/CopyAll/Close 按钮
// - ToolState.onFbxImportLogTextChanged → DispatchQueue.main → setLogText
final class MotionEditorFbxImportPanelView_iOS: UIView {
    init(tools: MotionEditorToolState) {
        tools.onFbxImportLogTextChanged = { [weak self] text in
            DispatchQueue.main.async { self?.setLogText(text) }
        }
    }

    @objc private func onRunTapped() { tools.enqueue(.fbxImportRunA2_2A) }
    @objc private func onClearTapped() { tools.enqueue(.fbxImportClearLog) }
    @objc private func onCopyTapped() { UIPasteboard.general.string = textView.text }
}
```

### macOS（AppKit / NSTextView）

```swift
// Path: GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorFbxImportPanelView_macOS.swift
// Type: MotionEditorFbxImportPanelView_macOS
// Purpose:
// - 用 NSTextView + NSScrollView 显示日志：可选中复制
// - 提供 Run/Clear/CopyAll/Close 按钮
// - ToolState.onFbxImportLogTextChanged → DispatchQueue.main → setLogText
final class MotionEditorFbxImportPanelView_macOS: NSView {
    init(tools: MotionEditorToolState) {
        tools.onFbxImportLogTextChanged = { [weak self] text in
            DispatchQueue.main.async { self?.setLogText(text) }
        }
    }

    @objc private func onRunClicked() { tools.enqueue(.fbxImportRunA2_2A) }
    @objc private func onClearClicked() { tools.enqueue(.fbxImportClearLog) }
    @objc private func onCopyClicked() {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(textView.string, forType: .string)
    }
}
```

---

## 6) FBXDump：从“仅 console print”扩展为“可供 UI 面板复用的 summary lines”

### Before

```swift
// Path: GameEngine_Ver_1/SharedHost/Importers/FBX/FBXDump.swift
// Function: printSummary(_:)
// Purpose: 仅打印到控制台
static func printSummary(_ doc: FBXDocument) {
    // ... 统计 Objects/Connections 并 print ...
}
```

### After

```swift
// Path: GameEngine_Ver_1/SharedHost/Importers/FBX/FBXDump.swift
// Functions: printSummary(_), makeSummaryLines(_)
// Purpose:
// - makeSummaryLines 生成摘要行：既能 print，也能写入 ToolState 日志面板
static func printSummary(_ doc: FBXDocument) {
    for line in makeSummaryLines(doc) {
        print(line)
    }
}

static func makeSummaryLines(_ doc: FBXDocument) -> [String] {
    // ... 返回形如 “[FBXDump] A2/2A.fbx version=... connections=... Geometry=... Model=...” 的行 ...
}
```

