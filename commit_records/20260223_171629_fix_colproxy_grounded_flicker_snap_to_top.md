20260223_171629_fix_colproxy_grounded_flicker_snap_to_top

## Summary

- **Problem**: 角色跳上红色障碍物（AABB）后继续移动时，按空格会有概率无法跳跃（jump edge 到来，但控制器那一帧 `grounded==false`）。
- **Diagnosis (from logs)**:
  - 在 `colProxyCompoundOBB` 模式下，`grounded` 主要依赖“发生穿透 -> 计算 MTV -> `contactN.z > 0.7`”。
  - 当角色在箱子顶面上方存在**极小间隙**（数值误差/边缘接触/移动导致瞬时离开），**不产生穿透**，因此没有 MTV，`grounded` 维持/变为 false。
  - 这会导致 jump edge 到来那一帧 `preCtrl grounded=0`，从而跳跃被门控掉（体感：站在箱子上按空格没反应）。
- **Fix**: 在 COL 代理求解中加入“小容差的 resting contact snap（吸附/容差）”，使得：
  - **接近地面/箱顶面但未穿透**时，仍能被稳定判定为 grounded；
  - 同时将 `velocity.z` 钳为 0，避免微下落造成 grounded 抖动。

## Change

- **File**: `GameEngine_Ver_1/Systems/CollisionProxyCharacterSystem.swift`
- **Functions**:
  - `resolveCompoundVsGroundZ0(transform:proxiesModel:grounded:debug:)`
  - `resolveCompoundVsAABB(transform:proxiesModel:aabb:velocity:grounded:debug:)`

### 1) Ground plane snap (resting contact tolerance)

#### Before

- 仅当 `minZ < 0`（穿透地面）才投影并置 `grounded=true`：

```text
if minZ < 0 {
  t.position.z += -minZ
  grounded = true
}
```

#### After

- 新增 `snapEps`：当 `minZ` 处于 \([0, snapEps)\)（极小离地间隙）时，向下吸附并置 grounded：

```92:119:GameEngine_Ver_1/Systems/CollisionProxyCharacterSystem.swift
// Tolerance for stable resting contact (prevents grounded flicker).
let snapEps: Float = 0.004

// If slightly above ground but within tolerance, snap down and keep grounded.
if minZ >= 0, minZ < snapEps {
    t.position.z -= minZ
    grounded = true
    return
}

if minZ < 0 {
    t.position.z += (-minZ)
    grounded = true
}
```

### 2) AABB top-face snap (resting contact without penetration)

#### Before

- 仅当 SAT 检测到穿透并生成 MTV 时，才会修正位置/速度并可能置 grounded。
- 若无穿透（仅是“非常接近顶面”），不会产生 MTV，`grounded` 可能为 false。

#### After

- 新增：
  - `bestTopGap`: 统计 proxy corners 中，落在 AABB 顶面 footprint（XY 范围）的角点到顶面 `aabb.max.z` 的最小正间隙
  - 若无 grounded 且 `bestTopGap < snapEps` 且 `velocity.z <= 0`，则 snap 到顶面并置 grounded。

```121:247:GameEngine_Ver_1/Systems/CollisionProxyCharacterSystem.swift
// Tolerance for "resting contact" on top faces (prevents missing jumps while moving).
let snapEps: Float = 0.006
let xyMargin: Float = 0.002

// Smallest positive gap from any proxy corner to the AABB top plane within XY bounds.
var bestTopGap = Float.greatestFiniteMagnitude

// ... when building world corners:
// if corner within XY footprint, gap = corner.z - aabb.max.z, track min positive

// If no penetrating contact but we are extremely close above the top plane, snap down and ground.
if !grounded,
   bestTopGap.isFinite,
   bestTopGap < snapEps,
   velocity.z <= 0
{
    t.position.z -= bestTopGap
    velocity.z = 0
    grounded = true
}
```

## Notes

- 该 snap 是“resting contact 容差”，目的是避免 grounded 在箱顶面移动时因浮点误差而抖动。
- `snapEps/xyMargin` 是经验参数；如出现“靠近边缘时吸附到箱顶”的误判，可进一步收紧 `xyMargin` 或降低 `snapEps`。

