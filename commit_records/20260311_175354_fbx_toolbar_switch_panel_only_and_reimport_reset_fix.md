# 20260311_175354_fbx_toolbar_switch_panel_only_and_reimport_reset_fix

## 背景

这次记录覆盖的是一条新的 `FBX` 侧姿态复位问题链路：

- 在 `FBX` 面板导入 `A2/2A.fbx`
- 打开 `skinned preview`
- 保持 `test pose = false`
- 切到工具条的 `G` 面板
- 选中一个骨骼并通过面板 slider 调整姿态
- 再点击工具条的 `FBX` 按钮回到 `FBX` 面板

现象是：

- `FBX` pose 复位
- 被选中的骨骼仍然保持黄色高亮
- gizmo 会短暂出现在“当前骨骼与其子骨骼的连接处”，随后又回到“当前骨骼与其父骨骼的连接处”

这次记录的目标，是把这条问题链路的原因、日志分析、以及最后的修复完整落档。

## 时间戳来源

```bash
# 文件路径: system date
# 函数: shell command
# 作用: 生成本次 commit record 的时间戳前缀
date +"%Y%m%d_%H%M%S"
```

执行结果：`20260311_175354`

## 涉及文件

- `GameEngine_Ver_1/MainShell/Platforms/macOS/MainShellViewController_macOS.swift`
- `GameEngine_Ver_1/MotionEditorApp/Engine/MotionEditorEngine.swift`
- `GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift`
- `GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorFbxImportPanelView_macOS.swift`（用于说明显式导入入口仍然保留）

## 问题现象

### 复现场景

- 当前预览源已经是 `fbx`
- 当前选中的 mesh 是 `fbx:A2/2A#0`
- 当前选中的骨骼是 `127`
- `G` 面板里已经对 parent joint `126` 做出了非零旋转
- 此时只是点击工具条里的 `FBX` 按钮，按预期应该只是切回 `FBX` 面板

实际结果却是：

- toolbar 点击触发了一次新的 `A2/2A` 重导入
- 重导入 reset 把 `FBX` 的 pose / controller / active mesh 清空
- `selectedChildJointIndex` 没有同步清空，于是出现黄骨残留
- 在 `fbxGizmoController` 还没重新 hydrate 骨架前，`target=parent` 无法解析 parent，只能临时退化到 `selectedChild`

## 日志分析

### 日志 1：工具条点击 `FBX` 实际触发的是重导入，不是纯 panel 切换

```bash
# 文件路径: MotionEditor 运行日志（工具条 -> FBX）
# 函数: onToolbarSelectTool(engine:tool:) -> runFbxImportA2_2A(tools:assets:)
# 作用: 证明“点击 FBX 工具条按钮”在修改前会直接 enqueue 一次新的 A2/2A 导入
[UIToolbarDiag] select=FBX sourceBefore=fbx selectedMeshBefore=fbx:A2/2A#0 selectedJointBefore=127 action=enqueueImportA2
[UI] tap FBX button
[FBXPanelSwitchDiag][beforeImportReset] source=fbx activeMesh=fbx:A2/2A#0 anchor=fbx:A2/2A#0 selectedChild=127 gizmoJoint=126 target=parent cachedHandleCount=2 cachedHandles=[fbxImport:A2/2A.fbx,glb:fbx-nier] fbxController{source=imported:fbx:A2/2A#0 skeleton=true lines=true bindTRS=133 palette=133 extraCount=133 nonZero=1 firstJoint=126 firstDeg=72.06374 maxDeg=72.06374}
```

结论：

- 这里的 `action=enqueueImportA2` 已经直接证明，工具条按钮并不是“只切 panel”。
- `beforeImportReset` 里 `nonZero=1`，说明 reset 之前 pose 是真实存在的，不是渲染假象。
- 所以这次问题的第一根因，是 `FBX` 工具条按钮把“切 panel”和“重新导入示例资源”绑死了。

### 日志 2：真正发生了 destructive reset，pose 在 reset 阶段被清空

```bash
# 文件路径: MotionEditor 运行日志（FBX import reset）
# 函数: runFbxImportA2_2A(tools:assets:)
# 作用: 证明 pose 不是在 hydrate 之后丢的，而是在 import reset 阶段就已经被清掉了
[FBXPanelSwitchDiag][beforeImportReset] source=fbx activeMesh=fbx:A2/2A#0 anchor=fbx:A2/2A#0 selectedChild=127 gizmoJoint=126 target=parent cachedHandleCount=2 cachedHandles=[fbxImport:A2/2A.fbx,glb:fbx-nier] fbxController{source=imported:fbx:A2/2A#0 skeleton=true lines=true bindTRS=133 palette=133 extraCount=133 nonZero=1 firstJoint=126 firstDeg=72.06374 maxDeg=72.06374}
[FBXPanelSwitchDiag][afterImportReset] source=fbx activeMesh=nil anchor=nil selectedChild=127 gizmoJoint=127 target=parent fbxController{source=nil skeleton=false lines=false bindTRS=0 palette=0 extra=nil}
=== FBX Import: A2/2A.fbx ===
```

