20260305_213416_motioneditor_fbx_import_disable_auto_cam_fit

## 目标

用户要求：**把自动对焦去掉**。FBX 解析完成后不再自动对焦/自动调整相机。

## 修改前（行为）

FBX 导入 apply 阶段会基于 world bounds 做相机自动对焦：

- 设置 `orbitRig.target = centerWorld`
- 根据 `extent` 推远 `orbitRig.distance`
- 根据 distance 提高 `lens.farZ`（并输出 `[FBXCamFit]` 日志）

这会导致：

- 导入后相机会被强制移动（用户相机状态被覆盖）
- 当 world bounds 被异常 placement 撑爆时，相机会被推到极远距离，甚至远裁剪 clamp 后导致画面全空

关键代码（修改前）：

```swift
// Path: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Function: applyFbxImportA2_2AIfReady(serial:tools:assets:)
// Purpose: FBX 导入后自动对焦（改 target/distance/farZ）
if isFinite3(worldMin), isFinite3(worldMax),
   worldMin.x <= worldMax.x, worldMin.y <= worldMax.y, worldMin.z <= worldMax.z {
    let centerWorld = (worldMin + worldMax) * 0.5
    let d = worldMax - worldMin
    let extent = max(d.x, max(d.y, d.z))
    orbitRig.target = centerWorld
    let desiredDistance = max(orbitRig.distance, max(3.0, extent * 1.25))
    orbitRig.distance = desiredDistance

    let desiredFar = max(lens.farZ, desiredDistance * 2.5)
    let clampedFar = min(max(desiredFar, 2000.0), 2_000_000.0)
    lens.farZ = clampedFar

    tools.appendFbxImportLogLine("[FBXCamFit] ...")
}
```

## 修改后（行为）

FBX 导入完成后：

- **不再修改** `orbitRig.target`
- **不再修改** `orbitRig.distance`
- **不再修改** `lens.farZ`
- 移除 `[FBXCamFit]` 日志输出

也就是说：导入只更新 FBX 预览 mesh/列表/渲染数据，**相机完全由用户手动控制**。

关键代码（修改后）：

```swift
// Path: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Function: applyFbxImportA2_2AIfReady(serial:tools:assets:)
// Purpose: 禁用 FBX 导入后的自动对焦
// FBX import should NOT auto-fit/auto-focus the camera.
// Keep orbitRig/lens unchanged; user controls the camera manually.
fbxPreviewMeshCenter = .zero
```

