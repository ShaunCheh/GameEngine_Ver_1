---
name: Pose保存资产化计划
overview: 制定“方案D（SharedHost PoseAsset+跨平台存储）+方案C（资产化导出：先以PoseAsset(JSON)为导出目标）”的分阶段实施计划，优先满足可保存/加载并可继续编辑，后续可演进到动画系统。
todos:
  - id: poseasset-contract
    content: 定义 PoseAsset(JSON) 契约：version/资源标识/parents/extraLocalRot(Quat4f) 与校验策略
    status: pending
  - id: pose-io-sharedhost
    content: 实现 SharedHost PoseStore（AppSupport 后端）+ JSON 编解码 + 错误与日志
    status: pending
  - id: motioneditor-ui-hooks
    content: MotionEditor 接入保存/加载：gizmoController 提供 get/set extraLocalRot，面板提供按钮与列表
    status: pending
  - id: game-optional-hook
    content: （可选）Game SkeletonViewer 接入 PoseAsset 加载验证互通
    status: pending
  - id: poseasset-workflow
    content: 完善导入/导出与版本升级策略（方案C v1：JSON PoseAsset）
    status: pending
isProject: false
---

# 保存姿势（方案C+D）分阶段计划

## 目标与边界

- **目标**：在 MotionEditor（优先）与 Game（可选）中，把“当前编辑姿势”保存为可落盘、可列举、可加载、可继续编辑的资产。
- **当前姿势的真实数据形态**：`extraLocalRot[j]`（每个 joint 的额外本地旋转 `simd_quatf`），由 `MotionEditorSkeletonGizmoController`/`Nier2BSkeletonViewerScene` 重建 palette 后渲染。
- **本次确认的默认取向**：
  - **存储范围**：设备本地（Application Support/Documents），跨 Game/MotionEditor 可读取。
  - **资产化导出目标（阶段1）**：先导出/导入 `PoseAsset(JSON)`，暂不做 glTF writer。

## 关键现有落点（接入点）

- MotionEditor 姿势编辑与 palette 构建：`GameEngine_Ver_1/MotionEditorApp/Runtime/SkeletonEditing/MotionEditorSkeletonGizmoController.swift`
  - `cachedExtraLocalRot` + `ensureEditPoseCaches()` + `rebuildPalette()` + `applyRotationDelta/Absolute(...)`
- Game 骨架 Viewer（同模型）：`GameEngine_Ver_1/GameApp/Runtime/Scenes/Nier2BSkeletonViewerScene.swift`
  - `cachedExtraLocalRot` + `ensureEditPoseCaches()` + `rebuildPaletteAndWriteToWorld()`
- Skeleton 身份信息（用于校验 pose 是否适配资源）：`GameEngine_Ver_1/SharedHost/Gltf/GltfSkeletonDebugLoader.swift`（`jointNodes`、`jointParents` 等）

---

## Phase 0：定义 PoseAsset 规范（数据契约冻结）

**产出**：一个稳定的、可版本化的 `PoseAsset`（Codable）JSON 结构。

- **新增模块位置（SharedHost）**：建议新增目录 `GameEngine_Ver_1/SharedHost/Pose/`
- **PoseAsset 字段建议**：
  - `version: Int`（从 1 起）
  - `id: String`（UUID）
  - `name: String`（用户命名，可空）
  - `createdAtUnixSec: Double`（排序/展示）
  - `skeletonResourceName: String`（例如 `fbx-nier`）
  - `jointCount: Int`
  - `jointParents: [Int]`（用于强校验；也可只存 hash，但建议 v1 直接存数组，简单可靠）
  - `jointNodes: [Int]`（可选，但利于诊断）
  - `extraLocalRot: [Quat4f]`，其中 `Quat4f { x,y,z,w: Float }`
- **兼容策略**：加载时若 `jointCount/parents` 不匹配：
  - 默认拒绝（返回错误 + 日志）；后续再做“按 joint name 映射”的高级兼容（因为当前 debug data 未提供 joint names）。

---

## Phase 1：落地方案D（跨平台 PoseIO + 本地存储后端）

**产出**：可在 iOS/macOS 通用调用的保存/加载/列举能力。

