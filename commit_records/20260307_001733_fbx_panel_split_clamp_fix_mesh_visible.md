20260307_001733_fbx_panel_split_clamp_fix_mesh_visible

## Summary

- **问题（macOS）**：初始窗口尺寸下，FBX 面板上方 mesh 列表区域不显示；窗口拉大到一定程度才出现。
- **根因**：自研 `VerticalSplitContainerView_*` 的 `clampTopHeight()` 在 `avail < minBottomSizePt` 时把 `top` clamp 到 0，导致 mesh 区域被压没。
- **修复**：调整 `clampTopHeight()` 策略：当空间不足以同时满足 `minTop + minBottom` 时，**允许 bottom 低于 minBottom**，确保 top 不会塌缩到 0（iOS/macOS 同步）。

> 时间戳来源：系统命令 `date "+%Y%m%d_%H%M%S"` 输出。

## 变更文件

- `GameEngine_Ver_1/MotionEditorApp/UI/iOS/VerticalSplitContainerView_iOS.swift`
- `GameEngine_Ver_1/MotionEditorApp/UI/macOS/VerticalSplitContainerView_macOS.swift`

## 1) 根因：tight height 下 top 被 clamp 到 0

当 split 容器可用高度 `avail` 小于 `minBottomSizePt` 时：

- `maxTop = max(0, avail - minBottomSizePt)` 会变成 `0`
- top（mesh）最终被 clamp 到 0

这就解释了：**初始窗口高度较小时 mesh 列表消失**，而拉大窗口后 `avail` 变大，mesh 才重新出现。

## 2) 修改前后对比（Before/After）

### iOS：`VerticalSplitContainerView_iOS.clampTopHeight(_:avail:)`

#### Before（bottom 强保 minBottom，导致 top 可能变 0）

```swift
// Path: GameEngine_Ver_1/MotionEditorApp/UI/iOS/VerticalSplitContainerView_iOS.swift
// Function: clampTopHeight(_:avail:)
// Before: avail < minBottomSizePt 时 maxTop=0 => top 被 clamp 到 0
private func clampTopHeight(_ desired: CGFloat, avail: CGFloat) -> CGFloat {
    if avail <= 0 { return 0 }
    let maxTop = max(0, avail - minBottomSizePt)
    let minTop = min(minTopSizePt, maxTop)
    return min(maxTop, max(minTop, desired))
}
```

#### After（空间不足时 bottom 允许缩小，top 不塌缩）

```swift
// Path: GameEngine_Ver_1/MotionEditorApp/UI/iOS/VerticalSplitContainerView_iOS.swift
// Function: clampTopHeight(_:avail:)
// After: 空间不足时允许 bottom < minBottom，确保 top 至少保留 minTop（或占满 avail）
private func clampTopHeight(_ desired: CGFloat, avail: CGFloat) -> CGFloat {
    if avail <= 0 { return 0 }
    // If available space can't satisfy minTop+minBottom simultaneously,
    // let bottom shrink below minBottom so top never collapses to 0.
    let minTopEffective = min(minTopSizePt, avail)
    if avail >= (minTopSizePt + minBottomSizePt) {
        let minAllowedTop = minTopSizePt
        let maxAllowedTop = max(0, avail - minBottomSizePt)
        return min(maxAllowedTop, max(minAllowedTop, desired))
    } else {
        let minAllowedTop = minTopEffective
        let maxAllowedTop = avail // bottom can shrink to 0 in tight layouts
        return min(maxAllowedTop, max(minAllowedTop, desired))
    }
}
```

### macOS：`VerticalSplitContainerView_macOS.clampTopHeight(_:avail:)`

#### Before（同样会把 top clamp 到 0）

```swift
// Path: GameEngine_Ver_1/MotionEditorApp/UI/macOS/VerticalSplitContainerView_macOS.swift
// Function: clampTopHeight(_:avail:)
// Before: avail < minBottomSizePt 时 maxTop=0 => top 被 clamp 到 0
private func clampTopHeight(_ desired: CGFloat, avail: CGFloat) -> CGFloat {
    if avail <= 0 { return 0 }
    let maxTop = max(0, avail - minBottomSizePt)
    let minTop = min(minTopSizePt, maxTop)
    return min(maxTop, max(minTop, desired))
}
```

#### After（tight height 时优先保证 top，可压缩 bottom）

```swift
// Path: GameEngine_Ver_1/MotionEditorApp/UI/macOS/VerticalSplitContainerView_macOS.swift
// Function: clampTopHeight(_:avail:)
// After: 空间不足时允许 bottom < minBottom，确保 top 至少保留 minTop（或占满 avail）
private func clampTopHeight(_ desired: CGFloat, avail: CGFloat) -> CGFloat {
    if avail <= 0 { return 0 }
    // If available space can't satisfy minTop+minBottom simultaneously,
    // let bottom shrink below minBottom so top never collapses to 0.
    let minTopEffective = min(minTopSizePt, avail)
    if avail >= (minTopSizePt + minBottomSizePt) {
        let minAllowedTop = minTopSizePt
        let maxAllowedTop = max(0, avail - minBottomSizePt)
        return min(maxAllowedTop, max(minAllowedTop, desired))
    } else {
        let minAllowedTop = minTopEffective
        let maxAllowedTop = avail // bottom can shrink to 0 in tight layouts
        return min(maxAllowedTop, max(minAllowedTop, desired))
    }
}
```

