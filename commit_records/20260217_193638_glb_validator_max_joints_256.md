20260217_193638

## 变更目标：为 XPBD 布娃娃（skinned mesh）做 glb 资产自检 + joints 上限对齐到 256

为后续的 **XPBD ragdoll → jointMatrices → GPU skinning** 实施做准备，本次做了三件事：

- 新增 `GltfAssetValidator`：在 DEBUG 下打印 `.glb` 是否具备 skinning 的必要数据（`skins/joints/inverseBindMatrices` + `JOINTS_0/WEIGHTS_0`）。\n
- 在 `Nier2BScene.init()` 中接线：启动时对当前角色资源 `fbx-nier.glb` 自动跑一次自检（避免手工排查导出问题）。\n
- 将 joint palette 的上限对齐到 **256**：\n
  - 验证器默认/调用的 `maxJointsSupported` 改为 256（当前资产 joints=198）\n
  - 在 `Renderer` 侧预留 `maxSkinJoints = 256` 常量，并在 ragdoll 计划中明确 `jointMatrices[]` 上限建议为 256（且 `JOINTS_0` 是 U8）。\n

> 时间戳来自系统命令：`date +"%Y%m%d_%H%M%S"` → `20260217_193638`

## 文件变更清单

- **新增**
  - `GameEngine_Ver_1/Gltf/GltfAssetValidator.swift`
- **修改**
  - `GameEngine_Ver_1/Runtime/Nier2BScene.swift`
  - `GameEngine_Ver_1/Rendering/Renderer.swift`
  - `.cursor/plans/xpbd_ragdoll_system_plan_0e6cdd48.plan.md`

---

## 1) 新增 GltfAssetValidator：DEBUG 下打印 glb 的 skinning 必要条件

### Before

```swift
// File: GameEngine_Ver_1/Gltf/GltfAssetValidator.swift
// Before: （文件不存在）
```

### After

```swift
// File: GameEngine_Ver_1/Gltf/GltfAssetValidator.swift
// Type: GltfAssetValidator
// Function: logGlbSummaryOnce(resourceName:maxJointsSupported:)
// Purpose:
// - 输出 glb 是否适合做“骨骼驱动 + GPU skinning”
// - 检查项：
//   - skins[0].joints 数量
//   - skins[0].inverseBindMatrices 的 accessor 形状是否匹配 joints
//   - mesh primitive 是否含 JOINTS_0 / WEIGHTS_0（以及 POSITION/NORMAL）
// - 仅 DEBUG 打印，且每个资源只打印一次（避免刷屏）

enum GltfAssetValidator {
    static func logGlbSummaryOnce(resourceName: String, maxJointsSupported: Int = 256) {
        // Loads .glb JSON, inspects skins/accessors/primitive attributes, then prints a concise summary.
    }
}
```

---

## 2) 修复：日志字符串插值导致的 Unterminated string literal

### Before（错误写法）

```swift
// File: GameEngine_Ver_1/Gltf/GltfAssetValidator.swift
// Context: per-primitive attributes logging
// Problem:
// - 在字符串插值中嵌套了带转义的下标表达式 `a[\"NORMAL\"]...`，触发 Swift 解析错误：\n
//   Unterminated string literal

print("[GltfAssetValidator] mesh[...] prim[...]"
      + " POS=\(fmtAcc(posAcc))"
      + " NORM=\(fmtAcc(a[\"NORMAL\"].flatMap { accessorSafe(accessors, $0) }))"
      + " JOINTS_0=\(fmtAcc(jAcc))"
      + " WEIGHTS_0=\(fmtAcc(wAcc))")
```

### After（先算变量再插值）

```swift
// File: GameEngine_Ver_1/Gltf/GltfAssetValidator.swift
// Fix:
// - 先把 NORMAL accessor 解析成局部变量，再做字符串插值，避免复杂表达式/转义干扰解析

let normAcc = a["NORMAL"].flatMap { accessorSafe(accessors, $0) }
print("[GltfAssetValidator] mesh[...] prim[...]"
      + " POS=\(fmtAcc(posAcc))"
      + " NORM=\(fmtAcc(normAcc))"
      + " JOINTS_0=\(fmtAcc(jAcc))"
      + " WEIGHTS_0=\(fmtAcc(wAcc))")
```

---

## 3) Nier2BScene：在 init() 接线，启动时自动验证 `fbx-nier.glb`

### Before

```swift
// File: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Function: init()
// Before: 没有启动时 glb 自检日志。
```

### After

```swift
// File: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Function: init()
// After: DEBUG 下启动时跑一次 glb 校验（最大 joints 支持 256）。

#if DEBUG
GltfAssetValidator.logGlbSummaryOnce(resourceName: "fbx-nier", maxJointsSupported: 256)
#endif
```

---

## 4) Renderer：预留 skinning joints palette 上限为 256（计划中的 GPU skinning）

### Before

```swift
// File: GameEngine_Ver_1/Rendering/Renderer.swift
// Type: Renderer
// Before: 未声明 skinning joint palette 的上限常量。
```

### After

```swift
// File: GameEngine_Ver_1/Rendering/Renderer.swift
// Type: Renderer
// After:
// - 预留 planned skinning 上限为 256（当前资产 joints=198，且 JOINTS_0 为 U8）

private static let maxSkinJoints: Int = 256
```

---

## 5) 计划文件：明确 jointMatrices[] 建议上限为 256（满足 joints=198，且 JOINTS_0 为 U8）

### Before

```md
<!-- File: .cursor/plans/xpbd_ragdoll_system_plan_0e6cdd48.plan.md -->
新增 uniform：`jointMatrices[]`（上限比如 128），每帧从 CPU 上传。
```

### After

```md
<!-- File: .cursor/plans/xpbd_ragdoll_system_plan_0e6cdd48.plan.md -->
新增 uniform：`jointMatrices[]`（上限建议 **256**），每帧从 CPU 上传（当前 `fbx-nier` joints=198，需 ≥198；且 `JOINTS_0` 是 U8）。
```

