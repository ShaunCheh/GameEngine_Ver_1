# 20260311_210421_fbx_split_mesh_skinning_and_skeleton_editable

## 背景

这次记录覆盖的是 `MotionEditor` 里 `FBX` 预览语义的一次拆分：

- 修改前，`Skinned Preview` 不仅控制 `mesh` 是否随骨骼变形
- 它还额外控制了骨骼 overlay、骨骼 picking、`Gizmo`、以及面板 slider 编辑是否可用
- 结果就是：`FBX` 必须先开启 `Skinned Preview`，才能像 `GLB` 一样选中骨骼并做姿态编辑

这次修改的目标，是把这两个概念正式拆开：

- `mesh 是否走蒙皮显示`
- `骨骼是否可选 / 可编辑`

最终行为是：

- `Skinned Preview` 只控制 `mesh` 是否走蒙皮变形
- 新增 `Skeleton Editable`，只控制骨骼 overlay / picking / gizmo / 面板编辑

## 时间戳来源

```bash
# 文件路径: system date
# 函数: shell command
# 作用: 生成本次记录文件名使用的时间戳前缀
date +"%Y%m%d_%H%M%S"
```

执行结果：`20260311_210421`

## 涉及文件

- `GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolState.swift`
- `GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolEvents.swift`
- `GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorFbxImportPanelView_macOS.swift`
- `GameEngine_Ver_1/MotionEditorApp/UI/iOS/MotionEditorFbxImportPanelView_iOS.swift`
- `GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift`

## 根因

修改前，runtime 把 `FBX` 的“mesh 是否蒙皮”和“骨骼是否可编辑”绑在同一个 gate 上：

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: activePreviewSkinningEnabled() / tick(ctx:)
// 作用: 修改前 activePreviewSkinningEnabled() 同时控制 mesh skinning 与 skeleton editing
private func activePreviewSkinningEnabled() -> Bool {
    switch activePreviewSource {
    case .glb:
        return true
    case .fbx:
        return fbxPreviewSkinnedEnabled
    }
}

let activePreviewEditActive: Bool = {
    guard activePreviewSkinningEnabled(),
          let resource = activePreviewMeshResource,
          activeSelectedSkin != nil,
          activeGizmoController.ensureSkeletonLoadedIfNeeded(
            assets: ctx.assets,
            resource: resource
          ) != nil
    else {
        activeGizmoController.clearLoadedSkeletonCache()
        return false
    }
    _ = activeGizmoController.ensureSkeletonLinesLoadedIfNeeded(
        assets: ctx.assets,
        resource: resource
    )
    activeGizmoController.ensureEditPoseCaches()
    if activeGizmoController.paletteJointMatricesModel == nil {
        _ = activeGizmoController.rebuildPalette()
    }
    return true
}()
```

这意味着：

- `FBX` 关闭 `Skinned Preview`
- 就会同时关闭 skeleton cache、pick、gizmo、slider edit

所以问题不是 `FBX` 天生不能在 rigid 状态下选骨，而是当前实现把两条语义混在了一起。

## 修改 1：在 `ToolState` 中新增独立的 `Skeleton Editable` 状态

### 修改前

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolState.swift
// 函数: FBX preview parameters / getFbxPreviewSkinnedEnabled() / setFbxPreviewSkinnedEnabled(_:)
// 作用: 修改前 ToolState 只有 skinned preview 状态，没有独立的 skeleton editable 语义
private var fbxPreviewScale: Float = 1.0
private var fbxPreviewSkinnedEnabled: Bool = false
private var fbxPreviewAutoTestPoseEnabled: Bool = false

var onFbxPreviewSkinnedEnabledChanged: ((Bool) -> Void)?
var onFbxPreviewAutoTestPoseEnabledChanged: ((Bool) -> Void)?

func getFbxPreviewSkinnedEnabled() -> Bool {
    lock.lock(); defer { lock.unlock() }
    return fbxPreviewSkinnedEnabled
}

func setFbxPreviewSkinnedEnabled(_ on: Bool) {
    let changed: Bool = {
        lock.lock(); defer { lock.unlock() }
        if fbxPreviewSkinnedEnabled == on { return false }
        fbxPreviewSkinnedEnabled = on
        return true
    }()
    if changed { onFbxPreviewSkinnedEnabledChanged?(on) }
}
```

