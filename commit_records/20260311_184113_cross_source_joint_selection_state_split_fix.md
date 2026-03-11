# 20260311_184113_cross_source_joint_selection_state_split_fix

## 背景

这次记录覆盖的是 `MotionEditor` 里一条新的跨 source 选骨问题：

- `GLB` 和 `FBX` 两侧的 pose 都已经可以各自保持
- 但当两边都选中过不同骨骼并做过姿态编辑后，切回另一侧时：
  - 当前 source 的 pose 是对的
  - 当前 source 的 mesh 也是对的
  - 但选中的骨骼与 `Gizmo` 指向的 joint 会错误地拿成另一侧最后一次操作的值

这次修复的目标，是把“选中骨骼”也和 pose 一样，正式拆成按 `GLB/FBX` 各自独立维护。

## 时间戳来源

```bash
# 文件路径: system date
# 函数: shell command
# 作用: 生成本次记录文件名使用的时间戳前缀
date +"%Y%m%d_%H%M%S"
```

执行结果：`20260311_184113`

## 涉及文件

- `GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolState.swift`
- `GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift`

## 问题现象

### 复现场景

- 在 `GLB` 侧选中一个骨骼并调整姿态
- 切到 `FBX` 侧，再选中另一个骨骼并调整姿态
- 再切回 `GLB` 或 `FBX`

修改前的现象是：

- 当前 source 的 pose 保持不变
- 当前 source 的 mesh 保持不变
- 但选中的骨骼和 `Gizmo` 落点会错误地拿成另一侧最后一次操作的 joint

## 日志分析

### 日志 1：修改前，`activeSource=fbx` 时却拿到了 `GLB` 的全局选骨值

```bash
# 文件路径: MotionEditor 运行日志（修复前）
# 函数: logCrossSourceJointDiagIfNeeded(...)
# 作用: 证明修改前 pose 已经按 source 隔离，但“当前选中骨骼”仍然是全局单份，切回 FBX 时会被 GLB 的值污染
[CrossSourceJointDiag] activeSource=fbx activeMesh=fbx:A2/2A#0 handle=fbxImport:A2/2A.fbx toolSelected=61 selectedChild=61 gizmoJoint=60 glbSaved{mesh=glbSubmesh:fbx-nier#node99-mesh0-prim0 handle=glb:fbx-nier toolSelected=61 selectedChild=61 gizmoJoint=60} fbxSaved{mesh=fbx:A2/2A#0 handle=fbxImport:A2/2A.fbx toolSelected=84 selectedChild=84 gizmoJoint=82} controller{source=imported:fbx:A2/2A#0 skeleton=true lines=true bindTRS=133 palette=133 extraCount=133 nonZero=1 firstJoint=82 firstDeg=65.50975 maxDeg=65.50975}
```

这条日志说明：

- 当前激活 source 已经是 `fbx`
- `FBX` 侧自己保存的正确选骨其实还在：`fbxSaved{... toolSelected=84 selectedChild=84 gizmoJoint=82}`
- 当前 controller 的 pose 也还在：`firstJoint=82`
- 但真正用于显示的 `toolSelected / selectedChild / gizmoJoint` 却变成了 `61 / 61 / 60`
- 而 `61 / 60` 刚好来自 `GLB` 侧保存的 `glbSaved`

结论：

- pose 真源已经不是问题
- 真正的问题是“当前选中骨骼”仍然走的是全局单份状态

### 日志 2：修改后，`FBX` 和 `GLB` 各自恢复自己的选骨值

```bash
# 文件路径: MotionEditor 运行日志（修复后）
# 函数: logCrossSourceJointDiagIfNeeded(...)
# 作用: 证明修改后切回 FBX 时，会恢复 FBX 自己保存的 joint 选择，而不是复用 GLB 的全局值
[CrossSourceJointDiag] activeSource=fbx activeMesh=fbx:A2/2A#0 handle=fbxImport:A2/2A.fbx toolSelected=127 selectedChild=127 gizmoJoint=126 glbSaved{mesh=glbSubmesh:fbx-nier#node99-mesh0-prim0 handle=glb:fbx-nier toolSelected=61 selectedChild=61 gizmoJoint=60} fbxSaved{mesh=fbx:A2/2A#0 handle=fbxImport:A2/2A.fbx toolSelected=127 selectedChild=127 gizmoJoint=126} controller{source=imported:fbx:A2/2A#0 skeleton=true lines=true bindTRS=133 palette=133 extraCount=133 nonZero=1 firstJoint=126 firstDeg=55.097282 maxDeg=55.097282}
```

