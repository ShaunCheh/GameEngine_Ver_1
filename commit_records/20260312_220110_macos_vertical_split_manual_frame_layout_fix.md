# 20260312_220110_macos_vertical_split_manual_frame_layout_fix

## 背景

这次记录的是刚刚针对 `FBX/GLB` 预览面板 `mesh/log` 折叠异常所做的根因修复。

前一版虽然已经支持 `mesh/log` 双折叠，但 `VerticalSplitContainerView_macOS` 的内部实现仍然是在 `layout()` 里修改 Auto Layout 约束常量，而不是在同一轮布局里直接得到新的 host frame。结果就是：

- section 状态已经切换了；
- header/body 的显隐也已经切换了；
- 但 `topHostView` / `bottomHostView` 的实际 frame 还停留在上一轮；
- 直到下一次窗口 resize 或新的布局轮次，界面才“恢复正常”。

所以这次不是做最小补丁，而是把 split 容器的内部布局机制从“约束常量驱动”改成“手动 frame 驱动”，让状态变化和实际几何结果在同一轮 `layout()` 内闭环。

## 时间戳来源

```bash
# 文件路径: system date
# 函数: shell command
# 作用: 生成本次记录文件的时间戳前缀
date +%Y%m%d_%H%M%S
```

执行结果：`20260312_220110`

## 涉及文件

- `GameEngine_Ver_1/MotionEditorApp/UI/macOS/VerticalSplitContainerView_macOS.swift`

## 修改前

修改前的核心特征是：split 内部三块区域 `topHostView`、`dividerView`、`bottomHostView` 都挂在 Auto Layout 上，`layout()` 只是去修改约束常量。

这意味着 `isTopCollapsed` / `isBottomCollapsed` 改了以后，约束的“目标值”虽然更新了，但依赖这些约束求解出来的真实 frame 不一定会在当前这一次 `layout()` 里同步落地。

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/UI/macOS/VerticalSplitContainerView_macOS.swift
// 函数: layout() / commonInit() / applyTopHeightFromCurrentState() / updateBottomHostConstraints(forBothCollapsed:) / updateDividerVisibility()
// 作用: 修改前通过约束常量驱动 split 内部布局；pane 状态变化后，真实 frame 仍依赖后续 Auto Layout 求解
override func layout() {
    super.layout()
    applyTopHeightFromCurrentState()
}

private func commonInit() {
    topHostView.translatesAutoresizingMaskIntoConstraints = false
    bottomHostView.translatesAutoresizingMaskIntoConstraints = false
    dividerView.translatesAutoresizingMaskIntoConstraints = false
    dividerLine.translatesAutoresizingMaskIntoConstraints = false
    dividerGrip.translatesAutoresizingMaskIntoConstraints = false

    addSubview(topHostView)
    addSubview(dividerView)
    addSubview(bottomHostView)

    // 这几个约束对象就是旧实现的“真实布局来源”。
    let dividerH = dividerView.heightAnchor.constraint(equalToConstant: dividerThickness)
    dividerThicknessConstraint = dividerH

    let topH = topHostView.heightAnchor.constraint(equalToConstant: 200)
    topHeightConstraint = topH
    let bottomH = bottomHostView.heightAnchor.constraint(equalToConstant: 200)
    bottomHeightConstraint = bottomH
    let bottomToBottom = bottomHostView.bottomAnchor.constraint(equalTo: bottomAnchor)
    bottomToBottomConstraint = bottomToBottom

    NSLayoutConstraint.activate([
        topHostView.leadingAnchor.constraint(equalTo: leadingAnchor),
        topHostView.trailingAnchor.constraint(equalTo: trailingAnchor),
        topHostView.topAnchor.constraint(equalTo: topAnchor),
        topH,

        dividerView.leadingAnchor.constraint(equalTo: leadingAnchor),
        dividerView.trailingAnchor.constraint(equalTo: trailingAnchor),
        dividerView.topAnchor.constraint(equalTo: topHostView.bottomAnchor),
        dividerH,

        bottomHostView.leadingAnchor.constraint(equalTo: leadingAnchor),
        bottomHostView.trailingAnchor.constraint(equalTo: trailingAnchor),
        bottomHostView.topAnchor.constraint(equalTo: dividerView.bottomAnchor),
        bottomToBottom,
    ])
}

