20260226_205937

## 目标

实现“**点击并拖动选中骨骼的 gizmo 上的某个环（X/Y/Z）→ 旋转该骨骼（local）→ mesh 实时跟随变化**”。

实现约束/行为：

- 旋转影响 **joint local 旋转（影响子树）**
- 拖动模式支持两种并可切换：\n  - **增量式（Delta）**：按帧用拖动增量更新\n  - **绝对式（Absolute）**：用按下参考角到当前角的差值更新\n- **角度吸附**：按住 Shift，按 15° 进行吸附\n- 拖动 gizmo 时不应同时触发相机 orbit 或骨骼 pick（避免输入串扰）

## 实施分两阶段

### 阶段 A：增加配置与状态（为交互与 mesh 变形打地基）

#### 修改前

只有 gizmo 的“绘制”，没有 drag 模式、吸附配置、以及姿态（extra local rot）状态。

#### 修改后

在 `Nier2BSkeletonViewerScene` 增加：

- `GizmoDragMode`（delta/absolute）\n
- `gizmoSnapStepDeg = 15.0`\n
- `GizmoAxis`（x/y/z）\n
- `GizmoDragState`（按下角、上一帧角、累计角、已应用吸附角、起始 extra rot）\n
- Skeleton 编辑缓存：bindLocal（含 TRS 分解）+ per-joint `extraLocalRot`\n

并在 DebugMenu 增加一个 `selectOne`：

```diff
// File: GameEngine_Ver_1/Runtime/Scenes/Nier2BSkeletonViewerScene.swift
// Function: debugMenuSections()
@@
+ .selectOne(
+   id: "viewer.nier2b.skeleton.gizmoDragMode",
+   title: "Gizmo 拖动模式 / Gizmo Drag Mode",
+   options: ["delta","absolute"],
+   get/set: gizmoDragMode
+ )
```

### 阶段 B：实现 gizmo 拖动交互 + 生成 skinning palette 让 mesh 跟随

#### 1) press/drag/release 状态机（macOS）

```diff
// File: GameEngine_Ver_1/Runtime/Scenes/Nier2BSkeletonViewerScene.swift
// Function: update(input:viewportRectPxTopLeft:)
@@
+ // leftPressedEdge/leftReleasedEdge
+ // press: gizmoHitTestAxis -> start drag
+ // drag: gizmoAngleAtPointerPx -> delta/absolute + Shift snap -> apply rotation
+ // release: end drag
+ // while dragging: suppress camera orbit input
```

同时在 `SceneStackGameInstance` 屏蔽“松开鼠标=重新 pick 骨骼”与 hover pick：

```diff
// File: GameEngine_Ver_1/Runtime/SceneStackGameInstance.swift
// Function: tickFrame(ctx:)
@@
+ if viewer.isGizmoDragging { /* skip pick on release */ }
+ if viewer.debugHoverPickEnabled && !viewer.isGizmoDragging { ... }
```

#### 2) gizmo 环命中（CPU）

核心：把鼠标像素反投影成 MODEL 空间射线，和 gizmo 三个环的平面求交；用 `abs(rHit-radius) <= band` 判断命中哪个环，选最小 diff。

```diff
// File: GameEngine_Ver_1/Runtime/Scenes/Nier2BSkeletonViewerScene.swift
// Functions:
// - gizmoRayModel(...)
// - gizmoFrameForJoint(...)
// - gizmoHitTestAxis(...)
// - gizmoAngleAtPointerPx(...)
```

`gizmoFrameForJoint` 复用了 Renderer 的 gizmo 规则（中心=父子中点、basis=joint global 正交化、半径=骨长比例 clamp），保证视觉/交互一致。

#### 3) local 旋转写回 + palette 生成（mesh 实时跟随）

- 维护 per-joint `extraLocalRot[j]`（初始 identity）\n
- 将 bindLocal 的旋转与 extra 合成：`rNew = bindR * extraRot`\n
- 递推 globalAnimated（父乘子）\n
- 生成 palette：`jointMatrix[j] = globalAnimated[j] * inverseBind[j]`\n
- 写回：`world.ragdolls.jointMatricesModel[ownerEntity] = palette`\n

```diff
// File: GameEngine_Ver_1/Runtime/Scenes/Nier2BSkeletonViewerScene.swift
// Functions:
// - ensureEditPoseCaches()
// - rebuildPaletteAndWriteToWorld()
// - applyGizmoRotationDelta(...)
// - applyGizmoRotationAbsolute(...)
```

## 使用方法

1. 先用 picking 选中一个 joint（已默认 CPU picking）\n
2. 点击 gizmo 的 X/Y/Z 环并拖动\n
3. 拖动中按住 Shift：角度以 15° 吸附\n
4. DebugMenu 可切换 `Gizmo 拖动模式`：\n
   - `增量 / Delta`\n
   - `绝对 / Absolute`\n

期望效果：拖动时骨骼与 mesh 实时旋转变形，松开后保持最终姿态；拖动过程中相机不会被 orbit，且不会触发骨骼重新 pick。

