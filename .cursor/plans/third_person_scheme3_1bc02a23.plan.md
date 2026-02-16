---
name: third_person_scheme3
overview: 在现有 `Nier2BScene` 基础上新增第三人称(方案3)：鼠标控制相机 yaw/pitch、WASD 驱动 STL 实体用速度/加速度/摩擦移动，并且 W 的前进方向取“相机当前看向方向投影到 world XY 平面”。保留现有 orbit/fly 模式并提供可切换选项，同时复用现有 pointer capture 机制在 third-person 下锁定光标到窗口中心。
todos:
  - id: add-character-motor
    content: 新增 `GameEngine_Ver_1/Runtime/CharacterMotor.swift`：实现 velocity/accel/friction 的角色(实体)运动 step 接口，输入为 moveInput + (rightXY, forwardXY) basis。
    status: pending
  - id: add-thirdperson-rig
    content: 新增 `GameEngine_Ver_1/Runtime/ThirdPersonCameraRig.swift`：实现 yaw/pitch + 距离/高度 + 弹簧平滑的 eye 跟随，并产出 lookAtRH viewMatrix。
    status: pending
  - id: integrate-nier2bscene-mode
    content: 修改 `GameEngine_Ver_1/Runtime/Nier2BScene.swift`：扩展 `CameraMode` 增加 `.thirdPerson`；增加状态（motor/rig/accumulator/fixedDt）；实现 `updateThirdPerson`（W 基于相机 forward 投影到 XY），并在 `updateViewMatrix`/`debugLogCameraIfNeeded`/`wantsPointerLockedToCenter` 接入。
    status: pending
  - id: mode-switching-keys
    content: 保留现有 F(3) orbit<->fly 切换；新增 T(17) thirdPerson<->orbit 切换（并在进入 third-person 时初始化 motor/rig，尽量做到无跳变）。
    status: pending
  - id: sanity-check-controls
    content: 运行验证：third-person 下鼠标转视角 + WASD 推动实体；W 前进方向符合“相机看向方向投影”；orbit/fly 不受影响，仍可切换。
    status: pending
isProject: false
---

# 第三人称(方案3) + 投影前进 + 保留现有相机模式

## 目标与约束

- **新增第三人称模式**：鼠标上下左右转动视角（yaw/pitch），WASD 移动 STL 实体。
- **W 的前进方向**：实体沿“相机当前看向方向”在 **world XY 平面**上的投影前进（Z-up，worldUp=(0,0,1)）。
- **保留现有模式**：不删除 `orbit` / `fly`，仍可切换。
- **输入系统约束**：`InputSystem.InputSnapshot` 的 `pointerDeltaPx` 是“每次 drain 的增量”，只能消费一次（`Nier2BScene` 已用 `serial` 防重复）。

## 现有可复用点

- **指针居中锁定已就绪**：`EngineRuntime.tickRenderFrame()` 会根据 `demoScene.wantsPointerLockedToCenter` 请求 `.lockedCenter`（当前只在 `.fly` 为 true）。第三人称只需把该条件扩展到 `.thirdPerson`。
  - 位置：`[GameEngine_Ver_1/Runtime/EngineRuntime.swift](GameEngine_Ver_1/Runtime/EngineRuntime.swift)` 与 `[GameEngine_Ver_1/Runtime/Nier2BScene.swift](GameEngine_Ver_1/Runtime/Nier2BScene.swift)`
- **“相机 forward 投影到 XY”已有实现**：`updateOrbit` 的箭头键移动已实现 `forward` 投影与退化缓存（`cachedMoveForwardXY`）。第三人称可复用同样的投影与退化处理。
  - 位置：`[GameEngine_Ver_1/Runtime/Nier2BScene.swift](GameEngine_Ver_1/Runtime/Nier2BScene.swift)` `updateOrbit` 内的 `projectedXYForwardRight` 分支。

## 新增模块（方案3核心）

- `**CharacterMotor`（角色/实体运动）**（新增文件）：
  - 状态：`position`, `velocity`（可选 `yaw`）。
  - 行为：`step(moveInput, basisRightXY, basisForwardXY, dt)`
    - `moveInput` 由 WASD 组合并归一。
    - 用 `accel/friction/maxSpeed` 产生“像游戏”的速度变化。
    - 输出回写到 `Nier2BScene.objectPosition`（以及可选 `objectOrientation` 的 yaw）。
  - 文件：`[GameEngine_Ver_1/Runtime/CharacterMotor.swift](GameEngine_Ver_1/Runtime/CharacterMotor.swift)`
