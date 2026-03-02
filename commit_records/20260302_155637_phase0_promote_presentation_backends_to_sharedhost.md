20260302_155637_phase0_promote_presentation_backends_to_sharedhost

## 目的

MotionEditor（方案三）要求 **不依赖 Legacy**。但 `ShellEngine`（包括 `EngineRuntimeShellEngine` 与后续 `MotionEditorEngine`）在 `bind/unbind` 时需要平台侧的 Presentation backends（feed/control），因此需要把这些 backends 从 `Legacy/Platforms` 上移到 `SharedHost`，作为可复用的宿主服务。

## 修改前

平台 Presentation backends 位于 Legacy：

```text
# Purpose: Legacy 平台 backends（上移前的位置）
GameEngine_Ver_1/Legacy/Platforms/iOS/IOSPresentationBackends.swift
GameEngine_Ver_1/Legacy/Platforms/macOS/MacPresentationBackends.swift
```

## 修改后

平台 Presentation backends 上移到 SharedHost：

```text
# Purpose: SharedHost 平台 backends（上移后的位置，供 Game/MotionEditor 共用）
GameEngine_Ver_1/SharedHost/Presentation/Platforms/iOS/IOSPresentationBackends.swift
GameEngine_Ver_1/SharedHost/Presentation/Platforms/macOS/MacPresentationBackends.swift
```

## 迁移证据（git rename）

```bash
# Command: git diff --cached --name-status
# Purpose: 记录 staged 的重命名（git mv），用于追踪历史
R100	GameEngine_Ver_1/Legacy/Platforms/iOS/IOSPresentationBackends.swift	GameEngine_Ver_1/SharedHost/Presentation/Platforms/iOS/IOSPresentationBackends.swift
R100	GameEngine_Ver_1/Legacy/Platforms/macOS/MacPresentationBackends.swift	GameEngine_Ver_1/SharedHost/Presentation/Platforms/macOS/MacPresentationBackends.swift
```

## 与代码架构的关系

- **文件**：`GameEngine_Ver_1/MainShell/EngineRuntimeShellEngine.swift`\n
  **函数**：`bind(...) / unbind()`（iOS/macOS 分支）\n
  **用途**：通过 `IOSPresentationFeedBackend/IOSPresentationControlBackend` 或 `MacPresentationFeedBackend/MacPresentationControlBackend` 将平台窗口/视图事实与请求接入引擎。\n
  这次迁移确保后续的 `MotionEditorEngine : ShellEngine` 可以直接依赖 `SharedHost/Presentation/Platforms/*`，保持边界清晰（SharedHost = 平台/宿主服务；Legacy = 旧入口残留）。

