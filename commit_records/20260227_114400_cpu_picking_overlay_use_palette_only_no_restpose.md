20260227_114400_cpu_picking_overlay_use_palette_only_no_restpose

## 问题现象

旋转大腿后出现错位：

- 点击“旋转后”的大腿/小腿位置 **选不中**
- 点击“旋转前”的大腿/小腿位置 **反而能选中**
- 选中后的屏幕空间高亮（线段/点/编号）显示在 **旋转前的位置**

## 根因（如实说明）

`Nier2BSkeletonViewerScene` 的两条 CPU 路径在使用 **rest pose** 的 joint 矩阵（`jointMatricesRestPose`）来计算骨骼段端点位置：

- **CPU picking**：用 rest pose 端点做 ray-segment 距离测试
- **Overlay 高亮/编号**：用 rest pose 端点做屏幕投影

而 gizmo 编辑写入的是当前 palette：`world.ragdolls.jointMatricesModel[ownerEntity]`（MODEL space 的显式 skinning palette）。渲染侧（rod 绘制 / GPU picking）优先使用该 palette，因此导致 **渲染与 CPU picking/overlay 数据源分叉**，表现为“渲染已旋转、CPU 命中/高亮仍停留在旋转前”。

## 目标

按需求改成：

- **只用当前 palette**（`world.ragdolls.jointMatricesModel`），不再使用 `jointMatricesRestPose`
- palette 为空时，自动初始化一份“等价 rest pose”的 palette（但来源是 bindTRS+invBind 计算，而不是读取 `jointMatricesRestPose` 数组），保证一开始就可点选/高亮

## 修改前 / 修改后

- **修改前**
  - `cpuPickJointIndex(...)` 与 `buildOverlayUI(...)` 使用 `skel.jointMatricesRestPose` 计算 joint 位置
  - 编辑后：CPU picking/overlay 仍沿用旋转前位置

- **修改后**
  - `cpuPickJointIndex(...)` 与 `buildOverlayUI(...)` 统一改为：
    - 先确保 palette 存在（必要时初始化）
    - joint 端点位置一律使用：`p_current = palette[i] * float4(p_bind, 1)`
  - 编辑后：CPU picking/overlay 与渲染 rod 的实际位置一致

## 关键实现（代码）

### 1) palette 缺失时初始化（不再依赖 restPose）

```swift
// GameEngine_Ver_1/Runtime/Scenes/Nier2BSkeletonViewerScene.swift
// func ensureEditPaletteInitializedIfNeeded(): 强制保证 palette 存在，供 CPU picking/overlay 使用
private func ensureEditPaletteInitializedIfNeeded() {
    _ = ensureSkeletonDebugLoadedIfNeeded()
    guard let skel = cachedSkeletonDebugData else { return }
    let jointCount = skel.jointParents.count
    if let palette = world.ragdolls.jointMatricesModel[ownerEntity], palette.count == jointCount {
        return
    }
    // Build an initial palette from bind-local TRS + identity extra rotations.
    ensureEditPoseCaches()
    rebuildPaletteAndWriteToWorld()
}
```

### 2) CPU picking：只用 palette 端点

```swift
// GameEngine_Ver_1/Runtime/Scenes/Nier2BSkeletonViewerScene.swift
// func cpuPickJointIndex(...): 删除 restPose 计算，仅用 palette 端点做 ray/segment 距离测试
ensureEditPaletteInitializedIfNeeded()
guard let palette = world.ragdolls.jointMatricesModel[ownerEntity], palette.count == bindPos.count else {
    return nil
}

@inline(__always)
func jointPosModel(_ i: Int) -> SIMD3<Float> {
    let p0 = bindPos[i]
    let hp = simd_mul(palette[i], SIMD4<Float>(p0.x, p0.y, p0.z, 1))
    return SIMD3<Float>(hp.x, hp.y, hp.z)
}
```

### 3) Overlay 高亮/编号：只用 palette 端点投影

```swift
// GameEngine_Ver_1/Runtime/Scenes/Nier2BSkeletonViewerScene.swift
// func buildOverlayUI(ctx:): 删除 restPose jointPosModel，改为 palette-only 端点投影
let bindPos = skel.jointBindPositionsModel
ensureEditPaletteInitializedIfNeeded()
guard let palette = world.ragdolls.jointMatricesModel[ownerEntity], palette.count == bindPos.count else {
    return nil
}

@inline(__always)
func jointPosModel(_ i: Int) -> SIMD3<Float> {
    let p0 = bindPos[i]
    let hp = simd_mul(palette[i], SIMD4<Float>(p0.x, p0.y, p0.z, 1))
    return SIMD3<Float>(hp.x, hp.y, hp.z)
}
```

## 验证点

- 初始未做任何编辑：仍能选中骨骼段并显示 overlay（palette 会被自动初始化）
- 旋转大腿后：\n
  - 点击旋转后位置能选中大腿/小腿\n
  - 高亮线段/点/编号位置与旋转后 rod 一致\n