private func applyTopHeightFromCurrentState() {
    updateDividerVisibility()
    let totalHeight = max(0, bounds.height)
    let bothCollapsed = isTopCollapsed && isBottomCollapsed
    updateBottomHostConstraints(forBothCollapsed: bothCollapsed)

    if bothCollapsed {
        let topHeight = min(max(0, collapsedTopSizePt), totalHeight)
        let remaining = max(0, totalHeight - topHeight)
        let bottomHeight = min(max(0, collapsedBottomSizePt), remaining)

        // 修改前这里仍然只是改约束常量，不是直接给 host view 落 frame。
        topHeightConstraint?.constant = topHeight
        bottomHeightConstraint?.constant = bottomHeight
        return
    }

    let avail = availableSplitHeight()
    let nextTopHeight: CGFloat
    if isTopCollapsed {
        nextTopHeight = min(max(0, collapsedTopSizePt), avail)
    } else if isBottomCollapsed {
        let collapsedBottom = min(max(0, collapsedBottomSizePt), avail)
        nextTopHeight = max(0, avail - collapsedBottom)
    } else {
        let desired = avail * storedExpandedTopRatio
        nextTopHeight = clampTopHeight(desired, avail: avail)
    }

    // 单折叠/双展开也同样只是改约束常量。
    topHeightConstraint?.constant = nextTopHeight
}

private func updateBottomHostConstraints(forBothCollapsed bothCollapsed: Bool) {
    // 双折叠时切换底部约束组合，但依然依赖 Auto Layout 在后续轮次解出 frame。
    bottomToBottomConstraint?.isActive = !bothCollapsed
    bottomHeightConstraint?.isActive = bothCollapsed
}

private func updateDividerVisibility() {
    let visible = (!isTopCollapsed && !isBottomCollapsed)
    dividerView.isHidden = !visible
    dividerThicknessConstraint?.constant = currentDividerThickness()
}
```

拖拽逻辑和调试摘要也建立在“约束常量就是当前布局”的假设上：

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/UI/macOS/VerticalSplitContainerView_macOS.swift
// 函数: debugLayoutSummary() / onDividerPan(_:)
// 作用: 修改前调试信息读的是约束 constant，拖拽过程中也直接修改 topHeightConstraint
func debugLayoutSummary() -> String {
    let topHeight = topHeightConstraint?.constant ?? -1
    let bottomHeight = bottomHeightConstraint?.constant ?? -1
    let dividerHeight = dividerThicknessConstraint?.constant ?? -1
    let dividerVisible = !dividerView.isHidden
    let bottomToBottomActive = bottomToBottomConstraint?.isActive ?? false
    let bottomHeightActive = bottomHeightConstraint?.isActive ?? false
    return "bounds=... topH=\\(fmtScalar(topHeight)) bottomH=\\(fmtScalar(bottomHeight)) dividerH=\\(fmtScalar(dividerHeight)) bottomToBottomActive=\\(bottomToBottomActive) bottomHeightActive=\\(bottomHeightActive)"
}

@objc private func onDividerPan(_ g: NSPanGestureRecognizer) {
    guard !isTopCollapsed, !isBottomCollapsed else { return }
    let t = g.translation(in: self)
    g.setTranslation(.zero, in: self)

    let avail = availableSplitHeight()
    guard avail > 1 else { return }

    let cur = topHeightConstraint?.constant
        ?? clampTopHeight(avail * storedExpandedTopRatio, avail: avail)
    let next = clampTopHeight(cur - t.y, avail: avail)

    // 拖拽过程中继续直接写约束 constant。
    topHeightConstraint?.constant = next
    setExpandedTopRatio(next / avail, notify: true)

    needsLayout = true
    layoutSubtreeIfNeeded()
}
```

### 修改前的问题归纳

- split 内部布局结果分成了“两步”：
  1. 当前轮 `layout()` 改约束常量；
  2. 后续 Auto Layout 再把 host frame 真正解出来。
- 当 panel 的 section header/body 在当前轮已经根据新状态切换时，host frame 仍可能是旧值，于是就会出现 header 消失、空间不回收、切回后要靠 resize 才恢复的现象。

## 修改后