结论：

- `activeMesh` / `anchor` 在 `afterImportReset` 时已经变成 `nil`
- `fbxController` 的 skeleton / lines / bindTRS / palette / extraLocalRot 全部清空
- `selectedChild` 还停留在 `127`，说明 selection UI 状态没有和 character reset 一起清掉

所以第二根因是：

- 真正的 `FBX import reset` 会清理 character pose 和 gizmo cache
- 但 joint selection / hover / drag 状态没有同一时间一起清掉

### 日志 3：gizmo 落点短暂跳到 child 端，是 controller cache 被清空后的退化行为

```bash
# 文件路径: MotionEditor 运行日志（owner / gizmo joint 解析）
# 函数: logPreviewOwnerDiagIfNeeded(...) / syncFbxPoseControllerFromCharacterGlobalsIfNeeded(...)
# 作用: 证明 gizmo 落点“先到 child 再回 parent”不是视觉闪烁，而是 source cache 为 nil 时的 joint 解析退化
[PreviewOwnerDiag] source=fbx activeMesh=fbx:A2/2A#0 anchor=fbx:A2/2A#0 handle=fbxImport:A2/2A.fbx selectedChild=127 gizmoJoint=127 target=parent skinned=true testPose=false panelDrag=nil ringDrag=false globals=nil controller{source=nil skeleton=false lines=false bindTRS=0 palette=0 extra=nil}
[FBXPoseSwitchDiag][hydrate] mesh=fbx:A2/2A#0 handle=fbxImport:A2/2A.fbx restored=true globalsCount=0 paletteCount=133 controllerAfter{source=imported:fbx:A2/2A#0 skeleton=true lines=true bindTRS=133 palette=133 extraCount=133 nonZero=0 firstJoint=nil firstDeg=0.0 maxDeg=0.0}
[PreviewOwnerDiag] source=fbx activeMesh=fbx:A2/2A#0 anchor=fbx:A2/2A#0 handle=fbxImport:A2/2A.fbx selectedChild=127 gizmoJoint=126 target=parent skinned=true testPose=false panelDrag=nil ringDrag=false globals=count=133 controller{source=imported:fbx:A2/2A#0 skeleton=true lines=true bindTRS=133 palette=133 extraCount=133 nonZero=0 firstJoint=nil firstDeg=0.0 maxDeg=0.0}
```

结论：

- 在 `controller{source=nil skeleton=false ...}` 的时刻，`gizmoJoint=127`
- hydrate 完成后，`controller{source=imported:fbx:A2/2A#0 skeleton=true ...}`，`gizmoJoint` 又回到 `126`
- 这和 `MotionEditorSkeletonGizmoController.resolveGizmoJointIndex(selectedChild:)` 的逻辑完全一致：
  - 有 skeleton cache 时，`target=parent` 会返回 parent joint
  - 没有 skeleton cache 时，只能退化返回 `selectedChild`

因此第三根因是：

- reset 后 controller 短暂失去 skeleton source
- 但 `selectedChildJointIndex` 还保留着旧值
- 所以 gizmo joint 会先退化成 `selectedChild`，hydrate 之后再回到 `parent`

## 根因总结

这次问题不是 `G` 面板 slider 写 pose 的逻辑错了，真正的根因是三段链路叠在一起：

1. `FBX` 工具条按钮错误地把“切回 panel”和“重新导入 A2/2A”耦合在了一起。
2. 真正的 `runFbxImportA2_2A(...)` reset 会清空当前 `FBX` character` 的 pose / mesh / controller。
3. reset 时没有同步清掉 `selectedChildJointIndex`、hover、drag 等 interaction state，于是又引出了黄骨残留和 gizmo 落点瞬移。

## 修改 1：把 macOS 工具条的 `FBX` 按钮改成只切 panel，不再隐式重导入

### 修改前

```swift
// 文件路径: GameEngine_Ver_1/MainShell/Platforms/macOS/MainShellViewController_macOS.swift
// 函数: onToolbarSelectTool(engine:tool:)
// 作用: 修改前点击工具条 FBX 按钮时，同时做 panel 切换和 A2/2A 重导入
case .fbx:
    engine.tools.appendPreviewLogLine(
        "[UIToolbarDiag] select=FBX sourceBefore=\(previewSourceBefore.rawValue) selectedMeshBefore=\(selectedMeshBefore) selectedJointBefore=\(selectedJointBefore) action=enqueueImportA2",
        source: .fbx
    )
    engine.tools.setActivePreviewSource(.fbx)
    engine.tools.appendFbxImportLogLine("[UI] tap FBX button")
    engine.tools.enqueue(.fbxImportRunA2_2A)