这条日志说明：

- 当前激活 source 是 `fbx`
- 当前显示层拿到的 `toolSelected / selectedChild / gizmoJoint` 已经和 `fbxSaved` 完全一致
- 同时 `glbSaved` 仍然保留自己的 `61 / 60`
- 两侧选骨状态已经真正独立

结论：

- 这次修复把“跨 source 选骨串台”问题从根上消掉了

## 根因

根因不是骨架 pose 丢了，而是“选中骨骼状态”的真源设计仍然是全局单份：

- `MotionEditorToolState.selectedJointIndex`
- `MotionEditorPhase1Runtime.selectedChildJointIndex`

它们在修改前都没有按 `PreviewSource(.glb/.fbx)` 分开保存，所以：

- 最后一次在 `GLB` 里 pick 的 joint
- 会覆盖最后一次在 `FBX` 里 pick 的 joint
- 反过来也一样

于是就出现了：

- controller / pose 用的是当前 source 自己那套
- 但选中的骨骼和 gizmo owner 却拿成了另一个 source 最后一次写进去的全局值

## 修改 1：把 `ToolState` 的 joint selection 真源并入每个 source 自己的状态

### 修改前

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolState.swift
// 函数: PreviewPanelState / setActivePreviewSource(_:) / getSelectedJointIndex() / setSelectedJointIndex(_:)
// 作用: 修改前 selectedJointIndex 是 ToolState 顶层的全局单份状态，GLB/FBX 共用
private var queue: [MotionEditorToolEvent] = []
private var selectedJointIndex: Int? = nil

private struct PreviewPanelState {
    var logLines: [String] = []
    var logTextCache: String = ""
    var logMaxLines: Int = 2000
    var meshList: [PreviewMeshListItem] = []
    var selectedMeshResource: RenderMeshResource? = nil
}

func setActivePreviewSource(_ source: PreviewSource) {
    lock.lock(); defer { lock.unlock() }
    if activePreviewSource == source { return }
    activePreviewSource = source
}

func getSelectedJointIndex() -> Int? {
    lock.lock(); defer { lock.unlock() }
    return selectedJointIndex
}

func setSelectedJointIndex(_ idx: Int?) {
    let changed: Bool = {
        lock.lock(); defer { lock.unlock() }
        if selectedJointIndex == idx { return false }
        selectedJointIndex = idx
        return true
    }()
    if changed { onSelectedJointChanged?(idx) }
}
```

### 修改后

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolState.swift
// 函数: PreviewPanelState / setActivePreviewSource(_:) / getSelectedJointIndex(source:) / setSelectedJointIndex(_:source:)
// 作用: 修改后 joint selection 被并入每个 PreviewSource 自己的 PreviewPanelState；切 source 时会把对应 source 的 joint 选中同步给 Gizmo 面板
private var queue: [MotionEditorToolEvent] = []

private struct PreviewPanelState {
    var logLines: [String] = []
    var logTextCache: String = ""
    var logMaxLines: Int = 2000
    var meshList: [PreviewMeshListItem] = []
    var selectedMeshResource: RenderMeshResource? = nil
    var selectedJointIndex: Int? = nil
}

func setActivePreviewSource(_ source: PreviewSource) {
    let (changed, activeSelectedJoint): (Bool, Int?) = {
        lock.lock(); defer { lock.unlock() }
        if activePreviewSource == source { return (false, previewStateUnlocked(for: source).selectedJointIndex) }
        activePreviewSource = source
        return (true, previewStateUnlocked(for: source).selectedJointIndex)
    }()
    guard changed else { return }
    onSelectedJointChanged?(activeSelectedJoint)
}

func getSelectedJointIndex(source: PreviewSource? = nil) -> Int? {
    lock.lock(); defer { lock.unlock() }
    let resolved = source ?? activePreviewSource
    return previewStateUnlocked(for: resolved).selectedJointIndex
}

func setSelectedJointIndex(_ idx: Int?, source: PreviewSource? = nil) {
    let (resolved, changed, shouldNotify): (PreviewSource, Bool, Bool) = {
        lock.lock(); defer { lock.unlock() }
        let resolved = source ?? activePreviewSource
        var state = previewStateUnlocked(for: resolved)
        if state.selectedJointIndex == idx { return (resolved, false, false) }
        state.selectedJointIndex = idx
        setPreviewStateUnlocked(state, for: resolved)
        return (resolved, true, resolved == activePreviewSource)
    }()
    guard changed else { return }
    if shouldNotify {
        onSelectedJointChanged?(idx)
    }
}
```

