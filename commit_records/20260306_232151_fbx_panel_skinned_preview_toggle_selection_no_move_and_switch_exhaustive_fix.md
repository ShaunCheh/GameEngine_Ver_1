20260306_232151_fbx_panel_skinned_preview_toggle_selection_no_move_and_switch_exhaustive_fix

## 问题现象

在 MotionEditor 的 FBX 面板中：

- **点击 mesh 列表选择条目后，mesh 会离开原来的位置（错位/跳位）**，而用户期望“选择只用于高亮（outline），不改变 mesh 位置”。
- **macOS 上从其他应用切回后，被选中 mesh 的错位位置还会变化**（隔一段时间切回，偏移量/姿态不同）。

---

## 原因分析（含可验证的链路）

### 1) “选中即跳位”的根因：选中时才启用 skinned pipeline

在 FBX 预览渲染中，只有被选中的条目才会为 `RenderItem` 传入 `jointMatricesModel`（从而触发 skinned pipeline）。未选中则 `jointMatricesModel == nil`，走刚体渲染。
因此：**选中瞬间从 rigid→skinned**，若 palette 不是“完全静止/与 rigid 基准一致”，就会出现视觉上的“跳位”。

（本次修改将其改为可控开关，默认不启用 skinned pipeline。）

### 2) “切回应用错位位置改变”的根因：test pose 使用真实时间驱动

此前为了验证 skinning 是否生效，在 `tick(ctx:)` 中对 joint #1 施加了基于 `CFAbsoluteTimeGetCurrent()` 的正弦旋转：
当 App 在后台时 tick 频率下降/暂停，切回前后 `t` 相位跳变，从而导致 **同一被选中 mesh 的姿态/位置瞬间变化**。

（本次修改将其改为可控开关，默认关闭。）

---

## 修改 1：将“选中是否启用 skinned pipeline”改成可控策略（默认选择不跳位）

### 修改点概览

- 新增两个工具状态开关（ToolState）：
  - `fbxPreviewSkinnedEnabled`：是否允许 FBX 预览走 skinned pipeline
  - `fbxPreviewAutoTestPoseEnabled`：是否启用自动 test pose（时间驱动旋转）
- 新增两个 ToolEvent commit：
  - `.fbxPreviewSkinnedEnabledCommit`
  - `.fbxPreviewAutoTestPoseEnabledCommit`
- 面板 UI（macOS + iOS）增加对应 checkbox/switch。
- Runtime 缓存上述开关：
  - **默认**：不启用 skinned pipeline → 选择只高亮、不改变位置
  - 若启用 skinned pipeline：
    - test pose OFF：使用 `skin.jointMatricesRestPose`（稳定）
    - test pose ON：使用 `fbxGizmoController.palette...` 并允许自动旋转（验证模式）

### 相关文件

- `GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolState.swift`
- `GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolEvents.swift`
- `GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift`
- `GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorFbxImportPanelView_macOS.swift`
- `GameEngine_Ver_1/MotionEditorApp/UI/iOS/MotionEditorFbxImportPanelView_iOS.swift`

### 修改前（如实代码片段）

选中 mesh 时总是给 palette（从而启用 skinned pipeline）：

```swift
// File: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Function: makeFrame(viewportLayout:skeletonStyleMode:)
// Purpose (Before): 选中 mesh 即启用 skinned pipeline（jointMatricesModel != nil）
let palette: [simd_float4x4]? = {
    guard let sel = fbxPreviewSelectedMeshIndex, sel == i else { return nil }
    guard let skin = fbxPreviewSkinByTempName[e.name] else { return nil }
    return fbxGizmoController.paletteJointMatricesModel ?? skin.jointMatricesRestPose
}()
```

并且 test pose 自动旋转无条件执行：

```swift
// File: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Function: tick(ctx:)
// Purpose (Before): 无条件启用时间驱动 test pose（切回应用时相位跳变导致姿态/位置变化）
let t = Float(CFAbsoluteTimeGetCurrent())
let angle = sin(t * 0.7) * (25.0 * (Float.pi / 180.0))
fbxGizmoController.applyRotationAbsolute(jointIndex: 1, axisLocal: SIMD3<Float>(0, 1, 0), angleRad: angle, startExtraRot: start)
```

