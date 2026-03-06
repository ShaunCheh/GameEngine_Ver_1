20260306_131545_macos_window_resizable_keep_font_size

## 需求

macOS 上：

- **主窗口尺寸可调整**（可拖拽边角/边框改变宽高）
- **窗口 resize 后 UI 面板宽高可变**（布局随窗口变化）
- **字体不能随窗口 resize 改变大小**（禁止通过 view/layer scale 让文字整体缩放；字体点大小保持不变）

## 本次修改点（从根因解除“窗口尺寸被锁死”）

改动集中在两处：

1) 在窗口创建处显式保证 window 可 resize 且不会因为 content sizing 约束而“隐式锁死”。  
2) 移除 `NSViewController.preferredContentSize`，避免内容尺寸参与窗口 sizing 导致窗口固定。

---

## 修改 1：显式放开窗口的 content min/max，确保可 resize

### 修改位置

- 文件：`GameEngine_Ver_1/MainShell/Platforms/macOS/MainShellAppDelegate_macOS.swift`
- 函数：`applicationDidFinishLaunching(_:)`

### 修改前（如实代码片段）

```swift
// File: GameEngine_Ver_1/MainShell/Platforms/macOS/MainShellAppDelegate_macOS.swift
// Function: applicationDidFinishLaunching(_:)
// Purpose: 创建并展示主窗口（默认 960x540）
let window = NSWindow(
    contentRect: NSRect(x: 0, y: 0, width: 960, height: 540),
    styleMask: [.titled, .closable, .miniaturizable, .resizable],
    backing: .buffered,
    defer: false
)
window.title = "MainShellApp"
window.contentViewController = MainShellViewController_macOS()
window.setContentSize(NSSize(width: 960, height: 540))
```

### 修改后（如实代码片段）

```swift
// File: GameEngine_Ver_1/MainShell/Platforms/macOS/MainShellAppDelegate_macOS.swift
// Function: applicationDidFinishLaunching(_:)
// Purpose: 兜底确保窗口可 resize；避免 content sizing 约束导致窗口隐式固定
let window = NSWindow(
    contentRect: NSRect(x: 0, y: 0, width: 960, height: 540),
    styleMask: [.titled, .closable, .miniaturizable, .resizable],
    backing: .buffered,
    defer: false
)
window.title = "MainShellApp"
window.contentViewController = MainShellViewController_macOS()

// Ensure the window is resizable and not implicitly locked by content sizing.
// - Some setups can end up with a fixed-size window if content min/max sizes collapse.
// - We keep a reasonable minimum and an effectively unbounded maximum.
window.styleMask.insert(.resizable)
window.contentMinSize = NSSize(width: 640, height: 360)
window.contentMaxSize = NSSize(width: 100_000, height: 100_000)

// Initial default size (user can resize freely afterwards).
window.setContentSize(NSSize(width: 960, height: 540))
```

### 说明

- **为何要加 `contentMinSize/contentMaxSize`**：某些情况下如果内容视图 sizing/约束导致“最小=最大”或窗口被系统按内容固定，会表现为窗口不能拖拽改变尺寸。这里通过明确 min/max 做兜底，避免窗口被隐式锁死。

---

## 修改 2：移除 `preferredContentSize`，避免参与窗口 sizing 导致固定尺寸

### 修改位置

- 文件：`GameEngine_Ver_1/MainShell/Platforms/macOS/MainShellViewController_macOS.swift`
- 函数：`loadView()`

### 修改前（如实代码片段）

```swift
// File: GameEngine_Ver_1/MainShell/Platforms/macOS/MainShellViewController_macOS.swift
// Function: loadView()
// Purpose: 构建 root view，并给出一个默认 preferredContentSize（可能参与窗口 sizing）
view = root
preferredContentSize = NSSize(width: 960, height: 540)
```

### 修改后（如实代码片段）

```swift
// File: GameEngine_Ver_1/MainShell/Platforms/macOS/MainShellViewController_macOS.swift
// Function: loadView()
// Purpose: 避免 preferredContentSize 参与内容尺寸计算导致窗口尺寸被锁定；仅由 AppDelegate 设置初始 size
view = root
// Do not set `preferredContentSize` here:
// - It can participate in content-based sizing and accidentally lock the window size on macOS.
// - The AppDelegate sets an initial window content size; after that the user should be able to resize freely.
```

### 说明

- **为何去掉 `preferredContentSize`**：它可能与 AppKit 的内容尺寸策略叠加，使窗口更倾向于跟随内容固定尺寸，进而出现“不能调窗口尺寸”的表现。去掉后，窗口尺寸由用户 resize 决定，内容通过 AutoLayout（`MTKView` 已 pin 四边）自适应。

---

## 对“字体不能变”的影响说明

- 本次修改只涉及 **窗口尺寸策略与内容 sizing**，没有对任何 view/layer 做缩放，也没有改 UI 字体大小计算逻辑。\n- 因此窗口 resize 不会触发“字体随窗口缩放”的行为；字体点大小保持不变（Retina 下仍会按 `backingScaleFactor` 对应像素密度渲染，这是保持 point size 正常所必需的）。\n+
