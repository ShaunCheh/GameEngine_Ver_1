---
name: FBX压缩数组解码去除Compression快路径
overview: 通过禁用 Compression.framework 的 zlib 解码快路径，统一改用 libz inflate，消除同一 FBX 输入在不同导入中解码结果不一致导致的 NaN/Inf 顶点与 mesh 缺失问题。
todos:
  - id: disable-compression-fastpath
    content: 在 `FBXBinaryParser.decodeZlib` 禁用 Compression fast path，统一走 libz inflate 回退链路。
    status: pending
  - id: remove-crosscheck-infra
    content: 移除为方案1添加的 cross-check/mismatch 结构字段与相关日志分支，保持代码简洁。
    status: pending
  - id: gate-fbx-debug-logs
    content: 为 `MotionEditorPhase1Runtime` 中 FBX 导入定位日志与 hook 安装添加默认关闭的开关，避免常态刷屏。
    status: pending
  - id: verify-repeat-import
    content: 本地重复导入验证 mesh 列表稳定为 13，`0-Body-0` 不再被 gate 掉（必要时打开诊断开关观察 `Vertices` 指标）。
    status: pending
isProject: false
---

## 背景与结论（已验证）

- 同一份 `Objects/Geometry/Vertices` 压缩 payload（`compHash` 相同）在两次导入中：
  - 走 `zlib.inflate(windowBits=15)` 时 `decHash` 稳定且 `Vertices` 全有限值，mesh 可见
  - 走 `compression_decode_buffer(COMPRESSION_ZLIB)` 时 `decHash` 不同且出现 `nan/tooLargeForFloat`，mesh 被 gate 掉
- 说明根因是 **Compression.framework 的 zlib 解码快路径偶发产出错误内容但仍返回 expectedBytes**，当前代码把“长度正确”当成“内容正确”。

## 目标

- 全局禁用 `compression_decode_buffer(..., COMPRESSION_ZLIB)` 快路径。
- 所有 `encoding=1` 的压缩数组统一使用 `zlib.inflate`（含 windowBits 变体与“strip header”兜底）。
- 保留现有定位日志能力，但默认关闭（需要时手动开启）。

## 具体改动

- 在 [GameEngine_Ver_1/SharedHost/Importers/FBX/FBXBinaryParser.swift](GameEngine_Ver_1/SharedHost/Importers/FBX/FBXBinaryParser.swift) 的 `decodeZlib(...)`：
  - 移除/禁用 Attempt A（Compression fast path）。
  - 以 `decodeBufferZlibInflateAll` 作为唯一解码来源（保持现有 windowBits=15/-15/47 与 strip-header 的回退逻辑）。
  - 同时删除本次为交叉验证加入的 `DECODE_MISMATCH` 相关分支/字段（因为 Compression 分支不再存在）。
- 在 [GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift](GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift)：
  - 将当前用于定位的 `[FBXArray]`/`[FBXGeoDiag]`/`[FBXMeshGate]` 等详细日志与 `arrayDecodeDebugHook` 安装逻辑，统一加一个本地开关（例如 `private let fbxImportDiagEnabled = false`）。
  - 默认不输出大量日志；当需要复现/对比时，临时改为 `true` 再抓日志。

## 验证方式（不依赖断点）

- 重复点击 FBX 导入多次（建议 30~100 次）：
  - 期望 `0-Body-0` 不再出现 `include=false`/`nonFiniteBounds`，mesh 列表恒为 13。
  - 如果开启诊断开关，期望每次 `Vertices` 均为 `nan=0`、`tooLargeForFloat=0`，且 `decHash` 稳定。

## 风险与回滚

- 风险：解压性能可能略降（Compression 快路径被移除）。
- 回滚：如需恢复对比，可重新引入快路径，但必须加“内容校验”（例如 Adler-32 校验）后才允许采用快路径输出。