修改后的核心变化是：`VerticalSplitContainerView_macOS` 内部不再用 Auto Layout 约束去描述三块区域的几何关系，而是在 `layout()` 里直接算出并写入：

- `topHostView.frame`
- `dividerView.frame`
- `bottomHostView.frame`

这样 split 自己就能在同一轮布局里把几何结果落地，不再把关键几何求解延迟到下一轮。

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/UI/macOS/VerticalSplitContainerView_macOS.swift
// 函数: layout() / commonInit() / applyPaneFrames() / resolvePaneFrames() / stackedPaneFrames(...)
// 作用: 修改后 split 容器直接在当前 layout() 里计算并写入三段 frame，消除约束常量和真实 frame 的时序错位
override func layout() {
    super.layout()
    applyPaneFrames()
}

private func commonInit() {
    // 这里只保留 dividerLine / dividerGrip 的内部约束；
    // topHostView / dividerView / bottomHostView 不再依赖外部约束组合决定相对位置。
    dividerLine.translatesAutoresizingMaskIntoConstraints = false
    dividerGrip.translatesAutoresizingMaskIntoConstraints = false

    addSubview(topHostView)
    addSubview(dividerView)
    addSubview(bottomHostView)
    dividerView.addSubview(dividerLine)
    dividerView.addSubview(dividerGrip)

    NSLayoutConstraint.activate([
        dividerLine.centerYAnchor.constraint(equalTo: dividerView.centerYAnchor),
        dividerLine.leadingAnchor.constraint(equalTo: dividerView.leadingAnchor),
        dividerLine.trailingAnchor.constraint(equalTo: dividerView.trailingAnchor),
        dividerLine.heightAnchor.constraint(equalToConstant: 1.0),

        dividerGrip.centerXAnchor.constraint(equalTo: dividerView.centerXAnchor),
        dividerGrip.centerYAnchor.constraint(equalTo: dividerView.centerYAnchor),
        dividerGrip.widthAnchor.constraint(equalToConstant: 36),
        dividerGrip.heightAnchor.constraint(equalToConstant: 4),
    ])
}

private func applyPaneFrames() {
    let frames = resolvePaneFrames()

    // 同一轮 layout 内直接写入 host frame。
    topHostView.frame = frames.top
    dividerView.frame = frames.divider
    bottomHostView.frame = frames.bottom
    updateDividerVisibility()
}

private func resolvePaneFrames() -> PaneFrames {
    let totalHeight = max(0, bounds.height)
    let width = max(0, bounds.width)

    if isTopCollapsed && isBottomCollapsed {
        // 双折叠时显式保留两个 header 高度，不再通过切换约束组合间接表达。
        let topHeight = min(max(0, collapsedTopSizePt), totalHeight)
        let remaining = max(0, totalHeight - topHeight)
        let bottomHeight = min(max(0, collapsedBottomSizePt), remaining)
        return stackedPaneFrames(
            width: width,
            totalHeight: totalHeight,
            topHeight: topHeight,
            dividerHeight: 0,
            bottomHeight: bottomHeight
        )
    }

    let dividerHeight = currentDividerThickness()
    let topHeight: CGFloat
    let bottomHeight: CGFloat
    if isTopCollapsed {
        topHeight = min(max(0, collapsedTopSizePt), max(0, totalHeight - dividerHeight))
        bottomHeight = max(0, totalHeight - topHeight - dividerHeight)
    } else if isBottomCollapsed {
        bottomHeight = min(max(0, collapsedBottomSizePt), max(0, totalHeight - dividerHeight))
        topHeight = max(0, totalHeight - bottomHeight - dividerHeight)
    } else {
        let avail = max(0, totalHeight - dividerHeight)
        let desiredTopHeight = avail * storedExpandedTopRatio
        topHeight = clampTopHeight(desiredTopHeight, avail: avail)
        bottomHeight = max(0, totalHeight - topHeight - dividerHeight)
    }

    return stackedPaneFrames(
        width: width,
        totalHeight: totalHeight,
        topHeight: topHeight,
        dividerHeight: dividerHeight,
        bottomHeight: bottomHeight
    )
}

