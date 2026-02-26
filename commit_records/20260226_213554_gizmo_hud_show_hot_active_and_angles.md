20260226_213554_gizmo_hud_show_hot_active_and_angles

## 目标

在 macOS 的 HUD（现有 `Pick HUD（指针标注）` tooltip）里**追加**显示 Gizmo 的调试信息：

- `hotAxis / activeAxis`
- 当前角度（raw）与吸附后角度（snap），以及实际已应用角（applied）

用于验证「**增量/绝对** + **Shift 吸附**」是否按预期工作。

## 修改前 / 修改后

- **修改前**
  - HUD tooltip 仅显示 pointer `pos/serial` 以及 `hover/click` picking 的关节信息。
  - Gizmo 的 `hotAxis/activeAxis` 与旋转角度（raw/snap/applied）只能靠肉眼观察或打日志验证，缺少稳定的实时数值反馈。

- **修改后**
  - HUD tooltip 仍保留原有 picking 信息，并**新增两行** gizmo 调试行：
    - `gizmo: hot=... active=...`
    - `gizmoAngle(delta|absolute): raw=...° snap=...° applied=...° step=...° shift=true|false`
  - 其中：
    - `raw`：当前未吸附的目标角度（delta 模式为累计增量；absolute 模式为相对按下点的绝对角差）
    - `snap`：对 `raw` 按 `step`（默认 `gizmoSnapStepDeg`）量化后的角度
    - `applied`：本帧（或累计）**已应用到关节**的角度（来自 `GizmoDragState.appliedSnapAngleRad`）

## 关键实现点

### 1) `Nier2BSkeletonViewerScene` 暴露只读 Debug HUD 数据

- **文件路径**：`GameEngine_Ver_1/Runtime/Scenes/Nier2BSkeletonViewerScene.swift`
- **位置**：`extension Nier2BSkeletonViewerScene`
- **新增内容**
  - `debugGizmoHotAxis / debugGizmoActiveAxis`：直接读取当前 `RenderableComponent` 的 `debugGizmoHotAxis / debugGizmoActiveAxis`
  - `debugGizmoDragModeName / debugGizmoSnapStepDeg`：HUD 显示用的轻量字段
  - `debugGizmoAnglesDeg()`：从 `gizmoDragState` 提取/推导 `raw/snap/applied` 并转换成度数

```1020:1061:/Users/shaun/Library/Mobile Documents/com~apple~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/Runtime/Scenes/Nier2BSkeletonViewerScene.swift
extension Nier2BSkeletonViewerScene {
    var isGizmoDragging: Bool { gizmoDragState != nil }

    // MARK: - Debug HUD helpers (read-only)

    var debugGizmoHotAxis: RenderGizmoAxis? {
        world.renderables[ownerEntity]?.debugGizmoHotAxis
    }

    var debugGizmoActiveAxis: RenderGizmoAxis? {
        world.renderables[ownerEntity]?.debugGizmoActiveAxis
    }

    var debugGizmoDragModeName: String { gizmoDragMode.rawValue }

    var debugGizmoSnapStepDeg: Float { gizmoSnapStepDeg }

    func debugGizmoAnglesDeg() -> (rawDeg: Float, snappedDeg: Float, appliedDeg: Float)? {
        guard let st = gizmoDragState else { return nil }
        // rawRad:
        // - delta: accumAngleRad
        // - absolute: wrapDelta(prevAngleRad - startAngleRad)
        //
        // snappedRad: round(rawRad / snapStep) * snapStep
        // appliedRad: appliedSnapAngleRad
        // ... convert rad -> deg ...
        return (rawRad * radToDeg, snappedRad * radToDeg, appliedRad * radToDeg)
    }
}
```

### 2) `SceneStackGameInstance` 的 Pick HUD tooltip 追加 gizmo 行

- **文件路径**：`GameEngine_Ver_1/Runtime/SceneStackGameInstance.swift`
- **函数/位置**：`tickFrame(ctx:)` 内部的 `#if os(macOS)` `Debug Pick HUD` 构建区域
- **新增内容**
  - 在 tooltip 的 `lines` 数组追加：
    - `hot/active`（从 scene 只读 getter 获取）
    - 角度行（拖拽中才有：`debugGizmoAnglesDeg()` 非 nil）
  - 同时显示 `shiftDown`，用于确认按键状态与 snap 行为一致

```299:321:/Users/shaun/Library/Mobile Documents/com~apple~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/Runtime/SceneStackGameInstance.swift
var lines: [String] = []
lines.append("pos=(\(Int(p.x)),\(Int(p.y))) serial=\(rawInput.serial)")
// ... hover/click lines ...

// Gizmo debug overlay (hot/active axis + raw/snap angles) for validating delta/absolute + Shift snapping.
let shiftDown = rawInput.pressedKeys.contains(56) || rawInput.pressedKeys.contains(60) // L/R Shift
let hotAxis = viewer.debugGizmoHotAxis?.rawValue ?? "nil"
let activeAxis = viewer.debugGizmoActiveAxis?.rawValue ?? "nil"
lines.append("gizmo: hot=\(hotAxis) active=\(activeAxis)")
if let a = viewer.debugGizmoAnglesDeg() {
    @inline(__always) func f2(_ v: Float) -> String { String(format: "%.2f", v) }
    let stepStr = String(format: "%.1f", viewer.debugGizmoSnapStepDeg)
    lines.append("gizmoAngle(\(viewer.debugGizmoDragModeName)): raw=\(f2(a.rawDeg))° snap=\(f2(a.snappedDeg))° applied=\(f2(a.appliedDeg))° step=\(stepStr)° shift=\(shiftDown)")
}
```

## 使用方式（验证点）

- 在 Debug Menu 中打开 `Pick HUD（指针标注）`
- 将鼠标移到 gizmo ring 上：
  - tooltip 中 `gizmo: hot=...` 应随 hover ring 变化
- 按下并拖动：
  - tooltip 中 `gizmo: active=...` 应锁定为当前拖拽轴
  - **不按 Shift**：`applied` 应跟随 `raw`（两者一致或非常接近）
  - **按住 Shift**：`applied` 应贴近 `snap`（按 `step` 量化）
  - 切换 `delta/absolute` 模式后，`raw` 的含义对应不同（累计增量 vs 相对按下点绝对角差）

## 备注（如实说明）

本次改动只涉及 HUD 文本展示与只读调试 getter，不改变 gizmo 的交互算法本身。