```

### 修改后

```swift
// 文件路径: GameEngine_Ver_1/MainShell/Platforms/macOS/MainShellViewController_macOS.swift
// 函数: onToolbarSelectTool(engine:tool:)
// 作用: 修改后工具条 FBX 按钮只负责切 panel / 切 active preview source，不再销毁当前 FBX character
case .fbx:
    engine.tools.appendPreviewLogLine(
        "[UIToolbarDiag] select=FBX sourceBefore=\(previewSourceBefore.rawValue) selectedMeshBefore=\(selectedMeshBefore) selectedJointBefore=\(selectedJointBefore) action=switchPanelOnly",
        source: .fbx
    )
    engine.tools.setActivePreviewSource(.fbx)
    engine.tools.appendFbxImportLogLine("[UI] tap FBX button (switch panel only)")
```

### 说明

- 修完之后，点击工具条 `FBX` 不再触发 `enqueue(.fbxImportRunA2_2A)`。
- 这一步直接切断了“切回 `FBX` 面板就把 pose 重置”的主因。

## 修改 2：iOS 的旧 `FBX` 按钮路径同步改成只切 panel

### 修改前

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/Engine/MotionEditorEngine.swift
// 函数: onFbxButtonTapped_iOS()
// 作用: 修改前 iOS 旧路径和 macOS 一样，把显示 FBX 面板和重新导入示例资源绑在一起
@objc private func onFbxButtonTapped_iOS() {
    fbxPanel?.isHidden = false
    tools.appendFbxImportLogLine("[UI] tap FBX button")
    tools.enqueue(.fbxImportRunA2_2A)
}
```

### 修改后

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/Engine/MotionEditorEngine.swift
// 函数: onFbxButtonTapped_iOS()
// 作用: 修改后 iOS 旧路径也只负责切换到 FBX source，保持和 macOS 的行为边界一致
@objc private func onFbxButtonTapped_iOS() {
    fbxPanel?.isHidden = false
    tools.setActivePreviewSource(.fbx)
    tools.appendFbxImportLogLine("[UI] tap FBX button (switch panel only)")
}
```

## 修改 3：保留显式导入入口，真正的重导入只通过 `FBX` 面板 `Run` 按钮触发

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorFbxImportPanelView_macOS.swift
// 函数: onRunClicked()
// 作用: 修改后真正的 A2/2A 导入入口仍然保留在 FBX 面板里，由用户显式点击 Run 触发
@objc private func onRunClicked() {
    tools.appendFbxImportLogLine("[UI] enqueue fbxImportRunA2_2A")
    tools.enqueue(.fbxImportRunA2_2A)
    statusLabel.stringValue = "Running..."
}
```

### 说明

- 这一步没有改行为，而是明确边界：
  - 工具条按钮负责“显示哪个 panel”
  - `Run` 按钮负责“是否重新导入当前示例资源”

## 修改 4：真正发生 `FBX import reset` 时，连同 joint selection / hover / drag 一起清掉

