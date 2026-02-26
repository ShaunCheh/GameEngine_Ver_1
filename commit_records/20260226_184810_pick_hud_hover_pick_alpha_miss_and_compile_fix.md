20260226_184810

## 摘要

这次修改围绕“骨骼点击/悬停命中不直观、日志难以关联、以及 `packed` 与 `jointIndex` 口径差 1 导致误解”做了三件事：

- **添加 pick 定位日志**：把请求/渲染/读回/消费串起来，并增加 3×3 邻域统计，快速判定是边界抖动、链路乱序还是视觉误识别。
- **添加 Pick HUD（可视化鼠标指针 → 实际命中骨骼）**：在指针处绘制十字和文本，显示 hover/click 命中的 `jointIndex`、读回的 `packed`、以及 `alpha`（命中判定）。
- **从根因修复 pick ID 编码**：改为 **Alpha 表示 miss/hit**，RGB 允许为 0，从而彻底去掉 `+1/-1` 偏移；并修复由 tuple label 推断导致的编译错误。

## 背景问题

### 现象 1：点击/悬停“感觉点的是 A，但 gizmo 出现在 B”

仅靠肉眼难以确认鼠标像素究竟命中了哪根骨骼（遮挡、边界、或坐标约定都可能造成错觉），因此需要可视化的“指针→命中骨骼”映射。

### 现象 2：HUD 中 `packed(top)=137` 但 `chosen=136`

这是 pick ID 的编码策略导致的口径错位：旧实现为了保留 `0` 作为 miss，做了 `packed = 1 + (...)`，CPU 解码再做 `packed - 1`，从而让 **“原始 packed”** 与 **“解码的 jointIndex”** 永远差 1，造成直观误解。

## 修改 1：Pick 日志链路 + 3×3 邻域统计

### 做法

- 请求侧携带 `serial`（来自 `InputSnapshot.serial`）并在 Renderer/消费端打印。
- 读回侧从“单像素”升级为“**3×3 邻域**”，并打印 `uniqueJoints/top={...}` 统计，判断边界混叠。

### 关键改动（diff 摘要）

```diff
// File: GameEngine_Ver_1/Rendering/Renderer.swift
// Function: Renderer.drawFrame(...) picking readback completed handler
@@
- // Read back 1 pixel
+ // Read back 3x3 neighborhood and histogram
```

## 修改 2：Pick HUD（鼠标指针 → 命中骨骼）

### 入口（DebugMenu 开关）

- 在 `Nier2BSkeletonViewerScene` 的 DebugMenu 增加两个开关：
  - `Pick HUD（指针标注）`
  - `Hover Pick（悬停取样）`

```diff
// File: GameEngine_Ver_1/Runtime/Scenes/Nier2BSkeletonViewerScene.swift
// Function: Nier2BSkeletonViewerScene.debugMenuSections()
@@
+ .toggleBool(id: \"viewer.nier2b.skeleton.pickHud\", title: \"Pick HUD（指针标注）\", ...)
+ .toggleBool(id: \"viewer.nier2b.skeleton.hoverPick\", title: \"Hover Pick（悬停取样）\", ...)
```

### HUD 绘制与 hover picking

- `SceneStackGameInstance.tickFrame(ctx:)` 中：
  - hover 模式下以约 20Hz 请求 `kind:.hover` 的 pick
  - 在 overlay UI 合并阶段追加 HUD 的 `RenderUIDrawList`（十字 + 文本）

```diff
// File: GameEngine_Ver_1/Runtime/SceneStackGameInstance.swift
// Function: SceneStackGameInstance.tickFrame(ctx:)
@@
+ // Hover pick probe (for debugging cursor->bone mapping).
+ if viewer.debugHoverPickEnabled, rawInput.hasPointerPositionPx { ... requestPick(kind: .hover) ... }
@@
+ // Debug Pick HUD: draw cursor crosshair + picked bone info next to the pointer.
+ if viewer.debugPickHudEnabled, rawInput.hasPointerPositionPx { ... RenderUIBuilder ... }
```

## 修改 3：从根因修复 pick ID（Alpha 判定 miss，去掉 +1/-1）

### 修改前的问题

- **修改前**：用 `packed==0` 表示 miss，因此编码端需要 `packed = 1 + (...)`，解码端需要 `packed - 1`。
- **问题**：HUD/日志里看到的 packed 与 jointIndex 存在固有偏移（差 1），并且 `packed==0` 无法表达合法命中（item=0、joint=0）。

### 修改后的方案

- **miss/hit 用 alpha 表示**：
  - miss：render target clearColor 为 `(0,0,0,0)` → `alpha=0`
  - hit：`fragment_main` 固定输出 `alpha=1` → `alpha=255`
- **RGB 只承载 24-bit ID**：`packed = (itemIndex<<12) | jointIndex`（允许 packed=0）

```diff
// File: GameEngine_Ver_1/Rendering/Renderer.swift
// Function: idColor(itemIndex:jointIndex:)
@@
- let packed = UInt32(1) + (ii << 12) | ji
+ let packed = (ii << 12) | ji
```

```diff
// File: GameEngine_Ver_1/Rendering/Renderer.swift
// Function: picking readback decode
@@
- if packed == 0 { return }
- let v = packed - 1
- let itemIndex = Int((v >> 12) & 0xFFF)
- let jointIndex = Int(v & 0xFFF)
+ if alphaChosen == 0 { return }
+ let itemIndex = Int((packed >> 12) & 0xFFF)
+ let jointIndex = Int(packed & 0xFFF)
```

### 同步到 HUD：按 alpha 判断命中

```diff
// File: GameEngine_Ver_1/Runtime/SceneStackGameInstance.swift
// Function: Pick HUD decodeJoint(...)
@@
- func decodeJoint(_ packed: UInt32) -> Int? { if packed==0 return nil; return Int((packed-1)&0xFFF) }
+ func decodeJoint(packed: UInt32, alpha: UInt8) -> Int? { if alpha==0 return nil; return Int(packed & 0xFFF) }
```

## 编译错误与修复

### 错误

编译报错：

```text
/Users/shaun/.../Renderer.swift:1174:54 Value of tuple type '(UInt32, UInt8)' has no member 'packed24'
```

### 原因

`readPackedAndAlpha(...)` 返回的是带 label 的 tuple `(packed24: UInt32, a: UInt8)`，但三元表达式的“默认分支”写成了 `(0, 0)`，Swift 推断成无 label 的 `(UInt32, UInt8)`，导致 `pa.packed24` 失效。

### 修复

把默认值改为带 label 的 tuple：

```diff
// File: GameEngine_Ver_1/Rendering/Renderer.swift
// Function: picking readback decode (pa/pb default tuple)
@@
- : (0, 0)
+ : (packed24: 0, a: 0)
```

## 使用与验证

1. 进入 `角色骨架 / Character Skeleton` Scene。
2. 打开 DebugMenu：
   - 勾选 **Pick HUD（指针标注）**
   - 可选勾选 **Hover Pick（悬停取样）**
3. 将鼠标移到骨骼上观察 HUD：
   - 命中时 `a(top=255, ...)`，并且 `packed(top)` 的低 12 位应与 `chosen` 一致（不再差 1）
   - 空白处应 `a(top=0, ...)`（miss）

