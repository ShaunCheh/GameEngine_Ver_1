---
name: thirdperson_facing_no_strafe_turn
overview: 按确认要求：third-person 的方案A（moveDirection）不再在纯 A/D 横移时触发模型转向，只在 W/S（moveInput.y!=0）或无输入滑行（velocity）时更新朝向。保留现有 yaw-heading 做法1与调试日志。
todos:
  - id: change-facing-trigger
    content: 在 `Nier2BScene.updateThirdPerson` 中将方案A触发条件改为仅 moveInput.y!=0 才面向 headingForwardXY；纯 A/D 不更新朝向。
    status: pending
  - id: lint
    content: 对 `GameEngine_Ver_1/Runtime/Nier2BScene.swift` 运行 lints，确保无新增错误。
    status: pending
  - id: commit-record
    content: 用 `date` 时间戳新增 `commit_records/<timestamp>_thirdperson_moveDirection_no_strafe_turn.md`，记录 before/after 与验证要点。
    status: pending
isProject: false
---

# ThirdPerson 方案A：A/D 不触发转向

## 目标

- third-person + 方案A（`ThirdFacingMode.moveDirection`）下：
  - **仅按 A/D 横移时**：模型朝向保持不变（不追随相机 heading）。
  - **按 W/S 前后移动时**：模型朝向对齐相机 heading（yaw-based `headingForwardXY`）。
  - **无输入但仍滑行时**：模型朝向对齐速度方向（`motor.velocity` 投影到 XY）。

## 改动文件

- `[GameEngine_Ver_1/Runtime/Nier2BScene.swift](GameEngine_Ver_1/Runtime/Nier2BScene.swift)`

## 实施步骤

- 在 `updateThirdPerson(input:dt:)` 的 facing 逻辑里，将方案A的“移动检测”从：
  - `if moveInput.x != 0 || moveInput.y != 0` 改为 `if moveInput.y != 0`
- 注释更新：明确 A/D 不触发 facing。
- `[ThirdFacingDbg]` 仍保留（日志只在 A/D-only 时触发），用于验证此改动后 `deltaYawDeg` 应长期为 0。
- 修改后对 `Nier2BScene.swift` 跑 lints。
- 用系统 `date` 生成时间戳，在 `commit_records/` 新增一条记录文件（before/after 代码块 + 路径/函数名/注释）。

## 验收点

- third-person，方案A：
  - 只按 A 或 D：日志 `[ThirdFacingDbg]` 中 `deltaYawDeg` 应为 0，模型不转。
  - 按 W 或 S：模型 yaw 平滑对齐 heading。
  - 松手但有速度：模型 yaw 对齐 velocity。

