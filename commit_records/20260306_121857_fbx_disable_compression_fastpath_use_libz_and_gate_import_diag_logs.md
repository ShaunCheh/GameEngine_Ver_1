20260306_121857_fbx_disable_compression_fastpath_use_libz_and_gate_import_diag_logs

## 背景 / 根因定位结论

FBX 压缩数组（`encoding=1`）的解码此前同时存在两条路径：

- `Compression.framework`：`compression_decode_buffer(..., COMPRESSION_ZLIB)`（快路径）
- libz：`inflate`（fallback）

在实际运行中验证到：**同一份压缩 payload（`compHash` 一致）**，`Compression.framework` 有概率解出**内容错误但长度仍等于 `expectedBytes`** 的数据（`decHash` 与 libz 不同），导致 `Vertices` 中出现 `NaN/超大 double`，在 `Double -> Float` 转换时变为 `NaN/Inf`，最终污染 bounds（`-inf/inf/nan`）并触发 mesh gate：该 mesh 不进入列表和画面。

因此本次修改选择 **方案B：全局禁用 Compression 快路径，统一使用 libz inflate**，从根因消除“概率性 mesh 不出现”。

同时将这段排查期间引入的 FBX 导入重日志加开关默认关闭，避免常态刷屏。

## 修改点 1：禁用 Compression 快路径（压缩数组统一走 libz）

### 修改前（存在 Compression 快路径，且“长度正确即认为内容正确”）

```swift
// File: GameEngine_Ver_1/SharedHost/Importers/FBX/FBXBinaryParser.swift
// Function: decodeZlib(_:expectedBytes:debugName:nodePath:type:elementCount:)
// 功能: 对 FBX 压缩数组 payload 进行 zlib 解码（包含 Compression 快路径）
import Compression

func decodeZlib(...) throws -> Data {
    func decodeBufferCompression(_ src: Data) -> (decodedBytes: Int, out: Data) {
        var out = Data(count: expectedBytes)
        let decoded: Int = out.withUnsafeMutableBytes { dstRaw in
            src.withUnsafeBytes { srcRaw in
                // ... baseAddress 取指针 ...
                return compression_decode_buffer(
                    dst,
                    expectedBytes,
                    s,
                    src.count,
                    nil,
                    COMPRESSION_ZLIB
                )
            }
        }
        return (decoded, out)
    }

    // Attempt A: decode via Compression framework (fast path).
    let a = decodeBufferCompression(compressed)
    if a.decodedBytes == expectedBytes {
        return a.out
    }

    // Attempt B: fallback to libz inflate...
}
```

### 修改后（移除 Compression 快路径，统一走 libz inflate；确保 determinism）

```swift
// File: GameEngine_Ver_1/SharedHost/Importers/FBX/FBXBinaryParser.swift
// Function: decodeZlib(_:expectedBytes:debugName:nodePath:type:elementCount:)
// 功能: 对 FBX 压缩数组 payload 进行 zlib 解码（仅使用 libz inflate，避免非确定性错误解码）
func decodeZlib(...) throws -> Data {
    // Attempt B: robust fallback using zlib inflate with different windowBits (streaming, dynamic output).
    //
    // Use libz inflate for correctness + determinism (Compression fast path removed).
    let prefixHex = hexPrefix(compressed, maxBytes: 16)

    let b = decodeBufferZlibInflateAll(compressed, windowBits: 15)
    if b.rc == Z_STREAM_END, b.out.count == expectedBytes { return b.out }

    let c = decodeBufferZlibInflateAll(compressed, windowBits: -15)
    if c.rc == Z_STREAM_END, c.out.count == expectedBytes { return c.out }

    let d = decodeBufferZlibInflateAll(compressed, windowBits: 15 + 32)
    if d.rc == Z_STREAM_END, d.out.count == expectedBytes { return d.out }

    // ... strip header + raw inflate 的兜底逻辑保持不变 ...
}
```

## 修改点 2：FBX 导入诊断日志加开关（默认关闭）

### 修改前（每次导入都会安装 hook + 输出大量诊断日志）

```swift
// File: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Function: runFbxImportA2_2A(tools:assets:)
// 功能: 每次导入都安装 arrayDecodeDebugHook 并输出 [FBXArray]/[FBXGeoDiag]/[FBXMeshGate]/[FBXMeshList] 等重日志
FBXBinaryParser.arrayDecodeDebugHook = { [weak tools] ev in
    // ... 过滤 Vertices ...
    tools.appendFbxImportLogLine("[FBXArray] ...")
}
defer { FBXBinaryParser.arrayDecodeDebugHook = nil }

let doc = try FBXBinaryParser.parse(...)
dumpFbxGeometryArraysDiag(doc: doc, ...)

// per-mesh gate log / mesh list log / GPU 预热告警等也会常态输出
```

### 修改后（新增 `fbxImportDiagEnabled`，默认 `false`；只在需要排查时打开）

```swift
// File: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Function: runFbxImportA2_2A(tools:assets:)
// 功能: 诊断日志开关默认关闭；仅在排查时输出重日志与安装 hook
private var fbxImportDiagEnabled: Bool = false

if fbxImportDiagEnabled {
    FBXBinaryParser.arrayDecodeDebugHook = { [weak tools] ev in
        // ... 过滤 Vertices ...
        tools.appendFbxImportLogLine("[FBXArray] ...")
    }
    defer { FBXBinaryParser.arrayDecodeDebugHook = nil }
}

let doc = try FBXBinaryParser.parse(...)
if fbxImportDiagEnabled {
    dumpFbxGeometryArraysDiag(doc: doc, ...)
}

// 其余 [FBXMeshGate]/[FBXMeshList]/GPU 预热等日志同样由开关控制
// 非诊断模式下仍会在 bounds 非有限时输出必要的 SKIP 日志（用于保护与最小可见性）
```

## 行为变化（对外可见）

- **之前**：导入同一个 FBX，`0-Body-0` 可能概率性消失（列表从 13 变 12），且日志中可见 `Vertices` 出现 `NaN/Inf` 与非有限 bounds。
- **现在**：压缩数组解码路径确定为 libz inflate，导入结果稳定；默认不再刷大量诊断日志，需要时可临时打开 `fbxImportDiagEnabled` 继续抓细节。

