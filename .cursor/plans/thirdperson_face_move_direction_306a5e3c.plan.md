---
name: thirdperson_face_move_direction
overview: 在 third-person(方案3) 移动时，让 STL 实体朝向与移动方向一致：基于相机看向方向投影得到的 (forwardXY,rightXY) 与 WASD 输入/实体速度计算期望移动方向，然后仅绕 worldUp(+Z) 平滑调整 `objectOrientation` 的 yaw（方案A）。
todos:
  - id: add-facing-params
    content: 在 `Nier2BScene` third-person 区域添加 `thirdTurnRateRadPerSec` 与 `objectLocalForward` 常量，作为朝向对齐的可调参数。
    status: pending
  - id: update-facing-in-thirdperson
    content: 在 `updateThirdPerson` fixed-step 循环内计算 `desiredDirXY`（输入或速度），并绕 worldUp(+Z) 平滑更新 `objectOrientation` 的 yaw，使模型朝向移动方向。
    status: pending
  - id: lint-check
    content: 对 `GameEngine_Ver_1/Runtime/Nier2BScene.swift` 进行 lints 检查，确保无新增错误。
    status: pending
  - id: write-commit-record
    content: 新增 `commit_records/<timestamp>_thirdperson_face_move_direction.md`，包含 before/after 代码块、路径、函数名与行为说明。
    status: pending
isProject: false
---

# ThirdPerson 方案A：移动时模型朝向对齐移动方向

## 目标

- third-person 模式下：**按 WASD 移动时**，模型朝向随移动方向转动，看起来更自然。
- 朝向对齐采用 **方案A**：以移动方向为目标（而不是永远对齐相机 yaw）。
- 只修改 third-person 分支，不影响 `orbit`/`fly`。

## 现状定位

- third-person 运动在 `[GameEngine_Ver_1/Runtime/Nier2BScene.swift](GameEngine_Ver_1/Runtime/Nier2BScene.swift)` 的 `updateThirdPerson(input:dt:)`。
- 当前实现只回写了位置：`objectPosition = motor.position`，**未更新** `objectOrientation`，因此模型朝向不随移动变化。

## 实现方案（方案A：朝向=移动方向）

- 在 `updateThirdPerson` 的 fixed-step `while` 循环内（每个 `thirdSimFixedDt` tick）：
  - 已有：从 camera look 投影得到 `forwardXY`，并构造 `rightXY`。
  - 新增：计算期望移动方向 `desiredDirXY`：
    - 优先使用输入：`desired = rightXY * moveInput.x + forwardXY * moveInput.y`
    - 若无输入但仍在滑行（`motor.velocity` 非零），可用 `motor.velocity` 在 XY 平面的方向继续对齐（更自然）。
  - 只绕 `worldUp=(0,0,1)` 调整 yaw：
    - 计算当前“模型 forward”在世界的投影方向：
      - 默认假设模型局部 forward 是 `localForward=(0,1,0)`（与引擎 +Y forward 约定一致）
      - `curF = objectOrientation.act(localForward)` → 投影到 XY
    - 计算从 `curF_xy` 到 `desired_xy` 的 signed yaw delta（围绕 worldUp）：
      - `delta = atan2(dot(cross(cur, desired), worldUp), dot(cur, desired))`
    - 平滑：限制每 tick 最大转角 `maxTurnRateRadPerSec * dt`（或用 slerp/指数平滑）。
    - 应用：`objectOrientation = normalize(qDeltaYaw * objectOrientation)`（**保持 pitch/roll 分量不被强制清零**，仅叠加 worldUp yaw）。

## 具体改动点

- 修改文件：`[GameEngine_Ver_1/Runtime/Nier2BScene.swift](GameEngine_Ver_1/Runtime/Nier2BScene.swift)`
  - 在 third-person 配置区新增参数：
    - `private let thirdTurnRateRadPerSec: Float = 8`（可调）
    - `private let objectLocalForward = SIMD3<Float>(0, 1, 0)`（若模型朝向偏 90°，后续只需改这里）
  - 在 `updateThirdPerson(input:dt:)` 的 fixed-step 循环中：
    - 计算 `desiredDirXY`（输入优先，其次 velocity）
    - 若有效则更新 `objectOrientation`（worldUp yaw）

## 验收点

- third-person：按住 W 时模型会逐步转向前进方向；AD/斜向同理。
- 松开按键：若仍有速度（摩擦减速过程），模型朝向保持最后移动方向或继续对齐速度方向（按实现选择）。
- orbit/fly 行为不变。

## 记录

- 完成后在 `commit_records/` 增加一条 markdown：说明 `updateThirdPerson` 新增“朝向对齐移动方向”的 before/after 片段与参数。

