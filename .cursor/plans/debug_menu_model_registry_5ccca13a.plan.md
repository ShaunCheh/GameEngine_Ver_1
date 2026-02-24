---
name: debug_menu_model_registry
overview: 把当前“顺序拼接”的 Debug 菜单升级为“数据驱动菜单树 + 注册式 Sections”，用导航栈（进入子页/返回）呈现；同时实现“菜单显示后隐藏左上角按钮，关闭移入菜单”，并在 `ImmediateUI` 增加 `"显示文本##稳定ID"` 支持以根治模块化后控件 ID 冲突。
todos:
  - id: add-debug-menu-core
    content: 新增 DebugMenu 模型/Registry/Renderer（数据驱动 + provider 注册 + 导航栈渲染）
    status: pending
  - id: immediateui-hidden-id
    content: 在 `ImmediateUI` 为 `button/buttonAt/checkbox` 增加 `"显示文本##稳定ID"` 解析：显示前半段，用后半段做交互 ID
    status: pending
  - id: nier2b-provider
    content: 让 `Nier2BScene` 提供 DebugMenu sections，把原 `buildMenu(ui:)` 内容迁移为 `DebugMenuNode` 树
    status: pending
  - id: engine-runtime-integration
    content: "`EngineRuntime` 接入 Registry/State/Renderer；收敛 setMenuVisible；菜单打开隐藏左上角按钮；关闭移入菜单"
    status: pending
  - id: smoke-test
    content: 本地运行验证：HUD/关闭/ESC/导航栈/输入捕获/指针锁定表现正确
    status: pending
isProject: false
---

# Debug 菜单：数据模型 + Registry + 导航栈

## 目标

- **菜单组织**：从 `EngineRuntime.tickRenderFrame()` 里“手写顺序拼接”升级为 **数据驱动的菜单树**（可分组/可层级）。
- **扩展方式**：通过 **注册式 Section Provider** 聚合菜单内容（场景/系统可插拔）。
- **交互呈现**：采用 **进入子页/返回（导航栈）**，不依赖树状缩进/折叠控件。
- **原始需求一并落地**：菜单打开后 **左上角 HUD 按钮不显示**；关闭入口 **移入菜单面板内**。
- **根因修复**：`ImmediateUI` 支持 `"显示文本##稳定ID"`，避免未来模块化后控件 label 重名导致交互冲突。

## 现状关键点（将被重构）

- 菜单可见性与 UI 绘制集中在 [GameEngine_Ver_1/Runtime/EngineRuntime.swift](GameEngine_Ver_1/Runtime/EngineRuntime.swift)：`isMenuVisible` + `demoScene.buildMenu(ui:)`。
- 场景菜单内容在 [GameEngine_Ver_1/Runtime/Nier2BScene.swift](GameEngine_Ver_1/Runtime/Nier2BScene.swift)：`buildMenu(ui:)`（当前仅 2 个 checkbox）。
- `ImmediateUI` 目前 `makeId(label)` 与 `drawText(label)` 都用同一字符串 [GameEngine_Ver_1/Rendering/ImmediateUI.swift](GameEngine_Ver_1/Rendering/ImmediateUI.swift)，无法做到“显示文本不变但 ID 唯一”。

## 设计（方案3 + 方案4 的落地形态）

- **菜单数据模型**：新增 `DebugMenuNode`（page/folder、action、toggleBool）与 `DebugMenuSection`（顶层入口，含排序/标题/节点生成闭包）。
- **注册式聚合**：新增 `DebugMenuSectionProviding` 协议与 `DebugMenuRegistry`：
  - `registry.register(provider:)`
  - 每帧 `registry.sections()` 聚合 providers 的 sections，按 `order` 排序。
- **导航栈状态**：新增 `DebugMenuState`：
  - `isVisible: Bool`
  - `path: [String]`（从 root -> sectionId -> 子页 id…）
  - 关闭菜单时重置 `path` 到 root。
- **渲染器**：`DebugMenuRenderer` 负责把（sections + state）渲染成 `ImmediateUI` 调用：
  - root 页：显示所有 sections（button -> push sectionId）
  - section/子页：渲染 node 列表（toggle -> checkbox，action -> button，page -> button -> push）
  - 非 root 时显示 `返回 / Back`（pop）
  - 菜单页顶部显示 `关闭 / Close`（setMenuVisible(false)）
- **稳定 ID 字符串约定**：所有 widget label 写成 `"可见文本##<稳定路径>"`，例如：
  - `"显示坐标轴 (Axes)##scene.render.axes"`
  - `"渲染 / Render##section.scene.render"`

## 代码改动点

- **新增（Runtime）**：建议新建文件（放在 target 的 `GameEngine_Ver_1` 同步组下即可）
  - `GameEngine_Ver_1/Runtime/DebugMenu/DebugMenuModel.swift`：`DebugMenuNode`、`DebugMenuSection`、`DebugMenuState`
  - `GameEngine_Ver_1/Runtime/DebugMenu/DebugMenuRegistry.swift`：`DebugMenuSectionProviding`、`DebugMenuRegistry`
  - `GameEngine_Ver_1/Runtime/DebugMenu/DebugMenuRenderer.swift`：导航栈渲染与路径解析
- **修改**：
  - [GameEngine_Ver_1/Rendering/ImmediateUI.swift](GameEngine_Ver_1/Rendering/ImmediateUI.swift)：在 `button/buttonAt/checkbox` 内解析 `##`，只绘制前半段，用后半段做 ID（无 `##` 时保持旧行为）。
  - [GameEngine_Ver_1/Runtime/Nier2BScene.swift](GameEngine_Ver_1/Runtime/Nier2BScene.swift)：实现 `DebugMenuSectionProviding`，把原 `buildMenu(ui:)` 的 checkbox 改成返回 `DebugMenuNode.toggleBool`。
  - [GameEngine_Ver_1/Runtime/EngineRuntime.swift](GameEngine_Ver_1/Runtime/EngineRuntime.swift)：
    - 引入 `DebugMenuRegistry` + `DebugMenuState`
    - 把所有 `isMenuVisible = ...` 收敛到 `setMenuVisible(_:rawPressedKeys:)`，确保统一调用 `demoScene.onMenuVisibilityChanged(...)`
    - 菜单打开时 **不绘制** 左上角 `ui.buttonAt("菜单")`
    - 菜单面板内显示 `关闭 / Close`（取代左上角“关闭”）
    - 输入捕获与指针锁定逻辑继续以 `state.isVisible` 为准

## 验证方式（手工烟测）

- **HUD 按钮**：菜单关闭时左上角仅显示“菜单”；菜单打开后左上角不显示任何按钮。
- **关闭入口**：菜单面板顶部存在“关闭 / Close”，点击后关闭菜单。
- **ESC**：仍可切换菜单开关，且关闭时仍触发 `demoScene.onMenuVisibilityChanged(false, rawPressedKeys: ...)`（防止边沿触发误判）。
- **导航栈**：进入某个 section 后能“返回 / Back”回到根页；关闭菜单会回到根页。
- **输入/指针**：菜单打开时依旧捕获输入（`sceneInput` 清零）；关闭后恢复；Option 解锁逻辑不受影响。

## 风险与控制

- `**##` 解析兼容性**：确保不含 `##` 的原有调用行为完全一致；并覆盖 `buttonAt`，避免 HUD 与面板控件潜在冲突。
- **Xcode 同步组编译**：工程使用 `fileSystemSynchronizedGroups`；新增 Swift 文件应自动参与编译。若出现找不到类型，再补充把文件纳入 target（作为兜底）。

