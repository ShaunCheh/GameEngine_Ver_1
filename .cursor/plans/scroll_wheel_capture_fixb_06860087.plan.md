---
name: scroll_wheel_capture_fixB
overview: 修复“滚动条/内容不响应滚轮”的修法B：让菜单内容的 ScrollRegion 在鼠标位于整个菜单面板时也能消费滚轮（不仅限于 body viewport），从而在标题栏/关闭按钮/状态行上滚动也能滚动列表。
todos:
  - id: add-wheel-capture-rect
    content: 为 ImmediateUI.beginScrollRegion 增加 wheelCaptureRectPx，并用其替代 vp.contains(pointerPosPx) 的滚轮命中判定
    status: pending
  - id: panel-default-capture
    content: "在 beginScrollRegionToPanelBottom 内默认传入 wheelCaptureRectPx: panelRect，实现面板内任意处滚轮滚动 body"
    status: pending
  - id: typecheck
    content: swiftc -typecheck 验证编译通过
    status: pending
isProject: false
---

# 修法B：菜单面板内滚轮都滚动 ScrollRegion

## 结论（为什么现在不响应）

- 当前 `ImmediateUI.beginScrollRegion(...)` 只在 `viewportPx.contains(pointerPosPx)` 时才消费 `scrollDeltaPx`。
- `MenuScene` 的 ScrollRegion 位于 Close/状态行之后，因此鼠标停在标题栏/Close/状态行区域滚轮不会命中 body viewport，看起来就像“滚动条不响应滚轮”。

关键现状代码在 `[GameEngine_Ver_1/Rendering/ImmediateUI.swift](GameEngine_Ver_1/Rendering/ImmediateUI.swift)`：

- `if enabled, hasPointerPos, vp.contains(pointerPosPx) { ... st.offsetPx.y += scrollDeltaPx.y }`

## 目标行为（修法B）

- **鼠标在菜单面板 `panelRect` 内任意位置**（包括标题栏/固定按钮区），滚轮都应滚动菜单内容的 ScrollRegion。
- 鼠标不在面板内时不滚动。

## 修改方案

### 1) ImmediateUI：为 ScrollRegion 增加“滚轮捕获区域”

- 修改 `[GameEngine_Ver_1/Rendering/ImmediateUI.swift](GameEngine_Ver_1/Rendering/ImmediateUI.swift)`：
  - 给 `beginScrollRegion(...)` 增加可选参数 `wheelCaptureRectPx: CGRect?`（默认 `nil`）。
  - 将消费滚轮的命中判定从 `vp.contains(pointerPosPx)` 改为：
    - `let wheelRect = wheelCaptureRectPx ?? vp`
    - `wheelRect.contains(pointerPosPx)`

### 2) beginScrollRegionToPanelBottom：默认把滚轮捕获区域设为 panelRect

- 修改同文件 `beginScrollRegionToPanelBottom(...)`：
  - 内部调用 `beginScrollRegion(..., wheelCaptureRectPx: panelRect)`。
  - 这样 `MenuScene` 无需改动即可获得“面板内任意处滚轮都滚动 body”的效果。

### 3) 验证

- 运行 `swiftc -typecheck GameEngine_Ver_1/**/*.swift` 确保编译通过。
- 手动验证（运行后观察）：
  - 鼠标停在标题/Close/状态行时滚轮能滚动列表。
  - 鼠标移出面板滚轮不影响菜单。

## 影响文件

- `[GameEngine_Ver_1/Rendering/ImmediateUI.swift](GameEngine_Ver_1/Rendering/ImmediateUI.swift)`（ScrollRegion 滚轮命中区域）

