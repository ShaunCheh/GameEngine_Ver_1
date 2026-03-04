20260304_155506_poseasset_schemeD_motioneditor_pose_save_load_ui

## Summary

- **目标**：实现“保存姿势（Pose）”的最小闭环：保存/列举/加载/删除，并且加载后可继续编辑（不跳变）。\n
- **核心数据**：以每 joint 的 `extraLocalRot`（`simd_quatf`）作为姿势资产的 SSOT，而不是直接保存 skin palette。\n
- **落盘策略**：方案D——新增跨 Game/MotionEditor 可复用的 `PoseAsset(JSON)` + `AppSupportPoseStore`（Application Support 目录）。\n
- **MotionEditor 接入**：在 iOS/macOS Gizmo 面板新增 Pose UI（Save/Refresh/Load/Delete + 状态提示），通过 `MotionEditorToolEvent` 事件队列驱动 `MotionEditorPhase1Runtime` 执行存取。\n

## 变更文件

- **新增**
  - `GameEngine_Ver_1/SharedHost/Pose/PoseAsset.swift`
  - `GameEngine_Ver_1/SharedHost/Pose/PoseStore.swift`
  - `GameEngine_Ver_1/SharedHost/Pose/AppSupportPoseStore.swift`
- **修改**
  - `GameEngine_Ver_1/MotionEditorApp/Runtime/SkeletonEditing/MotionEditorSkeletonGizmoController.swift`
  - `GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift`
  - `GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolEvents.swift`
  - `GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolState.swift`
  - `GameEngine_Ver_1/MotionEditorApp/UI/iOS/MotionEditorGizmoPanelView_iOS.swift`
  - `GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorGizmoPanelView_macOS.swift`

---

## 1) 新增 PoseAsset（方案D：跨模块姿势资产数据契约）

### Before

```swift
// Path: GameEngine_Ver_1/SharedHost/Pose/PoseAsset.swift
// Type: (N/A)
// Function: (N/A)
// Before: 文件不存在；工程内没有统一的 PoseAsset 数据结构。
// Before: File did not exist.
```

### After

```swift
// Path: GameEngine_Ver_1/SharedHost/Pose/PoseAsset.swift
// Type: PoseAsset / Quat4f
// Purpose:
// - Quat4f：把 simd_quatf 变成可 Codable 的 (x,y,z,w)
// - PoseAsset：保存 skeleton 身份信息 + extraLocalRot[]（每 joint 的额外本地旋转）
import Foundation
import simd

struct Quat4f: Codable, Equatable {
    var x: Float; var y: Float; var z: Float; var w: Float
    init(_ q: simd_quatf) { x = q.imag.x; y = q.imag.y; z = q.imag.z; w = q.real }
    var simdQuat: simd_quatf { simd_normalize(simd_quatf(ix: x, iy: y, iz: z, r: w)) }
}

struct PoseAsset: Codable, Equatable {
    static let currentVersion: Int = 1
    var version: Int
    var id: String
    var name: String
    var createdAtUnixSec: Double
    var skeletonResourceName: String
    var jointCount: Int
    var jointParents: [Int]
    var jointNodes: [Int]
    var extraLocalRot: [Quat4f]
}
```

---

## 2) 新增 AppSupportPoseStore（方案D：设备本地落盘 + list/load/delete）

### Before

```swift
// Path: GameEngine_Ver_1/SharedHost/Pose/AppSupportPoseStore.swift
// Type: (N/A)
// Function: (N/A)
// Before: 文件不存在；没有统一的 PoseStore 落盘实现。
// Before: File did not exist.
```

### After

```swift
// Path: GameEngine_Ver_1/SharedHost/Pose/AppSupportPoseStore.swift
// Type: AppSupportPoseStore
// Function: save(_:), load(id:), list(skeletonResourceName:), delete(id:)
// Purpose:
// - 使用 Application Support/GameEngine_Ver_1/poses/ 目录保存 JSON
// - 文件名包含时间戳/资源名/pose名/id，便于人类浏览与排序
final class AppSupportPoseStore: PoseStore {
    func save(_ pose: PoseAsset) -> Result<URL, PoseStoreError> { /* ... */ }
    func load(id: String) -> Result<PoseAsset, PoseStoreError> { /* ... */ }
    func list(skeletonResourceName: String?) -> Result<[PoseSummary], PoseStoreError> { /* ... */ }
    func delete(id: String) -> Result<Void, PoseStoreError> { /* ... */ }
}
```

---

## 3) GizmoController 增加 Pose 导入导出（从 extraLocalRot 构建/恢复）

### Before

```swift
// Path: GameEngine_Ver_1/MotionEditorApp/Runtime/SkeletonEditing/MotionEditorSkeletonGizmoController.swift
// Type: MotionEditorSkeletonGizmoController
// Function: (N/A)
// Purpose:
// - 只有 cachedExtraLocalRot + rebuildPalette，不提供“导出/导入姿势资产”的 API
import CoreGraphics
import simd

final class MotionEditorSkeletonGizmoController {
    private var cachedExtraLocalRot: [simd_quatf]? = nil
    private(set) var paletteJointMatricesModel: [simd_float4x4]? = nil
    // ...
}
```