private func stackedPaneFrames(
    width: CGFloat,
    totalHeight: CGFloat,
    topHeight: CGFloat,
    dividerHeight: CGFloat,
    bottomHeight: CGFloat
) -> PaneFrames {
    var cursorY = totalHeight
    let resolvedTopHeight = max(0, topHeight)
    let resolvedDividerHeight = max(0, dividerHeight)
    let resolvedBottomHeight = max(0, bottomHeight)

    let topFrame = CGRect(
        x: 0,
        y: max(0, cursorY - resolvedTopHeight),
        width: width,
        height: resolvedTopHeight
    )
    cursorY -= resolvedTopHeight

    let dividerFrame = CGRect(
        x: 0,
        y: max(0, cursorY - resolvedDividerHeight),
        width: width,
        height: resolvedDividerHeight
    )
    cursorY -= resolvedDividerHeight

    let bottomFrame = CGRect(
        x: 0,
        y: max(0, cursorY - resolvedBottomHeight),
        width: width,
        height: resolvedBottomHeight
    )

    return PaneFrames(
        top: topFrame,
        divider: dividerFrame,
        bottom: bottomFrame
    )
}
```

对应地，拖拽和诊断也一起切到“以真实 frame 为准”：

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/UI/macOS/VerticalSplitContainerView_macOS.swift
// 函数: debugLayoutSummary() / onDividerPan(_:) / updateDividerVisibility()
// 作用: 修改后调试摘要直接读取实际 frame；拖拽基于当前 topHostView.frame.height 计算，避免继续依赖旧约束常量
func debugLayoutSummary() -> String {
    let topHeight = topHostView.frame.height
    let bottomHeight = bottomHostView.frame.height
    let dividerHeight = dividerView.frame.height
    let dividerVisible = !dividerView.isHidden
    return "bounds=... topH=\\(fmtScalar(topHeight)) bottomH=\\(fmtScalar(bottomHeight)) dividerH=\\(fmtScalar(dividerHeight))"
}

@objc private func onDividerPan(_ g: NSPanGestureRecognizer) {
    guard !isTopCollapsed, !isBottomCollapsed else { return }
    let t = g.translation(in: self)
    g.setTranslation(.zero, in: self)

    let avail = availableSplitHeight()
    guard avail > 1 else { return }

    let cur = topHostView.frame.height > 0
        ? topHostView.frame.height
        : clampTopHeight(avail * storedExpandedTopRatio, avail: avail)
    let next = clampTopHeight(cur - t.y, avail: avail)

    // 拖拽不再先写约束，而是更新 ratio 后立即触发布局，当前轮就能得到新的 frame。
    setExpandedTopRatio(next / avail, notify: true)

    needsLayout = true
    layoutSubtreeIfNeeded()
}

private func updateDividerVisibility() {
    let visible = (!isTopCollapsed && !isBottomCollapsed)
    dividerView.isHidden = !visible
}
```

## 修改结果

这次修改后，`VerticalSplitContainerView_macOS` 的内部几何语义变成了：

- 双展开：按 `storedExpandedTopRatio` 与最小高度约束直接计算上下两段 frame；
- 上折叠：顶部保留 `collapsedTopSizePt`，底部吃掉其余空间；
- 下折叠：底部保留 `collapsedBottomSizePt`，顶部吃掉其余空间；
- 双折叠：只保留两个 header 对应的高度，中间 divider 高度为 `0`；
- 拖拽分割条：读取当前真实 top frame 高度，更新 ratio 后当轮重排。

对上层 `MotionEditorSearchablePreviewPanelBase_macOS` 和 `MotionEditorLayoutState` 没有新增侵入式修改；这次修复只收敛在 split 内核层。

## 验证

本次修改后已做的静态验证：

- 相关文件 lints：通过
- `swiftc -typecheck GameEngine_Ver_1/MotionEditorApp/UI/macOS/VerticalSplitContainerView_macOS.swift`：通过

未在这份记录里附带 gif diff；回归重点应放在以下交互路径：

- 进入 `FBX` 或 `GLB` 面板后的初始布局是否直接正确；
- `Meshes` 收起后 header 是否仍可见、`Logs` 是否立即补位；
- `Meshes` 再展开后空间是否立即恢复；
- `Meshes` / `Logs` 双折叠后是否稳定保留两个 header；
- 双展开状态下拖拽分割条是否仍保持原有比例记忆行为。