- `**ThirdPersonCameraRig`（第三人称跟随相机）**（新增文件）：
  - 参数：`yawRad`, `pitchRad`, `distance`, `pivotHeight`，以及 `pitchMin/Max`。
  - 运行态：`eye`, `eyeVel`（用于弹簧/阻尼平滑）。
  - 行为：
    - `applyMouseLook(dxPx, dyPx)`：只在“每帧”调用一次（避免固定步长 while 内重复消费同一帧 delta）。
    - `step(targetPosition, dt)`：
      - `pivot = target + worldUp*pivotHeight`
      - `desiredEye` 由 yaw(绕 worldUp=+Z) + pitch(绕 rightAfterYaw) 计算
      - 用 critically-damped spring 让 `eye` 平滑追随 `desiredEye`
      - 产出 `viewMatrix = lookAtRH(eye, pivot, up: worldUp)`
  - 文件：`[GameEngine_Ver_1/Runtime/ThirdPersonCameraRig.swift](GameEngine_Ver_1/Runtime/ThirdPersonCameraRig.swift)`

## 在 `Nier2BScene` 的集成改动

- **扩展相机模式**：在 `CameraMode` 中新增 `case thirdPerson`。
  - 文件：`[GameEngine_Ver_1/Runtime/Nier2BScene.swift](GameEngine_Ver_1/Runtime/Nier2BScene.swift)`
- **新增状态**：
  - `private var motor = CharacterMotor()`
  - `private var thirdRig = ThirdPersonCameraRig()`
  - 固定步长：`private var simAccumulator: Float = 0`、`private let simFixedDt: Float = 1.0/120.0`（或 1/60）
  - 复用/独立缓存：`cachedMoveForwardXY` 可复用，或为 third-person 单独加一个 `cachedThirdForwardXY`。
- **模式切换（保留 orbit/fly）**：默认方案（macOS）：
  - 保留现有 **F(3)**：`orbit <-> fly`（不改变现有行为）。
  - 新增 **T(17)**：在 `thirdPerson <-> orbit` 之间切换（进入 third-person 时从当前实体位置初始化 rig；退出回到 orbit）。
  - 进入 third-person 时可做“无跳变初始化”：
    - `motor.position = objectPosition`
    - `thirdRig.eye` 初始化为当前相机 eye（orbit/fly 当前模式）
    - 根据 `pivot-eye` 反解 `yaw/pitch`（可选，若不做也能工作但会跳）
- `**wantsPointerLockedToCenter**`：从 `cameraMode == .fly` 改为 `cameraMode == .fly || cameraMode == .thirdPerson`，从而复用现有 pointer capture。
- **新增 `updateThirdPerson(...)**`：
  - 每帧读取：
    - `dx/dy = input.pointerDeltaPx` → `thirdRig.applyMouseLook(dx, dy)`
    - `WASD` → `moveInput`（二维）
  - **关键：计算“相机看向方向投影”作为移动 basis**：
    - `pivot = motor.position + worldUp * pivotHeight`
    - `cameraForwardWorld = normalize(pivot - thirdRig.eye)`
    - `forwardXY = normalize(cameraForwardWorld - worldUp*dot(cameraForwardWorld, worldUp))`（退化时用缓存）
    - `rightXY = normalize(cross(forwardXY, worldUp))`
  - 固定步长循环：
    - `simAccumulator += dt; while simAccumulator >= simFixedDt { motor.step(moveInput, rightXY, forwardXY, simFixedDt); thirdRig.step(motor.position, simFixedDt); simAccumulator -= simFixedDt }`
  - 回写：`objectPosition = motor.position`（可选：根据 motor 的移动方向更新 `objectOrientation` 的 yaw）
- `**updateViewMatrix()**`：新增 `.thirdPerson` 分支，使用 `thirdRig` 计算出的 viewMatrix。
- `**debugLogCameraIfNeeded**`：新增 `.thirdPerson` 分支：
  - `pos = thirdRig.eye`
  - `forward = normalize(pivot - eye)`
  - `up = worldUp`（或从 rig 计算），保持日志不崩。

## 验收点（最小可用）

- 在 third-person 模式下：
  - 鼠标移动改变相机 yaw/pitch，光标锁定居中。
  - 按 **W**：实体沿“相机当前看向方向投影到 XY 平面”前进（S 后退，A/D 左右）。
  - 松开键：实体速度受摩擦逐渐停下（方案3手感）。
- orbit/fly 模式行为不变，且可通过热键切回。

## 备注（参数调优）

- `maxSpeed/accel/friction` 与 `rig.omega(distance,height,pitchClamp)` 做成集中常量，便于快速调手感。