### 说明

- 这一步把“选中的骨骼”正式变成和 `meshList / selectedMeshResource / logText` 一样，按 `source` 各自维护。
- `Gizmo` 面板不再显示“全局最后一次 pick 的 joint”，而是显示“当前 source 自己保存的 joint”。

## 修改 2：runtime 在 source 切换时恢复当前 source 的 joint 选择，并清理临时交互态

### 修改前

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: syncActivePreviewState(tools:)
// 作用: 修改前 source 切换只同步 mesh/resource truth，不会恢复当前 source 对应的 selected joint
private func syncActivePreviewState(tools: MotionEditorToolState) {
    let source = tools.getActivePreviewSource()
    activePreviewSource = source

    switch source {
    case .glb:
        let preferred = tools.getPreviewSelectedMeshResource(source: .glb)
        let resolved =
            preferred.flatMap { glbPreviewEntry(for: $0)?.meshResource } ??
            glbPreviewSelectedMeshResource.flatMap { glbPreviewEntry(for: $0)?.meshResource } ??
            glbPreviewMeshes.first?.meshResource
        glbPreviewSelectedMeshResource = resolved
        activePreviewMeshResource = resolved
        activeCharacterAnchorMeshResource = resolved
        if tools.getPreviewSelectedMeshResource(source: .glb) != resolved {
            tools.setPreviewSelectedMeshResource(resolved, source: .glb)
        }

    case .fbx:
        let preferred = tools.getPreviewSelectedMeshResource(source: .fbx)
        let resolved =
            preferred.flatMap { importedPreviewEntry(for: $0) != nil ? $0 : nil } ??
            fbxPreviewSelectedMeshResource.flatMap { importedPreviewEntry(for: $0) != nil ? $0 : nil } ??
            fbxPreviewMeshes.first.map(fbxPreviewResource(for:))
        fbxPreviewSelectedMeshResource = resolved
        activePreviewMeshResource = resolved
        activeCharacterAnchorMeshResource = resolved
        if tools.getPreviewSelectedMeshResource(source: .fbx) != resolved {
            tools.setPreviewSelectedMeshResource(resolved, source: .fbx)
        }
    }
}
```

### 修改后

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: syncActiveSelectedJointState(tools:clearInteractionOnSourceSwitch:) / syncActivePreviewState(tools:)
// 作用: 修改后 source 切换除了恢复 mesh/resource 外，还会恢复当前 source 自己的 selected joint，并清掉 hover/drag 等临时交互态
private func syncActiveSelectedJointState(
    tools: MotionEditorToolState,
    clearInteractionOnSourceSwitch: Bool
) {
    let selected = tools.getSelectedJointIndex(source: activePreviewSource)
    selectedChildJointIndex = selected
    if clearInteractionOnSourceSwitch {
        hoveredChildJointIndex = nil
        panelDragState = nil
        ringDragState = nil
        ringHotAxis = nil
        suppressPickOneFrame = false
    }
}

private func syncActivePreviewState(tools: MotionEditorToolState) {
    let source = tools.getActivePreviewSource()
    let previousSource = activePreviewSource
    activePreviewSource = source

    switch source {
    case .glb:
        let preferred = tools.getPreviewSelectedMeshResource(source: .glb)
        let resolved =
            preferred.flatMap { glbPreviewEntry(for: $0)?.meshResource } ??
            glbPreviewSelectedMeshResource.flatMap { glbPreviewEntry(for: $0)?.meshResource } ??
            glbPreviewMeshes.first?.meshResource
        glbPreviewSelectedMeshResource = resolved
        activePreviewMeshResource = resolved
        activeCharacterAnchorMeshResource = resolved
        if tools.getPreviewSelectedMeshResource(source: .glb) != resolved {
            tools.setPreviewSelectedMeshResource(resolved, source: .glb)
        }

    case .fbx:
        let preferred = tools.getPreviewSelectedMeshResource(source: .fbx)
        let resolved =
            preferred.flatMap { importedPreviewEntry(for: $0) != nil ? $0 : nil } ??
            fbxPreviewSelectedMeshResource.flatMap { importedPreviewEntry(for: $0) != nil ? $0 : nil } ??
            fbxPreviewMeshes.first.map(fbxPreviewResource(for:))
        fbxPreviewSelectedMeshResource = resolved
        activePreviewMeshResource = resolved
        activeCharacterAnchorMeshResource = resolved
        if tools.getPreviewSelectedMeshResource(source: .fbx) != resolved {
            tools.setPreviewSelectedMeshResource(resolved, source: .fbx)
        }
    }

    syncActiveSelectedJointState(
        tools: tools,
        clearInteractionOnSourceSwitch: previousSource != source
    )
}
```

