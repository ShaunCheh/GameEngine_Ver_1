20260305_212724_fbx_placement_trs_sanitize_and_camfit_farZ_debug

## 背景与问题

用户在导入 `A2/2A.fbx` 后观察到画面“全空”，甚至连默认的 `fbx-nier.glb` 也不显示。

日志关键证据：

```text
[FBXCamFit] center=...e+35 ... extent=1.1616406e+36 distance=1.4520508e+36 farZ=2000000.0 FAR_CLAMP
```

说明 **FBX placement（Model 全局矩阵）把世界包围盒撑到了天文尺度**，autoFit 将相机推到极远距离；同时 `farZ` 被上限 clamp，导致场景被远裁剪直接裁掉，看起来像“什么都不显示”。

## 根因

1. `FBXModelPlacementExtractor.parseLclTRS(...)` 读取 `Properties70/P` 的 `Lcl Translation/Rotation/Scaling` 时，原先直接 `Double -> Float`：
   - Double 虽然有限，但可能出现**异常/离谱**的数值（或 Double->Float 溢出）
   - 这些值进入 `Model` 的 local matrix，进一步累计到 `modelGlobal`
2. `MotionEditorPhase1Runtime.applyFbxImportA2_2AIfReady(...)` 用 `modelGlobal` 变换 AABB corner 来累积 `worldMin/worldMax`。
   - 一旦某些 `modelGlobal` 含天文平移/缩放，`worldMin/worldMax` 直接爆炸
3. autoFit 依据 `extent` 设置 `orbitRig.target/distance`：
   - `distance` 被推到 \(10^{36}\) 量级
   - 远裁剪不足或被 clamp → **整帧都被裁掉**

## 修改目标

- 在 **根因处**（placement 的 TRS 解析）做数值健壮性处理：非有限 / overflow / 离谱数值回退为默认 TRS，并输出可复制的诊断日志
- 在相机 autoFit 处输出诊断日志，并动态提高 `farZ`（同时记录是否触发 clamp）

## 修改内容

### 1) Placement 增加诊断信息输出通道

```swift
// Path: GameEngine_Ver_1/SharedHost/Importers/FBX/FBXModelPlacementExtractor.swift
// Purpose: Placement 携带 TRS 解析诊断，供 MotionEditor 面板日志输出定位
struct Placement: Equatable {
    var modelGlobalById: [Int64: simd_float4x4]
    var modelNameById: [Int64: String]
    var modelIdByGeometryId: [Int64: Int64]
    var diagnostics: [String]
}
```

### 2) TRS 解析：增加 non-finite / overflow / unreasonableAbs 校验并回退

修改前：

```swift
// Path: GameEngine_Ver_1/SharedHost/Importers/FBX/FBXModelPlacementExtractor.swift
// Function: parseLclTRS(_:)
// Before: 直接 Double->Float，无防护，异常值会污染 modelGlobal
let v = SIMD3<Float>(Float(values[0]), Float(values[1]), Float(values[2]))
switch propName {
case "Lcl Translation": t = v
case "Lcl Rotation":    r = v
case "Lcl Scaling":     s = v
default: break
}
```

修改后：

```swift
// Path: GameEngine_Ver_1/SharedHost/Importers/FBX/FBXModelPlacementExtractor.swift
// Function: parseLclTRS(_:modelId:modelName:diagnostics:)
// Purpose:
// - nonFinite: 直接回退默认值
// - overflowFloat: Double 有限但转 Float 溢出 -> 回退默认值
// - unreasonableAbs: 即便 Float 可表示但数量级离谱 -> 认为读错字段/解析异常 -> 回退默认值
func safeVec3(_ values: [Double], propName: String, defaultValue: SIMD3<Float>, maxAbsReasonable: Double) -> SIMD3<Float> { /* ... */ }

switch propName {
case "Lcl Translation":
    t = safeVec3(values, propName: propName, defaultValue: SIMD3<Float>(0,0,0), maxAbsReasonable: 1.0e9)
case "Lcl Rotation":
    r = safeVec3(values, propName: propName, defaultValue: SIMD3<Float>(0,0,0), maxAbsReasonable: 1.0e6)
case "Lcl Scaling":
    s = safeVec3(values, propName: propName, defaultValue: SIMD3<Float>(1,1,1), maxAbsReasonable: 1.0e6)
default:
    break
}
```

诊断日志样式（示例）：

```text
[FBXPlacement] bad Lcl Translation overflowFloat model=xxx(123) v=SIMD3<Double>(...)
[FBXPlacement] bad Lcl Translation unreasonableAbs model=xxx(123) v=SIMD3<Double>(...) maxAbs=1000000000.0
```

### 3) Runtime：输出 placement 诊断日志（截断）

```swift
// Path: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Function: startFbxImportA2_2AAsync(tools:)
// Purpose: 将 placement.diagnostics 输出到 FBX 面板日志（最多 24 行）
if let placement, !placement.diagnostics.isEmpty {
    let n = min(24, placement.diagnostics.count)
    for i in 0..<n {
        tools.appendFbxImportLogLine(placement.diagnostics[i])
    }
    if placement.diagnostics.count > n {
        tools.appendFbxImportLogLine("[FBXPlacement] ... (truncated \\(placement.diagnostics.count - n))")
    }
}
```

### 4) 相机 autoFit：动态提高 farZ + 输出 `[FBXCamFit]` 诊断

修改前：

```swift
// Path: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Function: applyFbxImportA2_2AIfReady(...)
// Before: 只改 target/distance，不输出诊断，也不保证 farZ 足够大
orbitRig.target = centerWorld
orbitRig.distance = max(orbitRig.distance, max(3.0, extent * 1.25))
```

修改后：

```swift
// Path: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Function: applyFbxImportA2_2AIfReady(...)
// Purpose:
// - 输出 center/extent/distance/farZ
// - 根据 distance 提高 farZ，避免 fitted 场景被远裁剪裁掉
let desiredDistance = max(orbitRig.distance, max(3.0, extent * 1.25))
orbitRig.distance = desiredDistance

let desiredFar = max(lens.farZ, desiredDistance * 2.5)
let clampedFar = min(max(desiredFar, 2000.0), 2_000_000.0)
lens.farZ = clampedFar

tools.appendFbxImportLogLine("[FBXCamFit] ... FAR_CLAMP?")
```

## 预期结果

- 不再出现 `FBXCamFit extent/distance` 的天文数量级；即便 FBX 内存在异常 TRS，也会被回退，并通过 `[FBXPlacement] bad ...` 明确标出来源 Model。
- 相机 autoFit 具备 farZ 保护与日志，后续若再次“全空”，可以直接从日志判断是否是裁剪/fit 问题。

