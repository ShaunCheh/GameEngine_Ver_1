---
name: 修复FBX面板初始mesh不可见
overview: 修复 macOS 初始窗口尺寸下 FBX 面板 mesh 列表不可见：调整自研 VerticalSplitContainer 的 clamp 逻辑，在空间不足时允许 bottom 低于 minBottom，保证 top 至少保留 minTop，从根因消除 top 被压到 0 的情况（iOS/macOS 同步）。
todos:
  - id: update-clamp-macos
    content: 更新 `VerticalSplitContainerView_macOS.clampTopHeight(_:avail:)`：空间不足时 bottom 可低于 minBottom，确保 top 不会被 clamp 到 0
    status: pending
  - id: update-clamp-ios
    content: 同步更新 `VerticalSplitContainerView_iOS.clampTopHeight(_:avail:)`，保持 iOS/macOS 行为一致
    status: pending
  - id: verify-macos-initial-size
    content: 在 macOS 初始窗口尺寸下验证 FBX 面板 mesh 列表可见；并验证拖拽与窗口 resize 不回弹/不抖动
    status: pending
  - id: run-lints
    content: 对修改的 iOS/macOS split 文件运行 lint，确保无新增诊断
    status: pending
isProject: false
---

# 修复 FBX 面板初始 mesh 不可见（自研 split clamp）

## 现象与根因

- **现象（macOS）**：初始窗口尺寸下，FBX 面板上方 mesh 列表区域不显示；把窗口拉大到一定程度才出现。
- **根因**：`VerticalSplitContainerView_macOS` 目前的 `clampTopHeight()` 计算 `maxTop = max(0, avail - minBottomSizePt)`；当 split 可用高度 `avail < minBottomSizePt` 时，`maxTop == 0`，top（mesh）被 clamp 到 0。
- **触发条件**：宿主对 FBX 面板有最小高度（`MotionEditorEngine.swift` 中 `p.height >= 320`），面板上方还有多行控件占高，导致分给 split 的高度很可能 < 200，从而触发 `top=0`。

## 修复目标（策略）

- **策略（你已选择）**：修改 `VerticalSplitContainerView_`* 的 clamp 规则：当空间不足以同时满足 `minTop + minBottom` 时，**允许 bottom 低于 minBottom**，优先保证 top 至少有 `minTop`（或在极端情况下至少可见）。
- **范围**：iOS/macOS 两端同步修改，保证行为一致；不依赖提高面板整体最小高度。

## 设计要点（新 clamp 逻辑）

- 定义 `avail = containerHeight - dividerThickness`。
- 计算有效最小值（避免因为 minBottom 过大把 top 压成 0）：
  - `minTopEffective = min(minTopSizePt, avail)`
  - `minBottomEffective = min(minBottomSizePt, max(0, avail - minTopEffective))`
  - top 高度允许区间：`[minTopEffective, avail - minBottomEffective]`
- 在 `applyTopHeightFromRatioIfNeeded()` 与 `onDividerPan()` 都使用同一套 `clampTopHeight()`，确保：
  - 初始布局（ratio 应用）时不会把 top 压没
  - 拖拽 divider 时也不会出现反向/跳变

## 需要修改的文件

- `GameEngine_Ver_1/MotionEditorApp/UI/macOS/VerticalSplitContainerView_macOS.swift`
  - 更新 `clampTopHeight(_:avail:)`（必要）
  - 确认 `applyTopHeightFromRatioIfNeeded()` 在空间不足时也能得到稳定的 topHeight
- `GameEngine_Ver_1/MotionEditorApp/UI/iOS/VerticalSplitContainerView_iOS.swift`
  - 同步更新 `clampTopHeight(_:avail:)`

## 验收与验证

- **macOS**：在初始窗口尺寸（不手动拉大）打开 FBX 面板，mesh 列表区域应始终可见（至少 `minTop`），不再需要拉大窗口。
- **拖拽**：divider 拖拽过程中 top/bottom 高度变化连续、不卡顿；在高度很小的情况下 bottom 允许被压缩，但不会导致 top=0。
- **自适应**：窗口 resize 时（变大/变小），ratio 重新应用后不会把 top 压没。
- **静态检查**：对上述两个文件跑 lints，确认无新诊断。

