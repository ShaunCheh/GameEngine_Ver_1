20260302_153216_fix_gitkeep_resources_collision_replace_with_keep_swift

## 问题描述

在文件树重整后，为了保留空目录结构新增了多个 `.gitkeep`。Xcode 构建时出现资源拷贝冲突：

```text
Multiple commands produce '/Users/shaun/Library/Developer/Xcode/DerivedData/GameEngine_Ver_1-*/Build/Products/Debug/GameEngine_Ver_1.app/Contents/Resources/.gitkeep'
```

### 根因

`.gitkeep` 被 Xcode 当作 **Copy Bundle Resources** 的资源文件处理。\n当多个目录下都存在同名 `.gitkeep` 时，最终都会尝试生成同一个目标路径：\n`GameEngine_Ver_1.app/Contents/Resources/.gitkeep`，从而触发 “Multiple commands produce”。

## 修改前（冲突状态）

多个目录里存在 `.gitkeep`（文件名完全相同）：

```text
# Purpose: 目录骨架占位，但会进入 Resources（导致同名冲突）
GameEngine_Ver_1/GameApp/Engine/.gitkeep
GameEngine_Ver_1/GameApp/Content/.gitkeep
GameEngine_Ver_1/MotionEditorApp/Engine/.gitkeep
GameEngine_Ver_1/MotionEditorApp/Runtime/.gitkeep
GameEngine_Ver_1/MotionEditorApp/Document/.gitkeep
GameEngine_Ver_1/MotionEditorApp/Tools/.gitkeep
GameEngine_Ver_1/MotionEditorApp/Evaluation/.gitkeep
GameEngine_Ver_1/MotionEditorApp/UI/.gitkeep
GameEngine_Ver_1/MotionEditorApp/Content/.gitkeep
```

## 修改后（修复方案）

### 1) 删除所有 `.gitkeep`

```bash
# Command: git diff --name-status
# Purpose: 记录删除的 .gitkeep 文件（避免进入 Resources 造成同名冲突）
D  GameEngine_Ver_1/GameApp/Content/.gitkeep
D  GameEngine_Ver_1/GameApp/Engine/.gitkeep
D  GameEngine_Ver_1/MotionEditorApp/Content/.gitkeep
D  GameEngine_Ver_1/MotionEditorApp/Document/.gitkeep
D  GameEngine_Ver_1/MotionEditorApp/Engine/.gitkeep
D  GameEngine_Ver_1/MotionEditorApp/Evaluation/.gitkeep
D  GameEngine_Ver_1/MotionEditorApp/Runtime/.gitkeep
D  GameEngine_Ver_1/MotionEditorApp/Tools/.gitkeep
D  GameEngine_Ver_1/MotionEditorApp/UI/.gitkeep
```

### 2) 用 `Keep.swift` 代替（仅用于保留空目录，不会进入 Resources）

新增空 Swift 文件作为目录占位，它们会进入 Sources 编译，不会拷贝到 `.app/Resources`，因此不存在同名资源冲突。

```bash
# Command: ls <paths...>
# Purpose: 验证 Keep.swift 已创建并位于对应目录
GameEngine_Ver_1/GameApp/Content/Keep.swift
GameEngine_Ver_1/GameApp/Engine/Keep.swift
GameEngine_Ver_1/MotionEditorApp/Content/Keep.swift
GameEngine_Ver_1/MotionEditorApp/Document/Keep.swift
GameEngine_Ver_1/MotionEditorApp/Engine/Keep.swift
GameEngine_Ver_1/MotionEditorApp/Evaluation/Keep.swift
GameEngine_Ver_1/MotionEditorApp/Runtime/Keep.swift
GameEngine_Ver_1/MotionEditorApp/Tools/Keep.swift
GameEngine_Ver_1/MotionEditorApp/UI/Keep.swift
```

对应文件内容（示例）：

```swift
// File: GameEngine_Ver_1/MotionEditorApp/Tools/Keep.swift
// Purpose: 目录占位文件（避免空目录不被 Git 追踪；且不会进入 app Resources）
// Function: N/A
// Note: 故意保持空实现
// Intentionally empty.
```

