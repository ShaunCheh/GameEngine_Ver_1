20260307_003040_macos_fbx_panel_resize_follow_fix

## 问题

- **现象（macOS）**：FBX 面板无法及时随窗口高度变化而变化。\n
  - 只拉大窗口高度：FBX 面板高度不变。\n
  - 逐步缩小窗口高度：直到面板底部碰到窗口底部，面板高度才开始变化；再拉大窗口后，面板尺寸才会“跟着”改变。\n

## 根因（AutoLayout 约束语义）

FBX 面板在宿主层的约束使用了 **`bottom <=` 不等式约束**，它是“只防越界”的约束：\n
- 当面板底部尚未触底时，这条约束处于 **松弛状态**，不会参与尺寸求解，因此窗口变大不会带动面板变大。\n
- 只有当窗口变小到面板将要越界（底部触底）时，`bottom <=` 才开始“变紧”，系统才会压缩面板。\n

同时，窗口允许的最小高度偏小，会加剧面板被挤压/折中的情况。\n

## 修改文件

- `GameEngine_Ver_1/MotionEditorApp/Engine/MotionEditorEngine.swift`
- `GameEngine_Ver_1/MainShell/Platforms/macOS/MainShellAppDelegate_macOS.swift`

> 时间戳来源：系统命令 `date "+%Y%m%d_%H%M%S"` 输出。

## 1) 修复：FBX 面板 bottom 贴底，实时跟随窗口高度

### Before（使用 `bottom <=`，导致“只在触底时才变化”）

```swift
// Path: GameEngine_Ver_1/MotionEditorApp/Engine/MotionEditorEngine.swift
// Function: bind(view:window:)  (macOS 分支)
// Purpose: 约束 FBX 面板位置/尺寸（Before: bottom<= 只防越界，窗口变大不驱动面板变大）
NSLayoutConstraint.activate([
    p.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 12),
    p.topAnchor.constraint(equalTo: view.topAnchor, constant: 56),
    p.widthAnchor.constraint(equalToConstant: 360),
    p.bottomAnchor.constraint(lessThanOrEqualTo: view.bottomAnchor, constant: -12),
    p.heightAnchor.constraint(greaterThanOrEqualToConstant: 320),
])
```

### After（使用 `bottom ==`，并把最小高度降为 low priority 以避免小窗口冲突）

```swift
// Path: GameEngine_Ver_1/MotionEditorApp/Engine/MotionEditorEngine.swift
// Function: bind(view:window:)  (macOS 分支)
// Purpose: FBX 面板 bottom 贴底，窗口高度变化立即传导到面板高度；minHeight 仅作为偏好
let minH = p.heightAnchor.constraint(greaterThanOrEqualToConstant: 320)
minH.priority = NSLayoutConstraint.Priority.defaultLow

NSLayoutConstraint.activate([
    p.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 12),
    p.topAnchor.constraint(equalTo: view.topAnchor, constant: 56),
    p.widthAnchor.constraint(equalToConstant: 360),

    // Keep the panel bottom pinned so it tracks window height changes immediately.
    p.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -12),
    minH,
])
```

## 2) 修复：提高窗口最小高度，避免面板/控件过度被挤压

### Before（窗口最小高度 360）

```swift
// Path: GameEngine_Ver_1/MainShell/Platforms/macOS/MainShellAppDelegate_macOS.swift
// Function: applicationDidFinishLaunching(_:)
// Purpose: 设置窗口可 resize + min/max content size（Before: min height 偏小）
window.contentMinSize = NSSize(width: 640, height: 360)
```

### After（窗口最小高度 420）

```swift
// Path: GameEngine_Ver_1/MainShell/Platforms/macOS/MainShellAppDelegate_macOS.swift
// Function: applicationDidFinishLaunching(_:)
// Purpose: 为贴底的编辑器面板保留足够的垂直空间（例如 FBX 面板）
window.contentMinSize = NSSize(width: 640, height: 420)
```