### 修改后

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolState.swift
// 函数: FBX preview parameters / getFbxPreviewSkeletonEditableEnabled() / setFbxPreviewSkeletonEditableEnabled(_:)
// 作用: 修改后新增 skeleton editable 状态，并通过独立 observer 向 UI / runtime 暴露
private var fbxPreviewScale: Float = 1.0
private var fbxPreviewSkinnedEnabled: Bool = false
private var fbxPreviewSkeletonEditableEnabled: Bool = true
private var fbxPreviewAutoTestPoseEnabled: Bool = false

var onFbxPreviewSkinnedEnabledChanged: ((Bool) -> Void)?
var onFbxPreviewSkeletonEditableEnabledChanged: ((Bool) -> Void)?
var onFbxPreviewAutoTestPoseEnabledChanged: ((Bool) -> Void)?

func getFbxPreviewSkeletonEditableEnabled() -> Bool {
    lock.lock(); defer { lock.unlock() }
    return fbxPreviewSkeletonEditableEnabled
}

func setFbxPreviewSkeletonEditableEnabled(_ on: Bool) {
    let changed: Bool = {
        lock.lock(); defer { lock.unlock() }
        if fbxPreviewSkeletonEditableEnabled == on { return false }
        fbxPreviewSkeletonEditableEnabled = on
        return true
    }()
    if changed { onFbxPreviewSkeletonEditableEnabledChanged?(on) }
}
```

### 说明

- 这一步把“FBX 是否允许骨骼编辑”单独提成了状态真源
- 默认值设成 `true`，这样拆分后 `FBX` 默认就能在 rigid 显示下继续选骨

## 修改 2：新增独立的 `ToolEvent`

### 修改前

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolEvents.swift
// 函数: MotionEditorToolEvent
// 作用: 修改前只有 skinned preview commit，没有 skeleton editable commit
enum MotionEditorToolEvent: Equatable {
    case fbxImportRunA2_2A
    case fbxPreviewScaleCommit
    case fbxPreviewSkinnedEnabledCommit
    case fbxPreviewAutoTestPoseEnabledCommit
    case fbxPreviewShadingModeCommit
    case fbxPreviewLightingPresetCommit
    case fbxPreviewBackfaceCullingCommit
    case previewClearLog
    case previewSelectMesh(resource: RenderMeshResource)
}
```

### 修改后

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolEvents.swift
// 函数: MotionEditorToolEvent
// 作用: 修改后新增 skeleton editable commit，允许 UI 将独立骨骼编辑开关提交到 runtime
enum MotionEditorToolEvent: Equatable {
    case fbxImportRunA2_2A
    case fbxPreviewScaleCommit
    case fbxPreviewSkinnedEnabledCommit
    case fbxPreviewSkeletonEditableEnabledCommit
    case fbxPreviewAutoTestPoseEnabledCommit
    case fbxPreviewShadingModeCommit
    case fbxPreviewLightingPresetCommit
    case fbxPreviewBackfaceCullingCommit
    case previewClearLog
    case previewSelectMesh(resource: RenderMeshResource)
}
```

## 修改 3：在 macOS FBX 面板中新增 `Skeleton Editable` 开关

### 修改前

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorFbxImportPanelView_macOS.swift
// 函数: 属性区 / buildUI() / onSkinnedToggled()
// 作用: 修改前 macOS 面板只有 Skinned Preview，没有独立骨骼编辑开关
private let skinnedCheck = NSButton(checkboxWithTitle: "Skinned Preview", target: nil, action: nil)
private let testPoseCheck = NSButton(checkboxWithTitle: "Test Pose (auto rotate)", target: nil, action: nil)
private let cullingCheck = NSButton(checkboxWithTitle: "Backface Culling", target: nil, action: nil)

tools.onFbxPreviewSkinnedEnabledChanged = { [weak self] on in
    DispatchQueue.main.async {
        self?.setSkinnedUI(on: on)
    }
}

let togglesRow = NSStackView(views: [skinnedCheck, testPoseCheck, cullingCheck])
togglesRow.orientation = .horizontal
togglesRow.spacing = 12
togglesRow.distribution = .fill
togglesRow.alignment = .centerY

@objc private func onSkinnedToggled() {
    let on = (skinnedCheck.state == .on)
    tools.setFbxPreviewSkinnedEnabled(on)
    tools.enqueue(.fbxPreviewSkinnedEnabledCommit)
    statusLabel.stringValue = on ? "Skinned preview enabled." : "Skinned preview disabled."
}
```

