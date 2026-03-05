20260305_210741_motioneditor_fbx_import_async_apply_and_timing_logs

## 背景与问题

用户反馈 MotionEditor 的 FBX 面板点击 `Run (2A.fbx)` 后表现不稳定：

- 有时从点击到 mesh 列表/画面更新间隔很久
- 有时点击后看起来“什么都不显示”（尤其连续 `Cmd+R` 多次启动时更明显）

## 根因

`A2/2A.fbx` 的导入流程（读文件、解析 DOM、提取 Mesh/Placement/Skeleton、注册 GPU 资源、刷新列表）原先在 `MotionEditorPhase1Runtime.tick(...)` 的同一帧内同步执行。

当导入耗时较长时，会阻塞 UI/渲染线程，导致：

- 面板看起来“卡住/长时间不刷新”
- 不同运行/不同次点击表现差异明显（文件系统缓存、解析器内存分配、资源缓存冷/热启动差异）

## 修改目标

把 FBX 导入改为：

- **后台线程解析/提取**（不阻塞 UI/渲染）
- **Runtime tick 中应用结果**（注册 `fbxTemp` mesh、更新列表、刷新相机 target 等）
- **分段耗时日志**（定位慢在读文件/解析/提取/应用哪一步）
- **stale 丢弃**（连续点击 Run 时，旧任务完成不覆盖新任务）

## 修改前后对比（关键路径）

### 修改前：同步导入（阻塞）

在 `tick(...)` 消费事件时，直接调用 `runFbxImportA2_2A(tools:assets:)`，内部同步执行：

- `Data(contentsOf:)`
- `FBXBinaryParser.parse`
- `FBXMeshExtractor.extractAllMeshes`
- `FBXModelPlacementExtractor.extractPlacement`
- `FBXSkeletonExtractor.extractSkeleton`
- `assets.setFbxTempMesh(...)` + 更新 `fbxPreviewMeshes` + 更新列表

### 修改后：异步导入 + apply

新增两段式流程：

1. `startFbxImportA2_2AAsync(tools:)`：启动后台解析/提取，记录 serial，输出分段耗时日志
2. `applyFbxImportA2_2AIfReady(serial:tools:assets:)`：在 Runtime tick 中应用 pending 结果

并新增内部事件 `fbxImportApplyA2_2A(serial:)` 用于“后台任务完成 -> 触发 apply”。

## 关键代码改动

### 1) 新增 ToolEvent：`fbxImportApplyA2_2A(serial:)`

```19:34:GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolEvents.swift
enum MotionEditorToolEvent: Equatable {
    // ...
    case fbxImportRunA2_2A
    /// Internal: Async FBX import finished parsing; Runtime should apply the pending result.
    case fbxImportApplyA2_2A(serial: Int)
    // ...
}
```

### 2) Runtime：新增 pending 结果结构与串行号

```35:63:GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Async FBX import: parse/extract off the render thread, then apply results in Runtime tick.
private let fbxImportLock = NSLock()
private var fbxImportSerial: Int = 0
private var fbxImportPendingA2: FbxImportA2Result? = nil

private struct FbxImportA2Result {
    var serial: Int
    var extractedAll: [(mesh: FBXMeshExtractor.MeshData, summary: FBXMeshExtractor.MeshSummary)]
    var placement: FBXModelPlacementExtractor.Placement?
    var skeletonLines: [RenderLineVertex]
    var dumpLines: [String]
    // 分段耗时
    var dtReadMs: Int
    var dtParseMs: Int
    var dtExtractMs: Int
    var dtPlacementMs: Int
    var dtSkeletonMs: Int
}
```

### 3) 事件消费：Run -> async start；Apply -> apply pending

```136:171:GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
for e in toolEvents {
    switch e {
    case .fbxImportRunA2_2A:
        startFbxImportA2_2AAsync(tools: ctx.tools)

    case .fbxImportApplyA2_2A(let serial):
        applyFbxImportA2_2AIfReady(serial: serial, tools: ctx.tools, assets: ctx.assets)
    // ...
    }
}
```

### 4) 分段耗时日志与 stale 丢弃

后台任务输出：

- `dtReadMs / dtParseMs / dtExtractMs / dtPlacementMs / dtSkeletonMs`
- `asyncDone serial=... dtTotalMs=...`
- 如果 serial 过期：`asyncDone stale ... (discarded)`

apply 阶段输出：

- `apply OK serial=... dtApplyMs=... ...`

## 结果

- 导入重活从 UI/渲染线程移到后台线程执行，避免“点击后长时间不刷新/看似不显示”
- 新增可复现的分段耗时日志，便于定位性能瓶颈
- 连续点击 Run 时旧结果不再覆盖新结果（stale 丢弃）