- **新增类型（SharedHost/Pose）**：
  - `PoseAsset.swift`：`PoseAsset`、`Quat4f`、基础校验
  - `PoseCodec.swift`：JSON 编解码（`JSONEncoder/JSONDecoder`，固定 date/float 策略）
  - `PoseStore.swift`：协议 `PoseStore`（save/load/list/delete），返回 `Result`/error enum（含 reason：decodeFail、incompatibleSkeleton 等）
  - `AppSupportPoseStore.swift`：默认实现：
    - iOS/macOS：使用 `FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)`
    - 子目录例如：`GameEngine_Ver_1/poses/`
    - 文件名：`<createdAt>_<resource>_<id>.pose.json`（需要 sanitize resource/name）
- **日志策略**：
  - 保存成功：打印 id/name/路径
  - 加载失败：打印失败类型 + 骨架签名对比（jointCount/parentsMismatch）

---

## Phase 2：MotionEditor 接入（最小可用保存/加载）

**产出**：MotionEditor 能保存当前姿势并从列表加载。

- **接入点选择**（两条路，按你现有 UI 形态更自然）：
  - **A（推荐）**：在 `MotionEditorGizmoPanelView_iOS.swift` 与 `MotionEditorGizmoPanelView_macOS.swift` 加“Pose”区块：
    - 输入框：poseName（可选）
    - 按钮：保存 / 刷新列表 / 加载选中 / 删除
  - **B（备选）**：先在 runtime 内绑定一个临时快捷键/菜单项（macOS）验证流程，再回填 UI。
- **数据读写映射**：
  - 从 `MotionEditorSkeletonGizmoController` 提供两个 API：
    - `getExtraLocalRotations() -> [simd_quatf]`（或 `[Quat4f]`）
    - `setExtraLocalRotations(_:)`（写入 `cachedExtraLocalRot` 并 `rebuildPalette()`）
  - 保存时：读取 skeleton debug data（`ensureSkeletonLoadedIfNeeded`）获取 parents/nodes/count，写入 `PoseAsset`。
  - 加载时：校验骨架一致后，写入 extraRot 并重建 palette。

---

## Phase 3：Game（可选）接入与互通验证

**产出**：Game 的 `Nier2BSkeletonViewerScene` 也可读取同一套 PoseAsset（验证跨模块互通）。

- 在 `Nier2BSkeletonViewerScene` 的 `buildOverlayUI` 或 DebugMenu 区增加：
  - “Load Pose”（从 store 列表选一个）
  - （可选）“Save Pose”（若 Game 也允许编辑姿势）
- 关键：复用同一个 `PoseStore`（D 的成果）与同一份 `PoseAsset` 校验逻辑。

---

## Phase 4：方案C（资产化导出 v1）：PoseAsset(JSON) 导出/导入工作流完善

**产出**：把 PoseAsset 当作一种正式资产，形成稳定工作流。

- **导出**：
  - 增加“分享/导出”入口（iOS：ShareSheet；macOS：保存面板）——可后续再做，先保证 AppSupport 可用。
- **导入**：
  - 增加“从文件导入 PoseAsset”的入口（解析 JSON，校验，写入 store）。
- **版本演进**：
  - `version` 升级策略（例如将来加入 `jointNames` 映射、或添加局部位移等）。

---

## Phase 5（后续演进）：从 PoseAsset 走向动画系统 / 单帧 clip

**产出**：Pose 可直接被动画系统消费（不要求 glTF writer）。

- 新增 `SingleFrameClip`（引擎内格式）或在现有动画系统里增加“Pose 作为一个 clip”输入。
- 从 `PoseAsset.extraLocalRot` 生成每 joint 的 local rotation，按当前 skeleton 约定应用到动画评估链路。

---

## 验收清单（每阶段都能独立验证）

- Phase 1：保存后能在 AppSupport 目录看到 JSON；重启 app 后仍可 list/load。
- Phase 2：MotionEditor 保存→加载能恢复姿势；加载后继续拖 gizmo 不跳变（证明保存的是 extraLocalRot 而不是 palette）。
- Phase 3：同一个 PoseAsset 能在 Game 与 MotionEditor 间互通加载（同资源 `fbx-nier`）。

