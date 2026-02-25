---
name: iOS 虚拟按键布局编辑器
overview: 按你选的方案3：扩展 Scene 的 UI overlay 输出能力，并新增一个全屏布局编辑 Scene；在 iOS 菜单中提供入口，编辑 DPad/A 的位置与大小并持久化，保存后运行时虚拟按键立即更新。
todos:
  - id: scene-overlay-hook
    content: 在 `GameScene` 增加 Scene-level overlay UI hook +（可选）隐藏系统 HUD 菜单按钮的信号
    status: pending
  - id: runtime-overlay-merge
    content: 在 `EngineRuntime.tickRenderFrame()` 调用 top scene overlay，并统一合并 ImmediateUI/Scene/VirtualControls drawList
    status: pending
  - id: layout-model-store
    content: 新增 `VirtualControlsLayout`（Codable）与 `IOSVirtualControlsLayoutPolicy`（UserDefaults JSON 持久化）
    status: completed
  - id: virtual-controls-layout-refactor
    content: 重构 `VirtualControlsSystem`：按 layout 计算几何并复用 containerRect 用于编辑页高亮
    status: completed
  - id: layout-editor-scene
    content: 新增 `VirtualControlsLayoutEditorScene`：全屏编辑、选中高亮、拖拽位置、slider 调大小、右上保存并退出
    status: completed
  - id: menu-entry-layout-editor
    content: 在 `MenuScene` 的 iOS section 增加入口按钮，push 布局编辑 scene 并关闭菜单
    status: pending
  - id: verify-ios
    content: 类型检查 + iOS 真机验证保存后外部布局更新
    status: pending
isProject: false
---

# iOS 虚拟按键布局编辑器（方案3）

## 目标

- 在 iOS 菜单里新增入口，进入一个**全屏布局编辑页面**。
- 编辑页面支持：
  - 点击 DPad / A：高亮外层**正方形容器**（容器=圆形外接矩形）。
  - 顶部水平居中面板：一个**滑动条**调节选中组件大小（圆半径）。
  - 拖动选中组件：调整位置。
  - 右上角保存：持久化布局；退出后运行时虚拟按键布局**立刻生效**。

## 现有架构可复用点（落点）

- 菜单是 `MenuScene`，通过 `DebugMenuSection/DebugMenuNode` 拼 UI（见 `GameEngine_Ver_1/Runtime/Scenes/MenuScene.swift`）。
- 运行时虚拟按键是 `VirtualControlsSystem`，由 `EngineRuntime.tickRenderFrame()` 在 iOS 条件下调用并合并到 `RenderUIFrame`（见 `GameEngine_Ver_1/Runtime/EngineRuntime.swift`）。
- 你已具备自绘 UI 基础：`RenderUIBuilder` + `RenderUIDrawList.append`（见 `GameEngine_Ver_1/Rendering/RenderUIBuilder.swift`、`GameEngine_Ver_1/Rendering/RenderUI.swift`）。
- 你已有 iOS `UserDefaults` 持久化范式：`IOSOrientationPolicy`（见 `GameEngine_Ver_1/Platforms/iOS/IOSOrientationPolicy.swift`）。

## 总体数据流（方案3）

```mermaid
flowchart TD
  menuEntry["菜单入口<br/>进入布局编辑页"] --> editorScene["布局编辑Scene<br/>选择/拖拽/滑条"]
  editorScene --> saveStore["iOS布局Store<br/>UserDefaults(JSON)"]
  saveStore --> runtime["EngineRuntime<br/>virtualControls.step"]
  runtime --> vcSystem["VirtualControlsSystem<br/>按布局计算几何"]
```



## 关键设计决策

- **布局数据化**：把 DPad/A 的“锚点 + 偏移 + 半径”存成 `Codable`（单位用 points；渲染时乘 `display.scale` 得到 px）。
- **容器高亮**：容器矩形不单独存储，运行时按圆的外接矩形实时计算（保证编辑页与运行时一致）。
- **Scene 输出 UI overlay（方案3 核心）**：在 `GameScene` 增加可选的 UI overlay hook；`EngineRuntime` 统一收集并合并 drawList。

