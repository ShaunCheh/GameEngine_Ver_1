---
name: thirdperson_no_input_no_facing
overview: 按用户选择方案2：third-person 的方案A(moveDirection)在 no-input 阶段不再根据 `motor.velocity` 调整模型朝向；只有 W/S（moveInput.y!=0）时才对齐相机 heading。A/D-only 与 no-input 都保持当前 yaw 不变，彻底消除“横移后松手滑行导致侧身”。
todos:
  - id: disable_noinput_velocity_facing
    content: 在 `Nier2BScene.updateThirdPerson` 中将方案A no-input 分支从 `desired = motor.velocity` 改为 `desired = .zero`，彻底禁止滑行阶段的朝向更新。
    status: pending
  - id: lint
    content: 对 `GameEngine_Ver_1/Runtime/Nier2BScene.swift` 运行 lints。
    status: pending
  - id: write-commit-record
    content: 用 `date` 时间戳新增 `commit_records/<timestamp>_thirdperson_moveDirection_disable_noinput_velocity_facing.md`，记录 before/after 与验证要点。
    status: pending
isProject: false
---

# ThirdPerson 方案2：no-input 不对齐 velocity

## 目标

- third-person + 方案A（`ThirdFacingMode.moveDirection`）下：
  - **W/S（moveInput.y!=0）**：模型朝向对齐相机 heading（yaw-based `headingForwardXY`）。
  - **A/D-only**：不更新朝向。
  - **no-input（moveInput==0）**：不再用 `motor.velocity` 对齐朝向，保持当前 yaw 不变。

## 根因（对应你提供的日志）

- 之前在 no-input 滑行阶段执行 `desired = motor.velocity`，而横移会产生侧向 velocity，导致模型转到侧身。
- 方案2直接禁止 no-input 朝向更新，从根上切断该路径。

## 改动文件

- `[GameEngine_Ver_1/Runtime/Nier2BScene.swift](GameEngine_Ver_1/Runtime/Nier2BScene.swift)`

## 实施步骤

- 在 `updateThirdPerson(input:dt:)` 的 facing 逻辑里（`thirdFacingMode == .moveDirection`）：
  - 将 `else { desired = motor.velocity }` 改为 `else { desired = .zero }`
  - 保持现有：
    - `if moveInput.y != 0 { desired = headingForwardXY }`
    - `else if moveInput.x != 0 { desired = .zero }`
- 更新注释：明确 no-input 阶段不更新朝向。
- 调整 `[ThirdFacingDbg]`：
  - A/D-only 仍打印 `note=skipFacing(...)`
  - no-input 若需要可额外打印（可选；默认不新增以免噪声）
- 对 `Nier2BScene.swift` 跑 lints。
- 用系统 `date` 获取时间戳，在 `commit_records/` 新增记录文件：
  - before/after 代码块（路径/函数名/注释）
  - 说明“no-input 不再 face velocity”

## 验收点

- third-person 方案A：
  - A/D 横移并松手滑行：模型朝向不再侧身变化。
  - W/S：模型朝向平滑对齐 heading。
  - 切到方案B：行为不受影响。

