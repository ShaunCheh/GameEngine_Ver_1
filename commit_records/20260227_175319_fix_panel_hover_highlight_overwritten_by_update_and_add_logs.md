20260227_175319_fix_panel_hover_highlight_overwritten_by_update_and_add_logs

## 问题（现象）

面板滑动条已经能正确识别 hover（`panelUI ... hot=z`），但 **3D gizmo 的环并不高亮**；表现为“面板 hover 了，gizmo 不亮”。

同时在控制台中能看到高亮状态反复被写成 `nil`：

```
[Gizmo.Highlight] worldWrite hot=nil active=nil
[Gizmo.Highlight] worldWrite hot=z active=nil
```

## 根因（如实说明：为什么之前不亮）

**高亮写入被同一帧的 `update()` 状态机覆盖掉了。**

在当前架构下，高亮（hot/active）是 Scene 写入 `world.renderables[ownerEntity]` 的 `debugGizmoHotAxis/debugGizmoActiveAxis`，渲染端只是读取并改变颜色（见 `Renderer.makeSkeletonRotationGizmoRingTriangleVertices` 的 `colorFor(...)`）。

问题在于：我们把“面板 hover 产生的高亮写入”放在 `buildOverlayUI(...)`（UI build 阶段），但 **macOS 的 gizmo ring hover 状态机在 `update(...)` 里也会写高亮**，且当指针在面板区域时，它会走到“清空 hot”的分支，导致面板刚写进去的 hot 被清掉。

关键逻辑（修改前）：

- `buildOverlayUI(...)`：hover slider 时调用 `writeGizmoAxisHighlight(hot: z, active: nil)` → hot=z 写入 world
- `update(...)`（macOS）：由于 `pointerInPanel == true`，不会进入 ring hit-test 的分支；随后落入 `else if gizmoHotAxis != nil`，清空并写回 `nil`

因此最终渲染帧拿到的往往是 `hot=nil`，看起来 gizmo 不高亮。

## 修改前 / 修改后（如实说明）

- **修改前**
  - 面板 hover 的高亮写入发生在 `buildOverlayUI(...)` 内
  - 同帧 `update(...)` 里的 ring hover 状态机会在指针位于面板上时清空 `gizmoHotAxis` 并写 `hot=nil`，覆盖掉面板写入
  - 结果：渲染端读到 `hot=nil`，gizmo 不高亮

- **修改后**
  - `buildOverlayUI(...)` 不仅写高亮，还把面板的意图缓存为 `gizmoPanelHotAxis/gizmoPanelActiveAxis`
  - 在 `update(...)` 的 macOS ring hover 状态机之后，新增“panelApply（最终权威）”步骤：
    - 若指针在面板内，按 `active > hot` 的优先级把高亮再写一次，确保最终 world 状态与面板一致
  - 增加了日志，能看清楚哪一步写入了什么（panelUI / panelApply / worldWrite / Renderer 读到的 hot/active）

## 关键改动（代码）

### 1) Scene：缓存面板意图，并在 `update(...)` 末尾作为最终权威写回

```swift
// GameEngine_Ver_1/Runtime/Scenes/Nier2BSkeletonViewerScene.swift
// 成员变量：缓存面板的 hot/active 意图（由 UI build 阶段计算）
private var gizmoPanelHotAxis: GizmoAxis? = nil
private var gizmoPanelActiveAxis: GizmoAxis? = nil
```

```swift
// GameEngine_Ver_1/Runtime/Scenes/Nier2BSkeletonViewerScene.swift
// buildOverlayUI(...): 计算 panelHotAxis/panelActiveAxis，并写入缓存，供 update(...) 最终应用
gizmoPanelActiveAxis = panelActiveAxis
gizmoPanelHotAxis = panelHotAxis
```

```swift
// GameEngine_Ver_1/Runtime/Scenes/Nier2BSkeletonViewerScene.swift
// update(...): 在 macOS ring hover 状态机之后，再次应用面板意图（panelApply）
if input.hasPointerPositionPx, gizmoPanelRectPxTopLeft.contains(input.pointerPositionPx) {
    if let a = gizmoPanelActiveAxis {
        gizmoHotAxis = nil
        writeGizmoAxisHighlight(hot: nil, active: a)
        print("[Gizmo.Highlight] panelApply active=\\(a) ptr=\\(input.pointerPositionPx)")
    } else if let h = gizmoPanelHotAxis {
        gizmoHotAxis = h
        writeGizmoAxisHighlight(hot: h, active: nil)
        print("[Gizmo.Highlight] panelApply hot=\\(h) ptr=\\(input.pointerPositionPx)")
    }
}
```

### 2) 日志：明确“谁覆盖了谁”

```swift
// GameEngine_Ver_1/Runtime/Scenes/Nier2BSkeletonViewerScene.swift
// writeGizmoAxisHighlight(...): 每次写 world 时打印 hot/active，方便定位覆盖顺序
print("[Gizmo.Highlight] worldWrite hot=\\(nextHot?.rawValue ?? \"nil\") active=\\(nextActive?.rawValue ?? \"nil\")")
```

```swift
// GameEngine_Ver_1/Runtime/Scenes/Nier2BSkeletonViewerScene.swift
// buildOverlayUI(...): 当面板 hover/active 出现时打印 panelUI
print(\"[Gizmo.Highlight] panelUI rx(hov=... act=...) ry(...) rz(...) -> hot=... active=...\")
```

```swift
// GameEngine_Ver_1/Rendering/Renderer.swift
// gizmo pass debug：打印 Renderer 实际读到的 hot/active（验证 World→RenderItem→Renderer 链路）
print(\"[Gizmo] mainpass ... hot=\\(item.debugGizmoHotAxis?.rawValue ?? \\\"nil\\\") active=\\(item.debugGizmoActiveAxis?.rawValue ?? \\\"nil\\\") ...\")
```

## 为什么“加了日志就正常高亮了”（明确回答）

**不是日志本身让它正常，而是新增了 `panelApply`（在 `update(...)` 末尾重新写入）改变了覆盖顺序。**

日志只是把覆盖过程显式打印出来；真正让 gizmo 最终高亮的是 `panelApply` 把面板 hot/active 作为“最终权威”写回 world，避免被 `update(...)` 的 ring hover 清空分支覆盖。

