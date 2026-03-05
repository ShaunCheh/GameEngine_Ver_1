20260305_122109_fbx_encoding1_zlib_inflate_attempts_and_fix

## Summary

- **现象**：在 MotionEditor 点击 **FBX**→Run 导入 `A2/2A.fbx` 时，解析在 `Objects/Geometry/Vertices` 失败。\n
- **根因（第一性）**：FBX Binary 的数组字段采用三元组头部：`(count, encoding, byteLen)`。\n
  - 当 `encoding=0`：payload 为原始数组字节。\n
  - 当 `encoding=1`：payload 为**压缩字节流**（理论上是 zlib/deflate 家族）。\n
  - `2A.fbx` 的 `Vertices`（type=`d`，double array）为 `encoding=1`，因此必须先解压才能读取顶点。\n
- **本次所有尝试**：\n
  1) Phase0 初版：仅支持 `encoding=0`，遇到 `encoding=1` 直接报不支持。\n
  2) Phase0.5 尝试 A：使用 `Compression`（`COMPRESSION_ZLIB`）单次解码。\n
  3) Phase0.5 尝试 B：部分导出器封装不标准，尝试“去掉 zlib header + Adler32”再解码。\n
  4) Phase0.5 最终方案：引入系统 `libz` 做 inflate，并分别尝试 **zlib/raw-deflate/gzip** 三种 windowBits（更鲁棒）。\n
- **当前运行日志**（用于定位）：\n
  - `FBX compressed array decode failed ... expectedBytes=380448 decodedBytes=0 ... nodePath=Objects/Geometry/Vertices`\n
  - 说明：压缩数组路径已经识别正确，进入了解压流程，但解压仍失败（decodedBytes=0）。后续可在此基础上继续做 payload 头部诊断（例如前缀 hex / zlib header 校验 / inflate 返回码）。\n

## 变更文件

- `GameEngine_Ver_1/SharedHost/Importers/FBX/FBXBinaryParser.swift`
- `GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift`

---

## 1) Phase0 → Phase0.5：从“不支持 encoding=1”升级为“支持压缩数组解码”

### Before（仅支持 encoding=0）

```swift
// Path: GameEngine_Ver_1/SharedHost/Importers/FBX/FBXBinaryParser.swift
// Type: FBXBinaryParser
// Function: readArrayPayload(_:debugName:nodePath:type:)
// Purpose: Phase0 只支持 raw 数组（encoding=0）；遇到 encoding=1 直接抛错
private static func readArrayPayload(
    _ r: inout Reader,
    debugName: String,
    nodePath: String,
    type: Character
) throws -> (count: Int, data: Data) {
    let h = try readArrayHeader(&r)
    let payload = try r.readData(count: h.byteLen)

    if h.encoding != 0 {
        throw FBXError.compressedArrayNotSupported(
            debugName: debugName,
            nodePath: nodePath,
            type: type,
            encoding: h.encoding,
            compressedBytes: h.byteLen,
            elementCount: h.count
        )
    }
    return (h.count, payload)
}
```

### After（encoding=1：解压为 raw bytes 再交给 array 解码）

```swift
// Path: GameEngine_Ver_1/SharedHost/Importers/FBX/FBXBinaryParser.swift
// Type: FBXBinaryParser
// Function: readArrayPayload(_:debugName:nodePath:type:)
// Purpose:
// - 支持 encoding=1：根据 type 推导解压后的 expectedBytes
// - 统一输出 raw payload（解压后字节）供 arrayInt32/arrayDouble 等继续解析
private static func readArrayPayload(
    _ r: inout Reader,
    debugName: String,
    nodePath: String,
    type: Character
) throws -> (count: Int, data: Data) {
    let h = try readArrayHeader(&r)
    let payload = try r.readData(count: h.byteLen)

    switch h.encoding {
    case 0:
        return (h.count, payload)

    case 1:
        let expectedBytes: Int = {
            switch type {
            case "f", "i": return max(0, h.count) * 4
            case "d", "l": return max(0, h.count) * 8
            case "b":      return max(0, h.count) * 1
            default:       return -1
            }
        }()
        let decoded = try decodeZlib(payload,
                                     expectedBytes: expectedBytes,
                                     debugName: debugName,
                                     nodePath: nodePath,
                                     type: type,
                                     elementCount: h.count)
        return (h.count, decoded)

    default:
        throw FBXError.corrupt(message: "unknown array encoding=\\(h.encoding)", debugName: debugName, nodePath: nodePath)
    }
}
```

---

## 2) 压缩数组解码：从 Compression 单次解码 → libz inflate 多策略（最终方案）

### After（最终方案：Compression 快路径 + libz inflate fallback）

```swift
// Path: GameEngine_Ver_1/SharedHost/Importers/FBX/FBXBinaryParser.swift
// Type: FBXBinaryParser
// Functions: decodeZlib(_:expectedBytes:...), decodeBufferZlibInflate(_:expectedBytes:windowBits:)
// Purpose:
// - 先用 Compression（COMPRESSION_ZLIB）尝试解码
// - 失败后用 libz inflate，依次尝试 windowBits:
//   - 15 (zlib)
//   - -15 (raw deflate)
//   - 47 (gzip/zlib auto)
// - 额外兜底：看起来像 zlib header 时，去头去 adler 再按 raw deflate inflate
private static func decodeZlib(
    _ compressed: Data,
    expectedBytes: Int,
    debugName: String,
    nodePath: String,
    type: Character,
    elementCount: Int
) throws -> Data {
    func decodeBufferCompression(_ src: Data) -> (decodedBytes: Int, out: Data) { /* ... */ }

    let a = decodeBufferCompression(compressed)
    if a.decodedBytes == expectedBytes { return a.out }

    let b = decodeBufferZlibInflate(compressed, expectedBytes: expectedBytes, windowBits: 15)
    if b.decodedBytes == expectedBytes { return b.out }

    let c = decodeBufferZlibInflate(compressed, expectedBytes: expectedBytes, windowBits: -15)
    if c.decodedBytes == expectedBytes { return c.out }

    let d = decodeBufferZlibInflate(compressed, expectedBytes: expectedBytes, windowBits: 15 + 32)
    if d.decodedBytes == expectedBytes { return d.out }

    if looksLikeZlibHeader(compressed), compressed.count > 6 {
        let raw = compressed.subdata(in: 2..<(compressed.count - 4))
        let e = decodeBufferZlibInflate(raw, expectedBytes: expectedBytes, windowBits: -15)
        if e.decodedBytes == expectedBytes { return e.out }
    }

    throw FBXError.compressedArrayDecodeFailed(
        debugName: debugName,
        nodePath: nodePath,
        type: type,
        compressedBytes: compressed.count,
        elementCount: elementCount,
        expectedBytes: expectedBytes,
        decodedBytes: 0
    )
}

private static func decodeBufferZlibInflate(_ src: Data, expectedBytes: Int, windowBits: Int32) -> (decodedBytes: Int, out: Data) {
    // inflateInit2_ + inflate(Z_FINISH) + 返回实际写入字节数
    // ... implementation ...
}
```

---

## 3) 运行时日志：标记“压缩数组解码能力已启用”，便于判定是否跑到新实现

### After

```swift
// Path: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Type: MotionEditorPhase1Runtime
// Function: runFbxImportA2_2A(tools:)
// Purpose: 导入前写入 feature 标记，确认运行的是带 encoding=1 解码逻辑的新版本
tools.appendFbxImportLogLine("=== FBX Import: \\(debugName) ===")
tools.appendFbxImportLogLine("[FBXImport] features: zlibArrays=enabled")
```

