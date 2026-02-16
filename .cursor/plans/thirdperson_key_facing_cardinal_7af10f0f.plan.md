---
name: thirdperson_key_facing_cardinal
overview: 将 third-person 方案A(moveDirection)调整为“按键决定模型朝向”：W=+forwardXY，S=-forwardXY，D=+rightXY，A=-rightXY；同时按键时面向合成方向（45°等），松开后在滑行阶段面向速度方向。保留 yaw-heading 的 forwardXY 定义和 A/B 切换键 Y。
todos: []
isProject: false
---

# ThirdPerson：按键决定模型朝向（W前/A左/S后/D右）

## 目标

- third-person 下让模型朝向直接反映 WASD：
  - **W**：面向 `+forwardXY`
  - **S**：面向 `-forwardXY`
  - **D**：面向 `+rightXY`
  - **A**：面向 `-rightXY`
- **对角线**：按你选择，面向合成方向（例如 W+D 面向 `forwardXY + rightXY` 的归一化方向）。
- **no-input 滑行**：按你选择，松开后面向速度方向（`motor.velocity` 投影到 XY）。
- `forwardXY/rightXY` 的定义保持为 **yaw-heading**（由 `thirdRig.yawRad` 生成），确保稳定。
- 保留现有 A/B 切换（Y 键）与 yaw-only+turn-rate clamp 的平滑转向实现。

## 改动文件

- `[GameEngine_Ver_1/Runtime/Nier2BScene.swift](GameEngine_Ver_1/Runtime/Nier2BScene.swift)`

## 实施步骤

1. 在 `updateThirdPerson(input:dt:)` 的 fixed-step 循环里，已计算 `headingForwardXY` 与 `headingRightXY`；继续复用它们。
2. 修改 `ThirdFacingMode.moveDirection` 的 `desired` 计算：
  - 若 `moveInput != 0`：
    - `desired = headingRightXY * moveInput.x + headingForwardXY * moveInput.y`
    - 归一化后用于 facing（即对角线 45°）。
  - 若 `moveInput == 0`：
    - `desired = motor.velocity`（投影到 XY，长度足够时归一化），用于滑行阶段 facing。
3. 保持 yaw-only + `thirdFacingTurnRateRadPerSec` 限速平滑不变。
4. 更新 `[ThirdFacingDbg]`：
  - 继续在 A/D-only 场景节流打印，但不再输出 `skipFacing`；改为打印 `desiredYawDeg` 与 `deltaYawDeg`，用来验证 A/D 会朝向左右。
5. 对 `Nier2BScene.swift` 跑 lints。
6. 用系统 `date` 获取时间戳，新增 `commit_records/<timestamp>_thirdperson_key_facing_wsad.md`：记录 before/after 代码块与行为说明。

## 验收点

- 仅按 W：模型面向 forwardXY。
- 仅按 S：模型面向 -forwardXY。
- 仅按 A：模型面向 -rightXY（朝左）。
- 仅按 D：模型面向 +rightXY（朝右）。
- W+D：模型面向 forwardXY+rightXY 的 45°方向。
- 松手滑行：模型面向速度方向。

