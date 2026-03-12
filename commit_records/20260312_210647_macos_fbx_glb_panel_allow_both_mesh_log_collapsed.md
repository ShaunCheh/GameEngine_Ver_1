# 20260312_210647_macos_fbx_glb_panel_allow_both_mesh_log_collapsed

## 背景

这次记录对应的是上一轮 `FBX/GLB` 面板 `mesh/log` 可展开收起实现之后的一个跟进修正。

上一版实现里，我人为加了一个交互约束：`Meshes` 和 `Logs` 不能同时折叠，至少要保留一个 section 展开。你明确要求取消这个限制，所以这轮修改的目标不是“删一个 if 就结束”，而是把“双折叠”补成容器层、状态层、交互层都真正支持的状态。

## 时间戳来源

```bash
# 文件路径: system date
# 函数: shell command
# 作用: 生成本次 commit record 的时间戳前缀
date +"%Y%m%d_%H%M%S"
```

执行结果：`20260312_210647`

## 涉及文件

- `GameEngine_Ver_1/MotionEditorApp/Engine/MotionEditorLayoutState.swift`
- `GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorSearchablePreviewPanelBase_macOS.swift`
- `GameEngine_Ver_1/MotionEditorApp/UI/macOS/VerticalSplitContainerView_macOS.swift`

## 修改前的核心问题

修改前的问题不是“少一个允许双折叠的开关”，而是这套逻辑在三层都把“双折叠”当成非法状态：

1. 交互层在点击 section header 时，禁止把最后一个展开的 section 也折叠掉。
2. 状态层在 `MotionEditorLayoutState` 里对 `isMeshSectionExpanded == false && isLogSectionExpanded == false` 做回退清洗。
3. 容器层在 `VerticalSplitContainerView_macOS` 里把“双折叠”归一化回单折叠，因此即使上层传入双折叠，也无法稳定承载该布局。

所以这轮要改的是：让“双折叠”成为正式布局状态，而不是只在 UI 层面放开点击。

## 修改1：状态层允许保存“双折叠”布局

### 修改前

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/Engine/MotionEditorLayoutState.swift
// 函数: sanitizedPreviewPanelLayout(_:fallback:)
// 作用: 修改前把“mesh/log 同时折叠”视为非法状态，并强制回退到旧状态
private func sanitizedPreviewPanelLayout(
    _ state: PreviewPanelLayoutState,
    fallback: PreviewPanelLayoutState
) -> PreviewPanelLayoutState {
    let resolvedRatio = clampedPreviewPanelTopRatio(
        state.expandedTopRatio,
        fallback: fallback.expandedTopRatio
    )

    if state.isMeshSectionExpanded || state.isLogSectionExpanded {
        return PreviewPanelLayoutState(
            isMeshSectionExpanded: state.isMeshSectionExpanded,
            isLogSectionExpanded: state.isLogSectionExpanded,
            expandedTopRatio: resolvedRatio
        )
    }

    // 双折叠会被退回到 fallback，导致状态层根本存不住这个布局。
    return PreviewPanelLayoutState(
        isMeshSectionExpanded: fallback.isMeshSectionExpanded,
        isLogSectionExpanded: fallback.isLogSectionExpanded,
        expandedTopRatio: resolvedRatio
    )
}
```

### 修改后

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/Engine/MotionEditorLayoutState.swift
// 函数: sanitizedPreviewPanelLayout(_:fallback:)
// 作用: 修改后只继续清洗 ratio，不再禁止 mesh/log 同时折叠
private func sanitizedPreviewPanelLayout(
    _ state: PreviewPanelLayoutState,
    fallback: PreviewPanelLayoutState
) -> PreviewPanelLayoutState {
    let resolvedRatio = clampedPreviewPanelTopRatio(
        state.expandedTopRatio,
        fallback: fallback.expandedTopRatio
    )

    // 这里不再回退双折叠状态，LayoutState 现在可以正式保存 headers-only 布局。
    return PreviewPanelLayoutState(
        isMeshSectionExpanded: state.isMeshSectionExpanded,
        isLogSectionExpanded: state.isLogSectionExpanded,
        expandedTopRatio: resolvedRatio
    )
}
```

