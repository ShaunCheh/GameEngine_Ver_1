---
name: flycamera_schemeB_remove_roll
overview: "Implement Scheme B for Fly camera mouse-look: keep yaw/pitch derived from current camera axes, but remove roll after each look step (using worldUp = (0,1,0)) so mouse movement never introduces camera tilt."
todos:
  - id: flycamera-remove-roll-helper
    content: 在 `FlyCamera` 实现 `removeRoll(worldUp:)`（含退化处理 + 连续性翻转）
    status: pending
  - id: flycamera-look-noroll-entry
    content: 新增 `lookNoRoll(..., worldUp:)`：调用现有 `look` 后执行 `removeRoll`
    status: pending
  - id: wire-nier2bscene-updatefly
    content: "`Nier2BScene.updateFly` 改为调用 `lookNoRoll`，worldUp 固定为 (0,1,0)"
    status: pending
  - id: level-on-mode-switch
    content: （可选）orbit->fly 切换时同步完 orientation 后立即 `removeRoll`，让 fly 初始无 roll
    status: pending
isProject: false
---

# Fly 模式 Scheme B：mouse-look 后去 roll（worldUp = Y）

## 目标

- Fly 模式里鼠标左右/上下只改变 yaw/pitch，**不会再把 roll（倾斜/地平线旋转）带出来**。
- 保留你前面要求的“旋转轴根据当前 camera 朝向计算”的手感：仍然用当前 `up/right` 做增量旋转，但每次旋完把姿态投影回“无 roll（相对 worldUp）”子空间。

## 关键位置（当前代码）

- `FlyCamera.look(...)`：现在是绕 `up/right` 做增量旋转（会自然漂出 roll）。
  - 文件：`GameEngine_Ver_1/Runtime/FlyCamera.swift`
- `Nier2BScene.updateFly(...)`：鼠标 delta 计算后调用 `flyCamera.look(...)`。
  - 文件：`GameEngine_Ver_1/Runtime/Nier2BScene.swift`

## 实施方案（Scheme B）

- 在 `FlyCamera` 增加一个“去 roll”步骤 `removeRoll(worldUp:)`：
  - 取 `f = normalize(forward)`
  - 将 `worldUp` 投影到与 `f` 垂直的平面：`upProj = worldUp - f * dot(worldUp, f)`
  - **退化处理**（当 `forward` 接近 `worldUp` 导致投影长度≈0）：
    - fallback1：用当前 `up` 做同样投影
    - fallback2：选一个与 `f` 不平行的任意轴（如 X 或 Z）做投影
  - 得到 `upNoRoll = normalize(upProj)`
  - 得到 `rightNoRoll = normalize(cross(f, upNoRoll))`
  - `upOrtho = cross(rightNoRoll, f)`（确保正交）
  - **连续性修正**：若 `dot(rightNoRoll, oldRight) < 0`，同时翻转 `rightNoRoll/upOrtho`，避免突然 180° 翻转。
  - 用 `(rightNoRoll, upOrtho, -f)` 组装 local->world 的旋转矩阵并回写 `orientation`。
- 在 `FlyCamera` 增加一个入口（避免改动现有 `look` 语义太大）：
  - `lookNoRoll(yawDeltaRadians:pitchDeltaRadians:worldUp:)`：
    - 先调用现有 `look(yawDeltaRadians:pitchDeltaRadians:)`（仍用当前 `up/right`）
    - 再调用 `removeRoll(worldUp:)`
- 在 `Nier2BScene.updateFly(...)` 替换调用：
  - 用 `flyCamera.lookNoRoll(..., worldUp: SIMD3<Float>(0, 1, 0))` 取代当前 `look(...)`。
  - 保持你已经调整过的 pitch 方向（现在是 `pitch = +dy * speed`）。
- （可选但推荐）进入 fly 模式时立即“扶正”：
  - 在 orbit->fly 切换同步 `flyCamera.orientation = camera.orientation` 后，立刻 `flyCamera.removeRoll(worldUp: (0,1,0))`，确保一进入 fly 就不会带着 orbit 的 roll。

## 验证方式

- 切到 `[CameraMode] fly` 后持续移动鼠标，观察 `CamDbg`：
  - **第三个分量（rollDeg）应长期接近 0**（除非你后续另外加专门的 roll 输入）。
- 极端仰俯视（pitch 接近 ±90°）下不应出现 NaN/抖动爆炸；若出现，优先检查 `removeRoll` 的退化 fallback 和连续性翻转逻辑。

## 涉及文件

- `GameEngine_Ver_1/Runtime/FlyCamera.swift`
- `GameEngine_Ver_1/Runtime/Nier2BScene.swift`