### 修改后

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorFbxImportPanelView_macOS.swift
// 函数: 属性区 / buildUI() / onSkeletonEditableToggled() / setSkeletonEditableUI(on:)
// 作用: 修改后 macOS 面板新增 Skeleton Editable，并把 toggle 区拆成两行，分别表达 mesh skinning 与 skeleton edit
private let skinnedCheck = NSButton(checkboxWithTitle: "Skinned Preview", target: nil, action: nil)
private let skeletonEditableCheck = NSButton(checkboxWithTitle: "Skeleton Editable", target: nil, action: nil)
private let testPoseCheck = NSButton(checkboxWithTitle: "Test Pose (auto rotate)", target: nil, action: nil)
private let cullingCheck = NSButton(checkboxWithTitle: "Backface Culling", target: nil, action: nil)

tools.onFbxPreviewSkinnedEnabledChanged = { [weak self] on in
    DispatchQueue.main.async {
        self?.setSkinnedUI(on: on)
    }
}
tools.onFbxPreviewSkeletonEditableEnabledChanged = { [weak self] on in
    DispatchQueue.main.async {
        self?.setSkeletonEditableUI(on: on)
    }
}

let previewToggleRow = NSStackView(views: [skinnedCheck, skeletonEditableCheck])
previewToggleRow.orientation = .horizontal
previewToggleRow.spacing = 12
previewToggleRow.distribution = .fill
previewToggleRow.alignment = .centerY

let behaviorToggleRow = NSStackView(views: [testPoseCheck, cullingCheck])
behaviorToggleRow.orientation = .horizontal
behaviorToggleRow.spacing = 12
behaviorToggleRow.distribution = .fill
behaviorToggleRow.alignment = .centerY

let togglesStack = NSStackView(views: [previewToggleRow, behaviorToggleRow])
togglesStack.orientation = .vertical
togglesStack.spacing = 6
togglesStack.alignment = .leading

@objc private func onSkeletonEditableToggled() {
    let on = (skeletonEditableCheck.state == .on)
    tools.setFbxPreviewSkeletonEditableEnabled(on)
    tools.enqueue(.fbxPreviewSkeletonEditableEnabledCommit)
    statusLabel.stringValue = on ? "Skeleton editing enabled." : "Skeleton editing disabled."
}

