---
name: thirdperson_heading_from_yaw
overview: 在 third-person 下改用 `thirdRig.yawRad` 生成稳定的水平 heading（投影到 world XY）来驱动移动基向量与模型朝向目标，消除 A/D 横移导致的 forwardXY 漂移与模型朝向变化；保留 A/B 切换与现有 turn-rate 平滑逻辑，并更新调试日志字段以验证修复。
todos:
  - id: replace-forwardxy-with-yaw-heading
    content: 在 `Nier2BScene.updateThirdPerson` 的 fixed-step 循环中，用 `thirdRig.yawRad` 生成 headingForwardXY/headingRightXY，替换 pivot-eye 投影 forwardXY/rightXY 的用途。
    status: pending
  - id: align-movement-basis
    content: 将 `motor.step` 的 basis 改为 headingRightXY/headingForwardXY，确保移动方向与朝向一致并消除横移导致的 forward 漂移。
    status: pending
  - id: update-facing-desired
    content: 按 A/B 模式更新 `desired` 来源：B=headingForwardXY；A=有输入时 headingForwardXY、无输入时 velocity（投影）。
    status: pending
  - id: update-facing-debug-log
    content: 更新 `[ThirdFacingDbg]`：新增/替换为 headingYawDeg/headingForwardYawDeg，验证 A/D 横移时 heading 不漂移。
    status: pending
  - id: write-commit-record
    content: 按 date 时间戳新增 commit_records 记录本次修复（before/after 代码块 + 路径/函数名/注释）。
    status: pending
isProject: false
---

# ThirdPerson 做法1：用相机 yaw 生成稳定 heading（修复 A/D 导致朝向漂移）

## 问题回顾（从日志推断）

- 当前 `forwardXY` 来自 `pivot - eye` 的投影（视线方向）：横移时 pivot 在动、eye 弹簧滞后，导致该方向在 XY 上旋转，从而模型朝向跟着变。
- 做法1的目标：用 `**thirdRig.yawRad**` 直接生成“相机水平朝向 heading”，避免 spring/lag 引入的额外旋转。

## 改动文件

- `[GameEngine_Ver_1/Runtime/Nier2BScene.swift](GameEngine_Ver_1/Runtime/Nier2BScene.swift)`

## 实现要点

### 1) 新增 yaw-based heading 计算（替代 pivot-eye forwardXY）

在 `updateThirdPerson(input:dt:)` 里，在 fixed-step 循环每个 tick 计算：

- `worldUp = (0,0,1)`
- `qYaw = quat(angle: thirdRig.yawRad, axis: worldUp)`
- `headingForwardXY = normalize(qYaw.act((0,1,0)))`（+Y 是 forward 约定）
- `headingRightXY = normalize(cross(headingForwardXY, worldUp))`（RH：right = forward×up）

并用它们替代现有的：

- `forwardXY`（当前是 `pivot - eye` 投影）
- `rightXY`

### 2) 移动基向量改用 heading（建议一起改，保证移动与朝向一致）

- `motor.step(moveInput:basisRight:basisForward:dt:)` 的 `basisRight/basisForward` 改为 `headingRightXY/headingForwardXY`
- 这样 W 永远是“相机 yaw 的前方投影”，A/D 纯横移不改变 heading，自然不会引入朝向漂移。

### 3) 朝向策略 A/B 保留，但 `desired` 来源更新

保持现有 `ThirdFacingMode` 与 Y(16) 切换不变，只改 `desired` 的来源：

- **方案B（cameraProjected）**：`desired = headingForwardXY`
- **方案A（moveDirection，当前约定）**：
  - 有输入：`desired = headingForwardXY`（你之前要求“移动时就用 forwardXY”，这里 forwardXY 指 heading）
  - 无输入但滑行：`desired = motor.velocity`（投影到 XY）

> yaw-only + turn-rate clamp 的旋转方式保持不变。

### 4) 退化与缓存处理

- yaw-based heading 不会出现“相机在 pivot 正上/下导致投影退化”的问题，因此可以 **移除/不再依赖** `cachedMoveForwardXY` 在 third-person 的用途（可保留字段给 orbit 箭头键逻辑使用）。

### 5) 更新调试日志（验证修复）

你已加 `[ThirdFacingDbg]`，需要把日志里的 `fYawDeg`（当前来自 pivot-eye forwardXY）替换/新增为：

- `headingYawDeg = thirdRig.yawRad * 180/pi`
- `headingForwardYawDeg = atan2(headingForwardXY.x, headingForwardXY.y) * 180/pi`（应与 headingYawDeg 一致）

并保留 `curYawDeg/desiredYawDeg/deltaYawDeg/maxDeltaDeg`，用于确认：

- A/D 横移时 `headingYawDeg` 不变
- `desiredYawDeg` 不再漂移
- 模型朝向不再被横移带动

## 验收点

- third-person 默认方案A（moveDirection）下：
  - 按 A/D 横移：模型朝向保持（只要 yaw 不变）。
  - 移动鼠标改变 yaw：模型朝向随 yaw 平滑变化。
- 切到方案B：模型始终跟随 yaw 方向（与是否移动无关）。
- `[ThirdFacingDbg]` 中 heading 相关角度在 A/D 横移时保持稳定。

## 记录

- 完成后新增 `commit_records/<timestamp>_thirdperson_heading_from_yaw_fix_strafe_facing.md`，包含：
  - before：pivot-eye 投影 forwardXY 作为基向量/朝向目标
  - after：yaw-based headingForwardXY/headingRightXY
  - 日志字段变更与验证方式

