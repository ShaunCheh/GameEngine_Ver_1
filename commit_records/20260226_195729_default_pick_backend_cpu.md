20260226_195729

## 目标

将骨架查看场景的默认 picking 后端从 **GPU picking** 改为 **CPU picking**，以获得更稳定、更符合交互直觉的命中效果；同时保留 DebugMenu 中的 GPU/CPU 切换选项，便于对比与回退。

## 修改点

仅修改默认值，不改任何切换 UI、不删除 GPU picking 路径。

### 修改前

默认使用 GPU picking：

```diff
// File: GameEngine_Ver_1/Runtime/Scenes/Nier2BSkeletonViewerScene.swift
// Location: Nier2BSkeletonViewerScene properties
@@
- var debugPickBackend: DebugPickBackend = .gpu
```

### 修改后

默认改为 CPU picking：

```diff
// File: GameEngine_Ver_1/Runtime/Scenes/Nier2BSkeletonViewerScene.swift
// Location: Nier2BSkeletonViewerScene properties
@@
+ var debugPickBackend: DebugPickBackend = .cpu
```

## 验证方法

1. 启动并进入 `角色骨架 / Character Skeleton` 场景\n
2. 不做任何设置，直接 hover/click 观察命中应默认走 CPU picking（不再发起 GPU `requestPick`）\n
3. 打开 DebugMenu，将 `Picking 后端 / Pick Backend` 手动切回 `GPU (ID buffer)`，确认仍可使用 GPU picking\n

