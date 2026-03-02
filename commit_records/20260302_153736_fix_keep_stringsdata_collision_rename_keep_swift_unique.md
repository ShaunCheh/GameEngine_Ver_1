20260302_153736_fix_keep_stringsdata_collision_rename_keep_swift_unique

## 问题描述

在将 `.gitkeep` 替换为 Swift 占位文件 `Keep.swift` 后，Xcode 构建出现新的中间产物冲突：

```text
Multiple commands produce '/Users/shaun/Library/Developer/Xcode/DerivedData/GameEngine_Ver_1-*/Build/Intermediates.noindex/GameEngine_Ver_1.build/Debug/GameEngine_Ver_1.build/Objects-normal/arm64/Keep.stringsdata'
```

## 根因

Xcode 会为 Swift 源文件生成本地化提取相关的中间产物（`*.stringsdata`）。\n当同一个 target 内存在多个同名源文件（basename 相同，均为 `Keep.swift`）时，产物 basename 也相同（`Keep.stringsdata`），最终写入同一路径，导致 “Multiple commands produce”。

## 修改前（冲突状态）

同一 target 内存在多个 `Keep.swift`（basename 相同）：

```text
GameEngine_Ver_1/GameApp/Engine/Keep.swift
GameEngine_Ver_1/GameApp/Content/Keep.swift
GameEngine_Ver_1/MotionEditorApp/Engine/Keep.swift
GameEngine_Ver_1/MotionEditorApp/Runtime/Keep.swift
GameEngine_Ver_1/MotionEditorApp/Document/Keep.swift
GameEngine_Ver_1/MotionEditorApp/Tools/Keep.swift
GameEngine_Ver_1/MotionEditorApp/Evaluation/Keep.swift
GameEngine_Ver_1/MotionEditorApp/UI/Keep.swift
GameEngine_Ver_1/MotionEditorApp/Content/Keep.swift
```

## 修改后（修复方案）

### 1) 将占位 Swift 文件重命名为唯一 basename

通过 `git mv` 把每个目录的占位文件改为唯一文件名（避免生成同名 `*.stringsdata`）：

```bash
# Command: git diff --name-status
# Purpose: 记录 Keep.swift 的 rename（basename 变为唯一）
R  GameEngine_Ver_1/GameApp/Content/Keep.swift           GameEngine_Ver_1/GameApp/Content/Keep_GameAppContent.swift
R  GameEngine_Ver_1/GameApp/Engine/Keep.swift            GameEngine_Ver_1/GameApp/Engine/Keep_GameAppEngine.swift
R  GameEngine_Ver_1/MotionEditorApp/Content/Keep.swift    GameEngine_Ver_1/MotionEditorApp/Content/Keep_MotionEditorContent.swift
R  GameEngine_Ver_1/MotionEditorApp/Document/Keep.swift   GameEngine_Ver_1/MotionEditorApp/Document/Keep_MotionEditorDocument.swift
R  GameEngine_Ver_1/MotionEditorApp/Engine/Keep.swift     GameEngine_Ver_1/MotionEditorApp/Engine/Keep_MotionEditorEngine.swift
R  GameEngine_Ver_1/MotionEditorApp/Evaluation/Keep.swift GameEngine_Ver_1/MotionEditorApp/Evaluation/Keep_MotionEditorEvaluation.swift
R  GameEngine_Ver_1/MotionEditorApp/Runtime/Keep.swift    GameEngine_Ver_1/MotionEditorApp/Runtime/Keep_MotionEditorRuntime.swift
R  GameEngine_Ver_1/MotionEditorApp/Tools/Keep.swift      GameEngine_Ver_1/MotionEditorApp/Tools/Keep_MotionEditorTools.swift
R  GameEngine_Ver_1/MotionEditorApp/UI/Keep.swift         GameEngine_Ver_1/MotionEditorApp/UI/Keep_MotionEditorUI.swift
```

### 2) 验证（文件存在）

```bash
# Command: ls <paths...>
# Purpose: 验证重命名后的文件路径存在
GameEngine_Ver_1/GameApp/Content/Keep_GameAppContent.swift
GameEngine_Ver_1/GameApp/Engine/Keep_GameAppEngine.swift
GameEngine_Ver_1/MotionEditorApp/Content/Keep_MotionEditorContent.swift
GameEngine_Ver_1/MotionEditorApp/Document/Keep_MotionEditorDocument.swift
GameEngine_Ver_1/MotionEditorApp/Engine/Keep_MotionEditorEngine.swift
GameEngine_Ver_1/MotionEditorApp/Evaluation/Keep_MotionEditorEvaluation.swift
GameEngine_Ver_1/MotionEditorApp/Runtime/Keep_MotionEditorRuntime.swift
GameEngine_Ver_1/MotionEditorApp/Tools/Keep_MotionEditorTools.swift
GameEngine_Ver_1/MotionEditorApp/UI/Keep_MotionEditorUI.swift
```

## 备注

这些文件仅用于 **保留目录骨架**（避免空目录不被 Git 追踪）。\n重命名为唯一 basename 后，不会再出现 `Keep.stringsdata` 的同名中间产物冲突。