### 修改前

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: runFbxImportA2_2A(tools:assets:)
// 作用: 修改前 reset 会清 asset / mesh / pose / controller，但不会同步清理 joint 选择和 gizmo 交互状态
tools.setActivePreviewSource(.fbx)
tools.setPreviewMeshList([], source: .fbx)
tools.setPreviewSelectedMeshResource(nil, source: .fbx)
fbxPreviewSelectedMeshResource = nil
activePreviewSource = .fbx
activePreviewMeshResource = nil
activeCharacterAnchorMeshResource = nil
for handle in previousImportedAssetHandles {
    characterAnimatedGlobalsByHandle.removeValue(forKey: handle)
    assets.removeImportedSkeletonAsset(handle: handle)
}
fbxGlobalTestPoseGlobals = nil
activeCharacterAnimatedGlobals = nil
fbxPosePersistenceDiagLastSummary = nil
previewOwnerDiagLastSummary = nil
fbxPoseControllerHydratedMeshResource = nil
fbxGizmoController.clearLoadedSkeletonCache()
fbxGlobalPoseController.clearLoadedSkeletonCache()
```

### 修改后

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: runFbxImportA2_2A(tools:assets:)
// 作用: 修改后真正的 FBX 重导入除了清理 character pose/controller 外，还会同步清理 joint selection 与 gizmo 交互状态
tools.setActivePreviewSource(.fbx)
tools.setPreviewMeshList([], source: .fbx)
tools.setPreviewSelectedMeshResource(nil, source: .fbx)
fbxPreviewSelectedMeshResource = nil
activePreviewSource = .fbx
activePreviewMeshResource = nil
activeCharacterAnchorMeshResource = nil
for handle in previousImportedAssetHandles {
    characterAnimatedGlobalsByHandle.removeValue(forKey: handle)
    assets.removeImportedSkeletonAsset(handle: handle)
}
fbxGlobalTestPoseGlobals = nil
activeCharacterAnimatedGlobals = nil
fbxPosePersistenceDiagLastSummary = nil
previewOwnerDiagLastSummary = nil
fbxPoseControllerHydratedMeshResource = nil
fbxGizmoController.clearLoadedSkeletonCache()
fbxGlobalPoseController.clearLoadedSkeletonCache()
clearActiveSkeletonInteractionState(
    tools: tools,
    reason: "fbxImportReset"
)
```

### 新增的清理函数

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: clearActiveSkeletonInteractionState(tools:reason:)
// 作用: 真正销毁/重建 FBX character 时，原子地清理 selected / hovered / panel drag / ring drag / hot axis / UI joint label
private func clearActiveSkeletonInteractionState(
    tools: MotionEditorToolState,
    reason: String
) {
    let oldSelectedChild = selectedChildJointIndex.map(String.init) ?? "nil"
    let oldHoveredChild = hoveredChildJointIndex.map(String.init) ?? "nil"
    let hadPanelDrag = (panelDragState != nil)
    let hadRingDrag = (ringDragState != nil)

    selectedChildJointIndex = nil
    hoveredChildJointIndex = nil
    panelDragState = nil
    ringDragState = nil
    ringHotAxis = nil
    suppressPickOneFrame = false
    tools.setSelectedJointIndex(nil)

#if DEBUG
    gizmoController.debugRingDragActive = false
    fbxGizmoController.debugRingDragActive = false
#endif

    if previewOwnerDiagEnabled {
        tools.appendFbxImportLogLine(
            "[FBXPanelSwitchDiag][clearInteraction] reason=\(reason) oldSelectedChild=\(oldSelectedChild) oldHoveredChild=\(oldHoveredChild) " +
            "hadPanelDrag=\(hadPanelDrag) hadRingDrag=\(hadRingDrag)"
        )
    }
}
```

### 说明

- 这一步不是为了解决“工具条切面板触发重导入”的主因，而是给真正的 reimport 打补丁。
- 现在用户如果显式点 `Run` 重新导入：
  - pose 会按导入语义重建
  - joint selection / hover / drag 会被一起清理
  - 不会再留下黄骨和 gizmo 跳位这类脏 UI 状态

## 本次修改后的行为边界

- 点击工具条 `FBX`：
  - 只切 panel
  - 不重新导入
  - 当前 `FBX` character` 的 pose 应保持

- 点击 `FBX` 面板里的 `Run`：
  - 才会触发一次新的 `A2/2A` 重导入
  - 重导入时会清理旧 character 的 pose / selection / drag state
  - 不再出现旧骨骼高亮残留和 gizmo 落点瞬跳

## 验证结果

- `ReadLints`：
  - `MainShellViewController_macOS.swift`
  - `MotionEditorEngine.swift`
  - `MotionEditorPhase1Runtime.swift`
  均无新增 lint 错误

- `xcodebuild`：
  - 没有新增 Swift 编译错误
  - 构建仍然停在既有环境问题：`cannot execute tool 'metal' due to missing Metal Toolchain`

## 结论

这次问题的根因不是 `G` 面板 slider 旋转逻辑本身，而是 `FBX` 工具条按钮职责越界：

- 本应只切 panel，却隐式触发了 destructive reimport
- destructive reimport 又没有把 selection / gizmo interaction state 一起收口

本次修复做了两件事：

1. 从根上把“切 panel”和“重导入资源”拆开。
2. 给真正的 reimport 增加完整的 interaction state 清理。

这样修完之后，`G -> FBX` 的正常工具条切换不再打断当前 `FBX` character` 的 pose；真正的资源重建则拥有完整、干净的 reset 语义。
