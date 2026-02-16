---
name: thirdperson_facing_toggle_A_B
overview: 在 third-person 下新增可切换的朝向策略：默认方案B（朝向=相机看向方向投影到 world XY），按 Y(keyCode=16) 在方案A/方案B 间切换。保留现有移动/相机逻辑，仅改动 `updateThirdPerson` 的朝向计算。
todos:
  - id: add-facing-mode-enum
    content: 在 `Nier2BScene` 新增 `ThirdFacingMode` 枚举与 `thirdFacingMode` 变量，默认 `.cameraProjected`（方案B）。
    status: pending
  - id: add-toggle-key-Y
    content: 在 `update(...)` 的 macOS 分支添加 Y(keyCode=16) edge-trigger 切换 A/B，并打印日志。
    status: pending
  - id: wire-facing-mode-switch
    content: 在 `updateThirdPerson` 的 fixed-step 循环里，根据 `thirdFacingMode` 选择 desired direction：A=移动方向/速度，B=forwardXY。保持 yaw-only + turn-rate clamp。
    status: pending
  - id: write-commit-record
    content: 用系统 `date` 取时间戳，在 `commit_records/` 新增 markdown：如实记录 before/after 片段与功能说明。
    status: pending
isProject: false
---

# ThirdPerson 朝向：方案B默认 + A/B 可切换

## 目标

- third-person 模式下让模型朝向更“跟镜头”：**默认方案B**
  - **方案B**：模型朝向 = 相机看向方向投影到 world XY（不依赖是否移动）
  - **方案A**：模型朝向 = 移动方向（输入优先、无输入用速度）
- **可切换**：macOS 按 **Y（keyCode=16）** 在 A/B 间切换，并打印当前模式。

## 改动点

- 文件：`[GameEngine_Ver_1/Runtime/Nier2BScene.swift](GameEngine_Ver_1/Runtime/Nier2BScene.swift)`

### 1) 新增朝向策略枚举与默认值

- 在 third-person 区域新增：
  - `private enum ThirdFacingMode { case moveDirection, cameraProjected }`
  - `private var thirdFacingMode: ThirdFacingMode = .cameraProjected`（**默认B**）

### 2) 新增切换按键（macOS）

- 在 `update(input:viewportRectPxTopLeft:)` 的 `#if os(macOS)` 里，使用 edge-trigger（复用 `prevPressedKeys`）：
  - 若 `input.pressedKeys.contains(16)` 且 `!prevKeys.contains(16)`：
    - `thirdFacingMode = (thirdFacingMode == .moveDirection) ? .cameraProjected : .moveDirection`
    - `print("[ThirdFacing] mode=\(thirdFacingMode)")`

### 3) 修改 `updateThirdPerson` 内的“desired direction”来源

- 目前方案A逻辑：
  - `desired = rightXY*moveInput.x + forwardXY*moveInput.y`（或 `motor.velocity`）
- 调整为 switch：
  - `.moveDirection`：保持现有方案A行为
  - `.cameraProjected`：
    - `desired = forwardXY`（即相机看向方向投影后的 forward）
    - 可选：若 `forwardXY` 退化（长度太小），继续使用 `cachedMoveForwardXY`

### 4) 朝向更新保持 yaw-only + 限速平滑

- 复用现有 yaw delta 计算：
  - 当前方向 `cur = objectOrientation.act(objectLocalForwardAxis)` 投影到 XY
  - `deltaYaw = atan2(dot(cross(cur,desired),worldUp), dot(cur,desired))`
  - clamp 到 `thirdFacingTurnRateRadPerSec * thirdSimFixedDt`
  - `objectOrientation = normalize(qYaw * objectOrientation)`

## 验收点

- third-person：不按 WASD，仅移动鼠标转镜头，模型会跟随镜头水平朝向（方案B）。
- 按 Y 切换到方案A：只有移动/滑行时才对齐移动方向。
- orbit/fly 不受影响。

## 记录

- 完成后新增 `commit_records/<timestamp>_thirdperson_facing_toggle_AB_defaultB.md`，包含：
  - 新增 enum/变量、Y 键切换、`updateThirdPerson` 中 desired 来源的 before/after 代码块
  - 文件路径与函数名注释