### 说明

这一步解决的是“状态存不住”的问题。只有先允许 `LayoutState` 正式表达双折叠，后面的 UI 和容器行为才有意义。

## 修改2：交互层移除“至少保留一个展开”的限制

### 修改前

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorSearchablePreviewPanelBase_macOS.swift
// 函数: toggleSectionLayout(isMeshSection:)
// 作用: 修改前点击 section header 时，会阻止把最后一个展开的 section 也折叠掉
private func toggleSectionLayout(isMeshSection: Bool) {
    var state = layoutState.getPreviewPanelLayout(source: previewSource)
    if isMeshSection {
        let next = !state.isMeshSectionExpanded
        if !next && !state.isLogSectionExpanded {
            statusLabel.stringValue = "At least one section must remain expanded."
            return
        }
        state.isMeshSectionExpanded = next
        layoutState.setPreviewPanelLayout(state, source: previewSource)
        applyPreviewPanelLayoutState()
        statusLabel.stringValue = next ? "Meshes expanded." : "Meshes collapsed."
        return
    }

    let next = !state.isLogSectionExpanded
    if !next && !state.isMeshSectionExpanded {
        statusLabel.stringValue = "At least one section must remain expanded."
        return
    }
    state.isLogSectionExpanded = next
    layoutState.setPreviewPanelLayout(state, source: previewSource)
    applyPreviewPanelLayoutState()
    statusLabel.stringValue = next ? "Logs expanded." : "Logs collapsed."
}
```

### 修改后

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorSearchablePreviewPanelBase_macOS.swift
// 函数: toggleSectionLayout(isMeshSection:) / panelSectionStatusText(expanded:expandedText:collapsedText:)
// 作用: 修改后允许两侧都折叠，并在双折叠时给出明确状态文案
private func toggleSectionLayout(isMeshSection: Bool) {
    var state = layoutState.getPreviewPanelLayout(source: previewSource)
    if isMeshSection {
        let next = !state.isMeshSectionExpanded
        state.isMeshSectionExpanded = next
        layoutState.setPreviewPanelLayout(state, source: previewSource)
        applyPreviewPanelLayoutState()
        statusLabel.stringValue = panelSectionStatusText(
            expanded: next,
            expandedText: "Meshes expanded.",
            collapsedText: "Meshes collapsed."
        )
        return
    }

    let next = !state.isLogSectionExpanded
    state.isLogSectionExpanded = next
    layoutState.setPreviewPanelLayout(state, source: previewSource)
    applyPreviewPanelLayoutState()
    statusLabel.stringValue = panelSectionStatusText(
        expanded: next,
        expandedText: "Logs expanded.",
        collapsedText: "Logs collapsed."
    )
}

private func panelSectionStatusText(
    expanded: Bool,
    expandedText: String,
    collapsedText: String
) -> String {
    let state = layoutState.getPreviewPanelLayout(source: previewSource)
    if !state.isMeshSectionExpanded && !state.isLogSectionExpanded {
        // 双折叠时明确告诉用户当前是 headers-only 状态。
        return "All sections collapsed."
    }
    return expanded ? expandedText : collapsedText
}
```

### 说明

这一步解决的是“用户点不到”的问题。现在 header 点击行为和状态层定义一致，用户可以真正进入双折叠状态。

## 修改3：容器层补齐“双折叠 = 仅保留两个 header”的布局语义

### 修改前

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/UI/macOS/VerticalSplitContainerView_macOS.swift
// 函数: applyPaneState(...) / resolvePaneCollapseState(topCollapsed:bottomCollapsed:)
// 作用: 修改前 split 容器会把双折叠归一化掉，因此容器层无法承载 headers-only 布局
func applyPaneState(
    topCollapsed: Bool,
    bottomCollapsed: Bool,
    expandedTopRatio: CGFloat? = nil
) {
    let resolved = resolvePaneCollapseState(
        topCollapsed: topCollapsed,
        bottomCollapsed: bottomCollapsed
    )
    if let expandedTopRatio {
        setExpandedTopRatio(expandedTopRatio, notify: false)
    }
    isTopCollapsed = resolved.topCollapsed
    isBottomCollapsed = resolved.bottomCollapsed
    invalidateSplitLayout()
}