### 修改后（如实代码片段）

新增 runtime 缓存开关，并通过 ToolEvent commit 更新：

```swift
// File: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Function: tick(ctx:)
// Purpose (After): 通过 ToolState 开关控制 skinned 预览与 test pose
case .fbxPreviewSkinnedEnabledCommit:
    fbxPreviewSkinnedEnabled = ctx.tools.getFbxPreviewSkinnedEnabled()
case .fbxPreviewAutoTestPoseEnabledCommit:
    fbxPreviewAutoTestPoseEnabled = ctx.tools.getFbxPreviewAutoTestPoseEnabled()
```

仅当 `Skinned Preview` 开启时才为选中 mesh 传入 palette；且默认（test pose OFF）使用 rest pose，避免“选择跳位”：

```swift
// File: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Function: makeFrame(viewportLayout:skeletonStyleMode:)
// Purpose (After): 默认选择不启用 skinned pipeline；启用时也默认用 rest pose 保持稳定
let palette: [simd_float4x4]? = {
    guard fbxPreviewSkinnedEnabled else { return nil }
    guard let sel = fbxPreviewSelectedMeshIndex, sel == i else { return nil }
    guard let skin = fbxPreviewSkinByTempName[e.name] else { return nil }
    if fbxPreviewAutoTestPoseEnabled {
        return fbxGizmoController.paletteJointMatricesModel ?? skin.jointMatricesRestPose
    }
    return skin.jointMatricesRestPose
}()
```

test pose 也改为仅在开关开启时执行：

```swift
// File: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Function: tick(ctx:)
// Purpose (After): test pose 默认关闭，避免切回应用导致姿态瞬变
if fbxPreviewAutoTestPoseEnabled {
    let t = Float(CFAbsoluteTimeGetCurrent())
    let angle = sin(t * 0.7) * (25.0 * (Float.pi / 180.0))
    // ... applyRotationAbsolute ...
}
```

---

## 修改 2：面板 UI 增加开关（macOS + iOS）

### macOS

```swift
// File: GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorFbxImportPanelView_macOS.swift
// Function: buildUI() / onSkinnedToggled() / onTestPoseToggled()
// Purpose: 增加 Skinned Preview / Test Pose 开关，并 enqueue 对应 commit 事件
tools.setFbxPreviewSkinnedEnabled(on)
tools.enqueue(.fbxPreviewSkinnedEnabledCommit)
```

### iOS

```swift
// File: GameEngine_Ver_1/MotionEditorApp/UI/iOS/MotionEditorFbxImportPanelView_iOS.swift
// Function: onSkinnedToggled() / onTestPoseToggled()
// Purpose: 增加 Skinned Preview / Test Pose 开关，并 enqueue 对应 commit 事件
tools.setFbxPreviewAutoTestPoseEnabled(on)
tools.enqueue(.fbxPreviewAutoTestPoseEnabledCommit)
```

---

## 编译错误：Switch must be exhaustive

### 现象

新增 ToolEvent 后，在 `MotionEditorPhase1Runtime.tick` 的某个 `switch e` 中未覆盖新增 case，Swift 编译报错：

```text
Switch must be exhaustive
```

### 修复

在该 `switch` 的 `break` 分支补齐新增事件（行为与其他 FBX commit 事件一致：此处不处理，直接 `break`）：

```swift
// File: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Function: tick(ctx:) -> ringDragState == nil 的事件处理 switch
// Purpose: 补齐新增 ToolEvent，修复 switch 穷举编译错误
case .fbxPreviewScaleCommit,
     .fbxPreviewSkinnedEnabledCommit,
     .fbxPreviewAutoTestPoseEnabledCommit:
    break
```

---

## 结果预期

- 默认情况下（Skinned Preview 关闭）：选择 mesh **只用于 outline 高亮**，mesh 不再跳位。
- macOS 切回应用：不会因时间驱动 test pose 造成“错位位置变化”。
- 需要验证 skinning 时：手动打开 Skinned Preview（可再选择是否打开 Test Pose）。

