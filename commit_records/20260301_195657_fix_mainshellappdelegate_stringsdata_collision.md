20260301_195657_fix_mainshellappdelegate_stringsdata_collision

本记录用于总结一次构建报错的修复：

`Multiple commands produce .../MainShellAppDelegate.stringsdata`

根因是同一 target 内存在两个同名 Swift 源文件（不同平台目录下），导致 Xcode 生成的 `.stringsdata` 产物路径冲突。

时间戳来源（系统命令）：

```bash
# Command: date +%Y%m%d_%H%M%S
20260301_195657
```

---

## 问题现象（修改前）
编译阶段报错（路径来自 DerivedData，省略中间目录）：

```text
Multiple commands produce ".../Objects-normal/arm64/MainShellAppDelegate.stringsdata"
```

### 触发条件
同一个 target 中同时包含两个文件名相同的 Swift 源文件：

```text
GameEngine_Ver_1/MainShell/Platforms/iOS/MainShellAppDelegate.swift
GameEngine_Ver_1/MainShell/Platforms/macOS/MainShellAppDelegate.swift
```

尽管它们在源码层面用 `#if os(iOS)` / `#if os(macOS)` 做了条件编译，
但 Xcode 的某些构建产物（如 `.stringsdata`）会按 **basename**（文件名）输出，
导致两个编译动作尝试写入同一个：

```text
MainShellAppDelegate.stringsdata
```

---

## 修复策略（本次修改）
保证同一 target 内 **每个平台入口文件的 basename 唯一**。\n
具体做法：给 macOS 入口文件加平台后缀，避免与 iOS 文件同名。

---

## 修改后：文件调整（如实记录）
### 1) 删除旧的 macOS 入口文件（与 iOS 同名导致冲突）

```text
Deleted:
GameEngine_Ver_1/MainShell/Platforms/macOS/MainShellAppDelegate.swift
```

### 2) 新增带平台后缀的 macOS 入口文件（basename 唯一）

```text
Added:
GameEngine_Ver_1/MainShell/Platforms/macOS/MainShellAppDelegate_macOS.swift
```

文件内容（关键片段）：

```swift
// File: GameEngine_Ver_1/MainShell/Platforms/macOS/MainShellAppDelegate_macOS.swift
// Class: AppDelegate
// Function: applicationDidFinishLaunching(_:)
// Purpose: MainShell（外部 Host App）macOS 入口；文件名加 _macOS 以避免 stringsdata 产物冲突
#if os(macOS)
import AppKit

@main
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        _ = notification
        // Create window and set MainShellViewController_macOS as content.
    }
}
#endif
```

### 3) 同步更新上一份记录文档中的路径引用
因为上一份启动入口记录中引用了旧路径，所以同步修改为新文件名，避免文档与代码不一致：

```text
Updated:
commit_records/20260301_184344_mainshellapp_host_app_entry_and_routing.md
```

示例（修改后的引用形式）：

```markdown
`GameEngine_Ver_1/MainShell/Platforms/macOS/MainShellAppDelegate_macOS.swift`
```

---

## 修改后预期效果
- iOS 与 macOS 的 MainShell `@main` 入口仍分别存在于各自平台条件编译块中。
- 由于文件 basename 不再相同，Xcode 不会再生成冲突的：

```text
MainShellAppDelegate.stringsdata
```

