---
name: motioneditor-gizmo-jitter-hardening
overview: 在现有“锁定frame避免反馈回路”的基础上，补齐未实现的多道防线：拖拽配置快照冻结、角度求解稳健化、拖拽期间的状态解耦、以及DEBUG回归护栏。
todos:
  - id: B-robust-angle
    content: 在 `MotionEditorSkeletonGizmoController.gizmoAngleAtPointer` 中加入 ray-plane intersection 优先策略与近平行/奇异点退化保护，退化时返回 nil
    status: pending
  - id: C-decouple-inputs
    content: 拖拽期间屏蔽 panel slider 事件与其它可能写同一姿态的输入源，确保 ring drag 独占编辑通路
    status: pending
  - id: D-debug-guardrails
    content: 增加 DEBUG 回归护栏：拖拽期间调用 live-frame angle API 直接 assertionFailure/告警；维护 debugRingDragActive 标志位
    status: pending
  - id: E-validate
    content: 用现有 `[MotionEditor.GizmoDrag]` 日志与“拖拽中途切换配置”场景做验证，确认无反向 delta 翻转与无突变
    status: pending
isProject: false
---

## 目标

- **彻底免疫** gizmo 环拖拽旋转时的抖动：不仅修复当前反馈回路，还要对“拖拽中途切换配置/几何退化/未来回归”提供机制级防护。
- 改动范围限定在 Swift 运行时代码；不改 `.md` 记录文件。

## 现状基线（用于对照）

- `MotionEditorPhase1Runtime.tick(ctx:)` 每帧都会把 `gizmoController.facingMode/targetJoint/fixedSize...` 从 `ctx.tools` 写回（即使正在拖拽）。

```78:84:/Users/shaun/Library/Mobile Documents/com~apple~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
        // Defaults (align with Nier2B viewer).
        gizmoController.dragMode = .delta
        gizmoController.targetJoint = .parent
        gizmoController.facingMode = ctx.tools.getGizmoFacingMode()
        gizmoController.snapStepDeg = 15.0
        gizmoController.fixedSizeEnabled = ctx.tools.getGizmoFixedSizeEnabled()
        gizmoController.fixedDiameterPx = ctx.tools.getGizmoFixedDiameterPx()
```

- ring dragging 当前仍在用 **live frame** 角度驱动（`jointIndex` 版本），这正是反馈回路产生的入口。

```151:205:/Users/shaun/Library/Mobile Documents/com~apple~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
        if var st = ringDragState {
            ...
            } else if leftIsDown, hasPointer {
                if let angle = gizmoController.gizmoAngleAtPointerPx(
                    ...,
                    jointIndex: st.jointIndex,
                    axis: st.axis
                ) {
                    ...
                }
            }
        }
```

## 设计原则（多道防线落地方式）

- **拖拽期间只读快照**：所有用于“测量/映射/渲染一致性”的参数在 `dragStart` 采样，拖拽中不再从 `ctx.tools` 或关节姿态重算。
- **数学稳健**：优先稳定的射线-平面求交；遇到退化条件（近平行/投影过小）则“本帧不更新角度”。
- **解耦**：拖拽中禁用其它可能改写同一交互状态的输入源（面板 slider/pick/hover）。
- **DEBUG 护栏**：防止未来有人把拖拽驱动又改回 live-frame API。

## 计划改动点

### A) 防线#1补齐：拖拽配置快照冻结（facing/target/fixedSize/snap/dragMode）

- 文件：`MotionEditorPhase1Runtime.swift`
  - 扩展 `RingDragState`：加入以下 latched 字段
    - `latchedFacingMode: RenderGizmoFacingMode`
    - `latchedTargetJoint: MotionEditorSkeletonGizmoController.GizmoTargetJoint`
    - `latchedFixedSizeEnabled: Bool`
    - `latchedFixedDiameterPx: Float`
    - 可选：`latchedSnapStepDeg: Float`、`latchedDragMode: GizmoDragMode`（避免拖拽中途切换导致语义突变）
  - `dragStart` 时写入这些快照（来源建议：当前 `gizmoController.*` 或 `ctx.tools.*`）。
  - `tick` 顶部默认写回逻辑改为：
    - **若 `ringDragState != nil`**：将 `gizmoController.*` 设置为 `RingDragState` 的 latched 值（保证渲染与交互一致，用户拖拽中切换 UI 不会把 gizmo 绘制模式切走）。
    - **否则**：沿用现有从 `ctx.tools` 读取。

### B) 防线#2：角度求解稳健化（ray-plane 优先 + 退化拒绝更新）

- 文件：`MotionEditorSkeletonGizmoController.swift`
  - 在 `gizmoAngleAtPointer(ray:frame:axis:)` 中改为：
    - **优先** ray-plane intersection：
      - 平面：过 `frame.center`，法线 `normal`（`axis` 对应 `frame.x/y/z`）
      - 若 `abs(dot(rd, normal)) < eps` 或交点 `t < 0`：进入 fallback
    - fallback：保留当前“最近点投影”或直接返回 `nil`（推荐：近平行时返回 `nil`，避免随机解）
    - 对 `vPlane` 长度阈值继续保留（`len2 < threshold` 返回 `nil`）。
- 文件：`MotionEditorPhase1Runtime.swift`
  - 拖拽 tick 中，若 `gizmoAngleAtPointer...` 返回 `nil`：**不更新 `prevAngle/accum/applied`**（现在 `if let angle { ... }` 已天然满足）。

### C) 防线#3：拖拽期间输入/状态解耦（避免串扰）

- 文件：`MotionEditorPhase1Runtime.swift`
  - 当 `ringDragState != nil` 时：
    - 忽略/屏蔽 `ctx.tools.drainEvents()` 里与 gizmo 旋转相关的 slider 事件（避免 ring drag 与 panel drag 同时写同一个 `cachedExtraLocalRot`）。
    - 明确不更新 `ringHotAxis`（现有结构已在 else 分支才计算，但建议加断言/注释式约束以防未来改动）。
  - 当 `panelDragState != nil` 时：
    - 保持禁止启动 ring drag（现有条件已做），并可将“ringHotAxis 计算”也冻结。

### D) 防线#4：DEBUG 回归护栏（硬性防止再走 live-frame）

- 文件：`MotionEditorSkeletonGizmoController.swift`
  - 增加 `#if DEBUG` 标志位（例如 `debugRingDragActive`），由 runtime 在 `ringDragState != nil` 时置 true。
  - 在 **live-frame** API（`gizmoAngleAtPointerPx(... jointIndex ...)`）内部增加 `assertionFailure`/告警：
    - 若 `debugRingDragActive == true`，提示必须使用 latched-frame API。
- 文件：`MotionEditorPhase1Runtime.swift`
  - drag begin/end 时维护上述 debug 标志。
  - 可选：当 `ringDragState != nil` 且用户切换了 `ctx.tools.getGizmoFacingMode()` 等，与 `latchedFacingMode` 不一致时，打印一次告警（说明“拖拽中途切换被冻结到松手才生效”）。

## 验证方式（不依赖肉眼猜）

- 复用现有 `[MotionEditor.GizmoDrag]` 日志：
  - 修复后应满足：在拖拽中 **不会出现** `angleLive` 两值来回跳导致的正负 `delta` 成对出现（因为驱动将改为 latched-frame 角度；同时数学退化会返回 nil 而不是反向 delta）。
- 交互一致性：拖拽中切换 facing/local、fixedSize 开关，不应导致 gizmo 绘制或拖拽映射突变；松手后才生效。