### 说明

- 这一步把 runtime 层的“当前选中骨骼”切换成了“从当前 source 的 ToolState 真源恢复”。
- 所以切回 `GLB` 时会恢复 `GLB` 自己的 joint，切回 `FBX` 时会恢复 `FBX` 自己的 joint。
- 同时切 source 时会清理 hover / ring / panel drag，避免上一侧的交互残留影响下一侧。

## 修改 3：pick 写回时显式写入当前 source，而不是污染全局 joint selection

### 修改前

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: tick(ctx:) -> Bone pick branch
// 作用: 修改前 pick 命中骨骼后，会把 joint 直接写回全局 ToolState 选中状态
if let j = pick.hit {
    selectedChildJointIndex = j
    ctx.tools.setSelectedJointIndex(j)
    rememberCurrentJointSelectionDiagForActiveSource(
        tools: ctx.tools,
        assets: ctx.assets,
        reason: "pick hit=\(j)"
    )
}
```

### 修改后

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: tick(ctx:) -> Bone pick branch
// 作用: 修改后 pick 命中骨骼后，只更新当前 activePreviewSource 自己的 joint selection
if let j = pick.hit {
    selectedChildJointIndex = j
    ctx.tools.setSelectedJointIndex(j, source: activePreviewSource)
    rememberCurrentJointSelectionDiagForActiveSource(
        tools: ctx.tools,
        assets: ctx.assets,
        reason: "pick hit=\(j)"
    )
}
```

### 说明

- 这是这次修复最关键的写入点。
- `GLB` 里 pick 到的 joint 只会更新 `GLB` 自己的状态，不会再覆盖 `FBX`。
- `FBX` 里 pick 到的 joint 也只会更新 `FBX` 自己的状态。

## 修改 4：真正的 destructive reset 只清当前 source 的 joint 选择

### 修改前

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: clearActiveSkeletonInteractionState(tools:reason:)
// 作用: 修改前 destructive reset 时会清全局 ToolState joint selection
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
}
```

### 修改后

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: clearActiveSkeletonInteractionState(tools:reason:)
// 作用: 修改后 destructive reset 只清当前 activePreviewSource 的 joint selection，不会把另一侧 source 的保存状态误删
private func clearActiveSkeletonInteractionState(
    tools: MotionEditorToolState,
    reason: String
) {
    let source = activePreviewSource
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
    tools.setSelectedJointIndex(nil, source: source)

    if previewOwnerDiagEnabled {
        tools.appendFbxImportLogLine(
            "[FBXPanelSwitchDiag][clearInteraction] source=\(source.rawValue) reason=\(reason) oldSelectedChild=\(oldSelectedChild) oldHoveredChild=\(oldHoveredChild) " +
            "hadPanelDrag=\(hadPanelDrag) hadRingDrag=\(hadRingDrag)"
        )
    }
}
```

### 说明

- 这一步让真正的 reimport/reset 语义也和 per-source 设计保持一致。
- 比如 `FBX import reset` 时，只会清 `FBX` 侧的 joint 选中，不会顺手把 `GLB` 侧已经保存的选骨状态一起抹掉。

