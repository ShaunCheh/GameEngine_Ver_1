20260302_151249_planA_filetree_reorg_sharedhost_gameapp_motioneditor

## 背景 / 目的

在 **方案A（单 target + 目录强隔离）** 下，重整 `GameEngine_Ver_1/` 的文件树，明确区分：

- **MainShell（HostApp/ModeHost）**：平台入口与模式切换（Game/Editor/MotionEditor）。
- **SharedHost（共享宿主服务）**：Presentation/Input/Rendering/Viewport/Eventing/Assets 等“宿主级”基础设施。
- **GameApp（Game 专属）**：`GameInstance/SceneStack/World/Systems/Physics` 等游戏运行时与模拟。
- **MotionEditorApp（MotionEditor 专属）**：编辑器未来的 `Engine/Runtime/Document/Tools/Evaluation/UI` 骨架（目前仅占位，后续实现）。
- **Legacy（旧平台入口）**：把旧 `Platforms/` 收拢，避免与 `MainShell` 入口混淆。

同时确认 `.glb/.stl/.obj` 模型会同时用于 **Game + MotionEditor**，因此统一归到 SharedHost 的模型原始资产目录。

## 修改前：`GameEngine_Ver_1/` 顶层混合放置（来自 HEAD）

```bash
# File: GameEngine_Ver_1/ (HEAD snapshot)
# Command: git ls-tree --name-only HEAD:GameEngine_Ver_1
# Purpose: 查看重整前的目录/文件布局（commit 前状态）
Assets.xcassets
Assets
Camera
Engine
Eventing
Gltf
Input
MainShell
PhysicsTypes.swift
PhysicsWorld.swift
Platforms
Presentation
Rendering
Runtime
SimdMath.swift
Systems
Viewport
World
cube.obj
fbx-nier.glb
nier_2b.stl
nier_2b_.stl
```

## 修改后：顶层变为 Host/Shared/Game/Editor 明确分层（当前工作区）

```bash
# File: GameEngine_Ver_1/
# Command: ls GameEngine_Ver_1
# Purpose: 查看重整后的目录分层
Assets.xcassets
GameApp
Legacy
MainShell
MotionEditorApp
SharedHost
```

## 关键迁移点

### 1) SharedHost：宿主级基础设施统一下沉

将原本散落在 `GameEngine_Ver_1/` 根的宿主服务迁移到：

```text
GameEngine_Ver_1/SharedHost/
  Assets/
  Camera/
  EngineHost/
  Eventing/
  Gltf/
  Input/
  Presentation/
  Rendering/
  Viewport/
  SimdMath.swift
```

### 2) GameApp：Game 专属运行时与模拟上收

将原 `Runtime/World/Systems/Physics*.swift` 迁移到：

```text
GameEngine_Ver_1/GameApp/
  Runtime/                         # GameInstance/SceneStack/Scenes/Demo 等
  Simulation/
    World/
    Systems/
    Physics/
```

### 3) Legacy：旧 `Platforms/` 收拢，避免入口混淆

原 `GameEngine_Ver_1/Platforms/*` 整体迁移到：

```text
GameEngine_Ver_1/Legacy/Platforms/
```

### 4) 共享模型原始资产：统一归档到 SharedHost

确认模型会同时用于 Game 与 MotionEditor，因此把根目录的源模型迁移到：

```text
GameEngine_Ver_1/SharedHost/Assets/Models/Raw/
```

并完成文件迁移：

```bash
# Directory: GameEngine_Ver_1/SharedHost/Assets/Models/Raw
# Command: ls GameEngine_Ver_1/SharedHost/Assets/Models/Raw
# Purpose: 验证共享模型原始资产已集中归档
cube.obj
fbx-nier.glb
nier_2b_.stl
nier_2b.stl
```

## 迁移清单（代表性摘录）

本次主要是 **git mv（rename）** 形成的路径变更。下面示例来自：

```bash
# Command: git diff --cached --name-status
# Purpose: 查看 staged 的目录迁移（rename）清单
```

代表性摘录（其余条目同模式，省略）：

```text
R100  GameEngine_Ver_1/Input/InputSystem.swift                 GameEngine_Ver_1/SharedHost/Input/InputSystem.swift
R100  GameEngine_Ver_1/Presentation/PresentationCore.swift      GameEngine_Ver_1/SharedHost/Presentation/PresentationCore.swift
R100  GameEngine_Ver_1/Rendering/Renderer.swift                 GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift
R100  GameEngine_Ver_1/Runtime/GameInstance.swift               GameEngine_Ver_1/GameApp/Runtime/GameInstance.swift
R100  GameEngine_Ver_1/World/World.swift                         GameEngine_Ver_1/GameApp/Simulation/World/World.swift
R100  GameEngine_Ver_1/Systems/WorldPhysicsSystem.swift          GameEngine_Ver_1/GameApp/Simulation/Systems/WorldPhysicsSystem.swift
R100  GameEngine_Ver_1/Platforms/iOS/iOSViewController.swift     GameEngine_Ver_1/Legacy/Platforms/iOS/iOSViewController.swift
R100  GameEngine_Ver_1/fbx-nier.glb                              GameEngine_Ver_1/SharedHost/Assets/Models/Raw/fbx-nier.glb
```

## MotionEditorApp 目录骨架（占位）

为了后续 MotionEditor 实现，新增目录骨架并用 `.gitkeep` 保留空目录：

```text
GameEngine_Ver_1/MotionEditorApp/
  Engine/.gitkeep
  Runtime/.gitkeep
  Document/.gitkeep
  Tools/.gitkeep
  Evaluation/.gitkeep
  UI/.gitkeep
  Content/.gitkeep
```

同理，`GameApp/Engine` 与 `GameApp/Content` 也用 `.gitkeep` 保留目录结构。

## 备注：Xcode 工程文件为何无需改动

本仓库的 `GameEngine_Ver_1.xcodeproj` 使用了 `PBXFileSystemSynchronizedRootGroup`（文件系统同步 root group）。因此目录重排主要通过文件系统变化反映到工程视图，不需要逐条更新 `project.pbxproj` 的 group path。