## 主要改动文件（预期）

- 修改：`GameEngine_Ver_1/Runtime/Scenes/GameScene.swift`
- 修改：`GameEngine_Ver_1/Runtime/EngineRuntime.swift`
- 修改：`GameEngine_Ver_1/Runtime/Scenes/MenuScene.swift`
- 新增：`GameEngine_Ver_1/Runtime/Scenes/VirtualControlsLayoutEditorScene.swift`
- 新增：`GameEngine_Ver_1/Runtime/VirtualControlsLayout.swift`
- 新增：`GameEngine_Ver_1/Platforms/iOS/IOSVirtualControlsLayoutPolicy.swift`
- 修改：`GameEngine_Ver_1/Runtime/VirtualControlsSystem.swift`

## 实施步骤

- **1) Scene UI overlay Hook（方案3落地）**
  - 在 `GameScene` 增加可选方法（默认 no-op），用于构建 overlay UI。
  - 增加一个“是否显示系统左上角菜单按钮”的 scene 信号（默认 true；布局编辑 scene 返回 false），避免全屏编辑页被 HUD 按钮干扰。
- **2) EngineRuntime 统一合并 UI drawList**
  - 在 `EngineRuntime.tickRenderFrame()`：
    - 仍然 `ui.beginFrame(...)`。
    - 调用 `sceneStack.top` 的 overlay hook（菜单/编辑页都走同一机制）。
    - 合并：ImmediateUI drawList + Scene 自绘 drawList + VirtualControlsSystem drawList。
- **3) 虚拟按键布局数据模型 + iOS 持久化 Store**
  - 新增 `VirtualControlsLayout`（`Codable`）：DPad/A 的 `anchor(bottomLeft/bottomRight)`、`offsetXPts/offsetYPts`、`radiusPts`。
  - 新增 `IOSVirtualControlsLayoutPolicy`：`static var layout`（get: loadOrDefault；set: save），实现与 `IOSOrientationPolicy` 一致的 UserDefaults(JSON) 持久化。
- **4) VirtualControlsSystem 改为按 layout 计算几何**
  - 把当前硬编码 `margin/radius` 计算，替换为读取 `IOSVirtualControlsLayoutPolicy.layout`（iOS）或默认 layout。
  - 抽出几何计算：centerPx、radiusPx、containerRectPx（编辑页与运行时复用）。
- **5) 新增全屏布局编辑 Scene**
  - `VirtualControlsLayoutEditorScene`：
    - policy 使用 `.fullScreenViewerDefault()`（不更新/不渲染下层、不透传输入）。
    - overlay 绘制：背景、DPad/A 圆形、容器矩形（选中高亮）、顶部居中 slider 面板、右上保存按钮。
    - overlay 交互（用 `input.touches` 做 capture）：
      - tap 选中控件；
      - drag 移动控件（更新 draft layout offset，带 safeArea clamp）；
      - slider 拖动更新 radiusPts（带 min/max clamp）；
      - 保存：写入 `IOSVirtualControlsLayoutPolicy.layout = draft`，并 `enqueue(.pop)` 退出编辑页。
- **6) iOS 菜单新增入口按钮**
  - 在 `MenuScene` 的 iOS section（`platform.ios`）追加一个 `.action`："虚拟按键布局 / Layout Editor"。
  - 点击后：`enqueue(.pop)` 关闭菜单，再 `enqueue(.push(VirtualControlsLayoutEditorScene()))`。
- **7) 验证**
  - 编译检查：`swiftc -typecheck $(git ls-files 'GameEngine_Ver_1/*.swift' 'GameEngine_Ver_1/**/*.swift')`。
  - iOS 真机：进入菜单 -> 打开编辑页 -> 选中/拖拽/调大小 -> 保存 -> 回到游戏确认虚拟按键布局更新。

## 变更记录（commit_records）

- 若你发出“记录”指令：按你既定格式新增 `commit_records/` markdown（时间戳 + before/after 代码块 + 路径/函数名注释）。