private func setSkeletonEditableUI(on: Bool) {
    skeletonEditableCheck.state = on ? .on : .off
}
```

## 修改 4：在 iOS FBX 面板中同步新增 `Skeleton Editable`

### 修改前

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/UI/iOS/MotionEditorFbxImportPanelView_iOS.swift
// 函数: 属性区 / buildUI() / onSkinnedToggled()
// 作用: 修改前 iOS 面板只有 Skinned Preview，没有独立骨骼编辑开关
private let skinnedLabel = UILabel()
private let skinnedSwitch = UISwitch()
private let testPoseLabel = UILabel()
private let testPoseSwitch = UISwitch()

tools.onFbxPreviewSkinnedEnabledChanged = { [weak self] on in
    DispatchQueue.main.async {
        self?.setSkinnedUI(on: on)
    }
}

let skinnedRow = UIStackView(arrangedSubviews: [skinnedLabel, skinnedSwitch])
stack.insertArrangedSubview(skinnedRow, at: 3)
stack.insertArrangedSubview(testPoseRow, at: 4)

@objc private func onSkinnedToggled() {
    let on = skinnedSwitch.isOn
    tools.setFbxPreviewSkinnedEnabled(on)
    tools.enqueue(.fbxPreviewSkinnedEnabledCommit)
    statusLabel.text = on ? "Skinned preview enabled." : "Skinned preview disabled."
}
```

### 修改后

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/UI/iOS/MotionEditorFbxImportPanelView_iOS.swift
// 函数: 属性区 / buildUI() / onSkeletonEditableToggled() / setSkeletonEditableUI(on:)
// 作用: 修改后 iOS 面板也补齐 Skeleton Editable，保证两端 UI 语义一致
private let skinnedLabel = UILabel()
private let skinnedSwitch = UISwitch()
private let skeletonEditableLabel = UILabel()
private let skeletonEditableSwitch = UISwitch()
private let testPoseLabel = UILabel()
private let testPoseSwitch = UISwitch()

tools.onFbxPreviewSkinnedEnabledChanged = { [weak self] on in
    DispatchQueue.main.async {
        self?.setSkinnedUI(on: on)
    }
}
tools.onFbxPreviewSkeletonEditableEnabledChanged = { [weak self] on in
    DispatchQueue.main.async {
        self?.setSkeletonEditableUI(on: on)
    }
}