### After

```swift
// Path: GameEngine_Ver_1/MotionEditorApp/Runtime/SkeletonEditing/MotionEditorSkeletonGizmoController.swift
// Type: MotionEditorSkeletonGizmoController
// Function: exportPoseAsset(resourceName:name:), importPoseAsset(_:resourceName:)
// Purpose:
// - export: 把 cachedExtraLocalRot[] + skeleton parents/nodes 打包为 PoseAsset(JSON)
// - import: 校验 skeleton 身份（resourceName/jointCount/jointParents）后写回 cachedExtraLocalRot 并 rebuildPalette
import Foundation
import CoreGraphics
import simd

func exportPoseAsset(resourceName: String, name: String?) -> PoseAsset? {
    let poseName = (name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    // ...
}

func importPoseAsset(_ pose: PoseAsset, resourceName: String) -> Result<Void, PoseStoreError> {
    // 校验不匹配直接失败，避免把错误 skeleton 的 pose 应用到当前骨架
    // 成功后写 cachedExtraLocalRot 并 rebuildPalette()
}
```

---

## 4) ToolEvent/ToolState 扩展：让面板能驱动保存/加载流程

### Before

```swift
// Path: GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolEvents.swift
// Type: MotionEditorToolEvent
// Purpose: 仅有 gizmo slider 事件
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
// Purpose: 增加 Pose 事件（保存/刷新/加载/删除），通过工具事件队列交给 runtime 处理
enum MotionEditorToolEvent: Equatable {
    case gizmoSliderBegan(axis: MotionEditorGizmoAxis)
    case gizmoSliderChanged(axis: MotionEditorGizmoAxis, valueDeg: Float)
    case gizmoSliderEnded(axis: MotionEditorGizmoAxis)

    case poseRefreshList
    case poseSave(name: String)
    case poseLoad(id: String)
    case poseDelete(id: String)
}
```

---

## 5) MotionEditorPhase1Runtime：消费 Pose 事件并通过 PoseStore 落盘/加载

### Before

```swift
// Path: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Type: MotionEditorPhase1Runtime
// Function: tick(ctx:)
// Purpose: 只消费 gizmoSlider 事件；没有 poseStore/list/save/load/delete
// Consume native panel events (slider-driven rotation edits).
let toolEvents = ctx.tools.drainEvents()
```

### After

```swift
// Path: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Type: MotionEditorPhase1Runtime
// Function: tick(ctx:)
// Purpose:
// - 维护 poseStore（AppSupport）
// - 初始化/刷新 pose 列表
// - 响应 Save/Load/Delete 并写入 ToolState 的 statusMessage
private let poseStore: PoseStore = AppSupportPoseStore()

// Consume native panel events (slider-driven rotation edits + pose actions).
let toolEvents = ctx.tools.drainEvents()

// Initialize pose list once when the editor starts ticking.
if !didInitPoseList {
    didInitPoseList = true
    refreshPoseListUI(tools: ctx.tools, skeletonResourceName: "fbx-nier")
}

// Events:
// - .poseSave: exportPoseAsset -> poseStore.save -> refresh list
// - .poseLoad: poseStore.load -> importPoseAsset
// - .poseDelete: poseStore.delete -> refresh list
```

---

## 6) iOS/macOS 面板新增 Pose UI（按钮 + 列表 + 状态）

### Before

```swift
// Path: GameEngine_Ver_1/MotionEditorApp/UI/iOS/MotionEditorGizmoPanelView_iOS.swift
// Type: MotionEditorGizmoPanelView_iOS
// Function: buildUI()
// Purpose: 只有 Gizmo 相关控制项，没有 Pose 区域
```

### After（要点）

```swift
// Path: GameEngine_Ver_1/MotionEditorApp/UI/iOS/MotionEditorGizmoPanelView_iOS.swift
// Type: MotionEditorGizmoPanelView_iOS
// Function: onPoseSaveTapped/onPoseLoadTapped/onPoseDeleteTapped/onPoseRefreshTapped
// Purpose: UI 侧只 enqueue ToolEvent，实际 IO 在 runtime 执行
tools.enqueue(.poseSave(name: name))
tools.enqueue(.poseRefreshList)
tools.enqueue(.poseLoad(id: id))
tools.enqueue(.poseDelete(id: id))
```

```swift
// Path: GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorGizmoPanelView_macOS.swift
// Type: MotionEditorGizmoPanelView_macOS
// Function: onPoseSaveTapped/onPoseLoadTapped/onPoseDeleteTapped/onPoseRefreshTapped
// Purpose: 同 iOS，按钮事件 enqueue ToolEvent
```

---

## Test plan（手动）

- 进入 MotionEditor（iOS/macOS 均可）。\n
- 调整一个骨骼关节（gizmo ring 或 slider）。\n
- 在 Pose 区输入名字（可空）并点 Save：应显示 `Saved: <name/id>`。\n
- 点 Refresh：列表出现新条目。\n
- 选中条目点 Load：姿势恢复，并且随后继续拖 gizmo 不跳变（证明保存的是 extraLocalRot）。\n
- 点 Delete：删除后 Refresh，条目消失。\n