private func resolvePaneCollapseState(
    topCollapsed: Bool,
    bottomCollapsed: Bool
) -> (topCollapsed: Bool, bottomCollapsed: Bool) {
    guard topCollapsed && bottomCollapsed else {
        return (topCollapsed, bottomCollapsed)
    }
    if isTopCollapsed && !isBottomCollapsed {
        return (true, false)
    }
    if !isTopCollapsed && isBottomCollapsed {
        return (false, true)
    }
    return (true, false)
}
```

### 修改后

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/UI/macOS/VerticalSplitContainerView_macOS.swift
// 函数: applyPaneState(...) / commonInit() / applyTopHeightFromCurrentState() / updateBottomHostConstraints(forBothCollapsed:)
// 作用: 修改后 split 容器正式支持双折叠，并通过额外的 bottom 高度约束承载 headers-only 布局
private var bottomHeightConstraint: NSLayoutConstraint?
private var bottomToBottomConstraint: NSLayoutConstraint?

func applyPaneState(
    topCollapsed: Bool,
    bottomCollapsed: Bool,
    expandedTopRatio: CGFloat? = nil
) {
    if let expandedTopRatio {
        setExpandedTopRatio(expandedTopRatio, notify: false)
    }
    // 这里不再归一化双折叠，直接接受上层状态。
    isTopCollapsed = topCollapsed
    isBottomCollapsed = bottomCollapsed
    invalidateSplitLayout()
}

private func commonInit() {
    let topH = topHostView.heightAnchor.constraint(equalToConstant: 200)
    topHeightConstraint = topH
    let bottomH = bottomHostView.heightAnchor.constraint(equalToConstant: 200)
    bottomHeightConstraint = bottomH
    let bottomToBottom = bottomHostView.bottomAnchor.constraint(equalTo: bottomAnchor)
    bottomToBottomConstraint = bottomToBottom
}

private func applyTopHeightFromCurrentState() {
    updateDividerVisibility()
    let totalHeight = max(0, bounds.height)
    let bothCollapsed = isTopCollapsed && isBottomCollapsed
    updateBottomHostConstraints(forBothCollapsed: bothCollapsed)

    if bothCollapsed {
        // 双折叠时，上下 host 只保留各自 header 所需高度。
        let topHeight = min(max(0, collapsedTopSizePt), totalHeight)
        let remaining = max(0, totalHeight - topHeight)
        let bottomHeight = min(max(0, collapsedBottomSizePt), remaining)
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
    topHeightConstraint?.constant = nextTopHeight
}

private func updateBottomHostConstraints(forBothCollapsed bothCollapsed: Bool) {
    bottomToBottomConstraint?.isActive = !bothCollapsed
    bottomHeightConstraint?.isActive = bothCollapsed
}
```

### 说明

这一层是关键补强。现在双折叠不是“状态上允许，但布局上碰运气”，而是容器层真正知道如何布局这两个只剩 header 的 pane。

## 结果

这轮修改之后，`FBX/GLB` 面板里的 `Meshes` 和 `Logs` 现在具备以下行为：

1. 可以分别展开或折叠。
2. 可以同时折叠，进入仅保留两个 header 的 `headers-only` 状态。
3. 双折叠时 divider 会隐藏，不再保留无意义的拖拽命中区域。
4. 重新展开任一 section 时，展开比例仍然沿用之前保存的 `expandedTopRatio`。

## 验证

### Lints

已对本次修改涉及文件执行 `ReadLints`，结果是：`No linter errors found.`

### 编译

这轮只做了静态检查，没有额外执行 `xcodebuild`。

## 补充说明

这次只新增了这份 `commit_records` 记录文件，没有提交，也没有去修改之前那份 `20260312_195627_macos_fbx_glb_panel_mesh_log_collapsible_sections.md`。