skeletonEditableLabel.text = "Skeleton Editable"
skeletonEditableLabel.font = .systemFont(ofSize: 12, weight: .semibold)
skeletonEditableSwitch.addTarget(self, action: #selector(onSkeletonEditableToggled), for: .valueChanged)

let skeletonEditableRow = UIStackView(arrangedSubviews: [skeletonEditableLabel, skeletonEditableSwitch])
skeletonEditableRow.axis = .horizontal
skeletonEditableRow.spacing = 10
skeletonEditableRow.alignment = .center

stack.insertArrangedSubview(skinnedRow, at: 3)
stack.insertArrangedSubview(skeletonEditableRow, at: 4)
stack.insertArrangedSubview(testPoseRow, at: 5)

@objc private func onSkeletonEditableToggled() {
    let on = skeletonEditableSwitch.isOn
    tools.setFbxPreviewSkeletonEditableEnabled(on)
    tools.enqueue(.fbxPreviewSkeletonEditableEnabledCommit)
    statusLabel.text = on ? "Skeleton editing enabled." : "Skeleton editing disabled."
}

private func setSkeletonEditableUI(on: Bool) {
    skeletonEditableSwitch.isOn = on
}
```

## 修改 5：在 runtime 中拆分 mesh skinning gate 与 skeleton editing gate

### 修改前

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: activePreviewSkinningEnabled()
// 作用: 修改前一个 helper 同时承担 mesh skinning 与 skeleton editing 的开关语义
private func activePreviewSkinningEnabled() -> Bool {
    switch activePreviewSource {
    case .glb:
        return true
    case .fbx:
        return fbxPreviewSkinnedEnabled
    }
}
```

### 修改后

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: activePreviewMeshSkinningEnabled() / activePreviewSkeletonEditingEnabled()
// 作用: 修改后 mesh 是否蒙皮、骨骼是否可编辑使用两个 helper 分开判定
private func activePreviewMeshSkinningEnabled() -> Bool {
    switch activePreviewSource {
    case .glb:
        return true
    case .fbx:
        return fbxPreviewSkinnedEnabled
    }
}

private func activePreviewSkeletonEditingEnabled() -> Bool {
    switch activePreviewSource {
    case .glb:
        return true
    case .fbx:
        return fbxPreviewSkeletonEditableEnabled
    }
}
```

### 说明

- `GLB` 保持原来的默认语义：始终允许骨骼编辑
- `FBX` 则正式拆成：
  - `activePreviewMeshSkinningEnabled()`
  - `activePreviewSkeletonEditingEnabled()`

## 修改 6：把编辑链路改成只看 `Skeleton Editable`

### 修改前

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: tick(ctx:)
// 作用: 修改前 activePreviewEditActive 直接挂在 skinned preview 上；只要 mesh 不蒙皮，骨骼编辑链路就整体关闭
let activePreviewEditActive: Bool = {
    guard activePreviewSkinningEnabled(),
          let resource = activePreviewMeshResource,
          activeSelectedSkin != nil,
          activeGizmoController.ensureSkeletonLoadedIfNeeded(
            assets: ctx.assets,
            resource: resource
          ) != nil
    else {
        activeGizmoController.clearLoadedSkeletonCache()
        return false
    }
    _ = activeGizmoController.ensureSkeletonLinesLoadedIfNeeded(
        assets: ctx.assets,
        resource: resource
    )
    activeGizmoController.ensureEditPoseCaches()
    if activeGizmoController.paletteJointMatricesModel == nil {
        _ = activeGizmoController.rebuildPalette()
    }
    return true
}()
```

### 修改后

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: tick(ctx:)
// 作用: 修改后 activePreviewEditActive 改为只看 skeleton editable；关闭编辑时同时清掉 hover/drag/hotAxis 等临时交互态
let activePreviewEditActive: Bool = {
    guard activePreviewSkeletonEditingEnabled(),
          let resource = activePreviewMeshResource,
          activeSelectedSkin != nil,
          activeGizmoController.ensureSkeletonLoadedIfNeeded(
            assets: ctx.assets,
            resource: resource
          ) != nil
    else {
        activeGizmoController.clearLoadedSkeletonCache()
        return false
    }
    _ = activeGizmoController.ensureSkeletonLinesLoadedIfNeeded(
        assets: ctx.assets,
        resource: resource
    )
    activeGizmoController.ensureEditPoseCaches()
    if activeGizmoController.paletteJointMatricesModel == nil {
        _ = activeGizmoController.rebuildPalette()
    }
    return true
}()

if !activePreviewEditActive {
    hoveredChildJointIndex = nil
    panelDragState = nil
    ringDragState = nil
    ringHotAxis = nil
#if DEBUG
    activeGizmoController.debugRingDragActive = false
#endif
}
```

### 修改后：补齐 slider / gizmo 事件保护

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: tick(ctx:) -> gizmoSliderBegan / gizmoSliderChanged / gizmoSliderEnded
// 作用: 修改后 slider 驱动的姿态编辑必须经过 activePreviewEditActive，避免在 Skeleton Editable 关闭时仍写 pose
case .gizmoSliderBegan(let axis):
    guard activePreviewEditActive else { break }
    guard let selectedChildJointIndex else { break }
    let gizmoJoint = activeGizmoController.resolveGizmoJointIndex(selectedChild: selectedChildJointIndex)
    let axisLocal = activeGizmoController.axisLocalForStart(
        axis: axis,
        jointIndex: gizmoJoint,
        viewMatrix: orbitRig.viewMatrix,
        modelMatrix: activeGizmoModelMatrix
    )
    panelDragState = PanelDragState(
        jointIndex: gizmoJoint,
        axis: axis,
        axisLocal: axisLocal,
        appliedAngleRad: 0
    )

case .gizmoSliderChanged(let axis, let valueDeg):
    guard activePreviewEditActive else {
        panelDragState = nil
        break
    }
    guard var st = panelDragState, st.axis == axis else { break }
    let targetRad = valueDeg * (Float.pi / 180)
    let deltaApply = targetRad - st.appliedAngleRad
    if abs(deltaApply) > 1e-7 {
        activeGizmoController.applyRotationDelta(
            jointIndex: st.jointIndex,
            axisLocal: st.axisLocal,
            deltaAngleRad: deltaApply
        )
        st.appliedAngleRad = targetRad
        panelDragState = st
    }

case .gizmoSliderEnded(let axis):
    guard activePreviewEditActive else {
        panelDragState = nil
        break
    }
    if let st = panelDragState, st.axis == axis {
        panelDragState = nil
        suppressPickOneFrame = true
    }
```

## 修改 7：runtime 接入新的 commit event

### 修改前

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: tick(ctx:) -> tool event consume
// 作用: 修改前 runtime 只能消费 skinned preview commit，不能接收 skeleton editable 状态
case .fbxPreviewSkinnedEnabledCommit:
    fbxPreviewSkinnedEnabled = ctx.tools.getFbxPreviewSkinnedEnabled()
    fbxPosePersistenceDiagLastSummary = nil

case .fbxPreviewAutoTestPoseEnabledCommit:
    fbxPreviewAutoTestPoseEnabled = ctx.tools.getFbxPreviewAutoTestPoseEnabled()
    fbxPosePersistenceDiagLastSummary = nil
```

### 修改后

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: tick(ctx:) -> tool event consume
// 作用: 修改后 runtime 能接收 skeleton editable commit，并同步重置相关诊断摘要缓存
case .fbxPreviewSkinnedEnabledCommit:
    fbxPreviewSkinnedEnabled = ctx.tools.getFbxPreviewSkinnedEnabled()
    fbxPosePersistenceDiagLastSummary = nil

case .fbxPreviewSkeletonEditableEnabledCommit:
    fbxPreviewSkeletonEditableEnabled = ctx.tools.getFbxPreviewSkeletonEditableEnabled()
    fbxPosePersistenceDiagLastSummary = nil
    previewOwnerDiagLastSummary = nil
    crossSourceJointDiagLastSummary = nil

case .fbxPreviewAutoTestPoseEnabledCommit:
    fbxPreviewAutoTestPoseEnabled = ctx.tools.getFbxPreviewAutoTestPoseEnabled()
    fbxPosePersistenceDiagLastSummary = nil
```

## 修改 8：渲染链路与测试姿态调试绘制按新语义重新收口

### 修改前

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: makeFrame(...)
// 作用: 修改前 skeleton overlay 与 mesh skinning 共用 activePreviewSkinningEnabled()；Test Pose 轴高亮和 rotation arm 也都绑在 skinned preview 上
let activePreviewSkeletonRenderActive: Bool = {
    guard activePreviewSkinningEnabled(),
          let selected = activePreviewMeshResource,
          runtimeMeshSkinning(for: selected, assets: assets) != nil else { return false }
    return true
}()

let skinningEnabled = activePreviewSkinningEnabled()

items.append(
    RenderItem(
        mesh: resource,
        skinningMode: (skinningEnabled && hasSkinning) ? .restPose : .none,
        jointMatricesModel: palette,
        debugDrawSkeleton: skeletonOnItem
    )
)

guard activePreviewSource == .fbx,
      activeCharacterRenderActive,
      fbxPreviewSkinnedEnabled,
      fbxPreviewAutoTestPoseEnabled else { return [] }
```

### 修改后

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// 函数: makeFrame(...)
// 作用: 修改后 skeleton overlay 与 mesh skinning 分别走不同 gate；axis highlight 只要求 skeleton editable，rotation arm 仍要求 mesh skinned，避免误导
let activePreviewSkeletonRenderActive: Bool = {
    guard activePreviewSkeletonEditingEnabled(),
          let selected = activePreviewMeshResource,
          runtimeMeshSkinning(for: selected, assets: assets) != nil else { return false }
    return true
}()

let skinningEnabled = activePreviewMeshSkinningEnabled()

items.append(
    RenderItem(
        mesh: resource,
        skinningMode: (skinningEnabled && hasSkinning) ? .restPose : .none,
        jointMatricesModel: palette,
        debugDrawSkeleton: skeletonOnItem
    )
)

let fbxTestPoseAxisHighlightWorld: [RenderLineVertex] = {
    guard activePreviewSource == .fbx,
          activeCharacterRenderActive,
          fbxPreviewSkeletonEditableEnabled,
          fbxPreviewAutoTestPoseEnabled else { return [] }
    // ... 轴高亮仍可显示，用于说明骨骼当前被自动旋转 ...
}()

let fbxTestPoseRotationArmWorld: [RenderLineVertex] = {
    guard activePreviewSource == .fbx,
          activeCharacterRenderActive,
          fbxPreviewSkeletonEditableEnabled,
          fbxPreviewSkinnedEnabled,
          fbxPreviewAutoTestPoseEnabled else { return [] }
    // ... rotation arm 继续要求 mesh 真正参与蒙皮，避免在 rigid mesh 上产生误导 ...
}()

let skeletonPrimaryWorld =
    (activePreviewSkeletonEditingEnabled() && !activePreviewSkeletonRenderActive)
    ? activeCharacterSkeletonLinesWorld
    : []
```

### 说明

- `RenderItem.skinningMode` 现在只受 `Skinned Preview` 控制
- `debugDrawSkeleton / picking / gizmo / panel edit` 现在只受 `Skeleton Editable` 控制
- `Test Pose` 轴高亮允许在 rigid mesh 下继续显示骨骼旋转
- `rotation arm` 仍要求 mesh 真正走蒙皮，避免 debug 线暗示“mesh 已变形”

## 验证结果

### 1. `ReadLints`

本次改动文件执行 `ReadLints` 后，没有新增 linter 错误。

### 2. `xcodebuild`

```bash
# 文件路径: shell command
# 函数: xcodebuild
# 作用: 验证本次 Swift 改动没有引入新的编译错误；构建产物写到仓库内 .build/DerivedData
DEVELOPER_DIR="/Applications/Xcode.app/Contents/Developer" \
xcodebuild -project "GameEngine_Ver_1.xcodeproj" \
  -scheme "GameEngine_Ver_1" \
  -configuration Debug \
  -derivedDataPath ".build/DerivedData" \
  build
```

关键输出摘录：

```bash
# 文件路径: xcodebuild output
# 函数: CompileMetalFile / build
# 作用: 结果显示本次修改没有引入新的 Swift 编译错误，构建仍停在既有 Metal Toolchain 环境问题
CompileMetalFile .../GameEngine_Ver_1/SharedHost/Rendering/Shaders.metal
error: error: cannot execute tool 'metal' due to missing Metal Toolchain; use: xcodebuild -downloadComponent MetalToolchain
** BUILD FAILED **
```

结论：

- 本次改动没有出现新的 Swift 编译错误
- 构建失败原因仍然是之前已知的环境问题：`missing Metal Toolchain`

## 修改后的预期行为

- `FBX: Skinned Preview=off, Skeleton Editable=on`
  - mesh 保持 rigid
  - skeleton overlay / picking / gizmo / slider edit 仍可用

- `FBX: Skinned Preview=on, Skeleton Editable=on`
  - mesh 参与蒙皮
  - skeleton overlay / picking / gizmo / slider edit 全部可用

- `FBX: Skinned Preview=off, Skeleton Editable=off`
  - mesh 保持 rigid
  - skeleton overlay / picking / gizmo / slider edit 不可用

## 总结

这次修改把 `FBX` 预览里的两条语义正式拆开了：

- `Skinned Preview` 负责“mesh 是否跟着骨骼变形”
- `Skeleton Editable` 负责“骨骼能不能看、能不能选、能不能编辑”

这样 `FBX` 的行为边界就和 `GLB` 更一致，也更符合 `MotionEditor` 里“character 级骨骼编辑”和“mesh 显示方式”分离的长期目标。