## 新增的诊断日志

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: PreviewJointDiagSnapshot / rememberCurrentJointSelectionDiagForActiveSource(...) / logCrossSourceJointDiagIfNeeded(...)
// 作用: 新增跨 source joint 诊断快照，帮助验证 GLB/FBX 各自保存的选骨值和当前显示层读取值是否一致
private struct PreviewJointDiagSnapshot {
    var selectedChild: Int?
    var gizmoJoint: Int?
    var activeMeshLabel: String
    var handleLabel: String
    var toolSelectedJoint: Int?
}

private var glbJointDiagSnapshot: PreviewJointDiagSnapshot? = nil
private var fbxJointDiagSnapshot: PreviewJointDiagSnapshot? = nil

private func rememberCurrentJointSelectionDiagForActiveSource(
    tools: MotionEditorToolState,
    assets: AssetManager,
    reason: String
) {
    // ... 省略其余构造逻辑 ...
}

private func logCrossSourceJointDiagIfNeeded(
    tools: MotionEditorToolState,
    assets: AssetManager,
    reason: String? = nil,
    force: Bool = false
) {
    // ... 省略其余格式化逻辑 ...
}
```

### 说明

- 这组日志不是最终产品逻辑，但它把“当前 source 显示值”和“每个 source 自己保存的快照”并排打出来，能非常直观地看出串台是否还存在。

## 验证结果

### 运行日志验证

修复后的关键日志已经变成：

```bash
# 文件路径: MotionEditor 运行日志（修复后）
# 函数: source 切回 FBX 后的 owner / selection 恢复
# 作用: 验证切回 FBX 后，当前显示层恢复的是 FBX 自己保存的 joint，而不是 GLB 的最后一次值
[PreviewOwnerDiag] source=fbx activeMesh=fbx:A2/2A#0 anchor=fbx:A2/2A#0 handle=fbxImport:A2/2A.fbx selectedChild=127 gizmoJoint=126 target=parent skinned=true testPose=false panelDrag=nil ringDrag=false globals=count=133 controller{source=imported:fbx:A2/2A#0 skeleton=true lines=true bindTRS=133 palette=133 extraCount=133 nonZero=1 firstJoint=126 firstDeg=55.097282 maxDeg=55.097282}
[CrossSourceJointDiag] activeSource=fbx activeMesh=fbx:A2/2A#0 handle=fbxImport:A2/2A.fbx toolSelected=127 selectedChild=127 gizmoJoint=126 glbSaved{mesh=glbSubmesh:fbx-nier#node99-mesh0-prim0 handle=glb:fbx-nier toolSelected=61 selectedChild=61 gizmoJoint=60} fbxSaved{mesh=fbx:A2/2A#0 handle=fbxImport:A2/2A.fbx toolSelected=127 selectedChild=127 gizmoJoint=126} controller{source=imported:fbx:A2/2A#0 skeleton=true lines=true bindTRS=133 palette=133 extraCount=133 nonZero=1 firstJoint=126 firstDeg=55.097282 maxDeg=55.097282}
```

结论：

- 当前 `fbx` source 恢复到了 `127 / 126`
- `glb` 侧仍然保留自己的 `61 / 60`
- 两侧状态已正确隔离

### 代码层验证

- `ReadLints`：`MotionEditorToolState.swift`、`MotionEditorPhase1Runtime.swift` 无新增 lint 错误
- `xcodebuild`：无新增 Swift 编译错误，构建仍停在既有环境问题 `cannot execute tool 'metal' due to missing Metal Toolchain`

## 结论

这次修改真正解决的问题是：

- `GLB/FBX` 的 pose 虽然已经各自独立
- 但 joint selection 在修改前仍然是全局单份

本次修复把 joint selection 真源也提升成了按 `PreviewSource` 维护：

- `ToolState` 负责 source 级 joint selection 真源
- runtime 在切 source 时恢复当前 source 的 joint 选择
- pick / reset 都只写当前 source

修完之后：

- `GLB` 和 `FBX` 可以各自保持自己的 pose
- `GLB` 和 `FBX` 也可以各自保持自己的选中骨骼与 `Gizmo` joint
- 来回切 source 时，不再出现“姿态对了，但选骨和 gizmo 用了另一侧值”的串台问题
