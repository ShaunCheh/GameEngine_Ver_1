20260305_123916_fbx_phase0_5_encoding1_inflate_streaming_success

## Summary

- **目标**：完成 Phase 0.5 —— 让 FBX `encoding=1` 的压缩数组可被可靠解码，确保 `Objects/Geometry/Vertices` 不再报错，并能输出 `[FBXDump]` 摘要。\n
- **现象（修复前）**：`2A.fbx` 导入失败：\n
  - `FBX compressed array decode failed ... decodedBytes=0 ... nodePath=Objects/Geometry/Vertices`\n
  - 说明压缩数组识别正确，但解码失败。\n
- **根因**：\n
  - FBX Binary 的数组字段采用 `(count, encoding, byteLen)` 头；当 `encoding=1` 时 payload 为 deflate/zlib/gzip 族压缩字节流。\n
  - 之前的实现使用 `Compression.compression_decode_buffer` + 固定输出长度/一次性解码，遇到某些导出器/封装变体会返回 0。\n
- **最终解决方案**：\n
  - 解码路径升级为 **“Compression 快路径 + libz 流式 inflate 多策略”**：\n
    - windowBits=15（zlib）\n
    - windowBits=-15（raw deflate）\n
    - windowBits=47（gzip/zlib auto）\n
    - 以及“看起来像 zlib header 时：去掉 zlib header+adler → raw inflate”的兜底\n
  - 解码失败时错误信息增强：输出 `zlibRC/windowBits/prefixHex`，便于定位。\n
- **验收（修复后）**：点击 FBX 导入，得到：\n
  - `[FBXDump] A2/2A.fbx version=7500 connections=... Geometry=...` \n
  - `[FBXImport] OK dtMs=...` \n
  - 说明 `Vertices` 压缩数组已能解码，DOM 能继续解析。\n

## 变更文件

- `GameEngine_Ver_1/SharedHost/Importers/FBX/FBXBinaryParser.swift`

---

## 1) Phase0.5：readArrayPayload 支持 encoding=1（解压后再解码数组）

### Before（Phase0：不支持 encoding=1）

```swift
// Path: GameEngine_Ver_1/SharedHost/Importers/FBX/FBXBinaryParser.swift
// Function: readArrayPayload(_:debugName:nodePath:type:)
// Purpose: Phase0 只允许 encoding=0；encoding=1 直接抛错
let h = try readArrayHeader(&r)
let payload = try r.readData(count: h.byteLen)
if h.encoding != 0 {
    throw FBXError.compressedArrayNotSupported(...)
}
return (h.count, payload)
```

### After（Phase0.5：encoding=1 走解压）

```swift
// Path: GameEngine_Ver_1/SharedHost/Importers/FBX/FBXBinaryParser.swift
// Function: readArrayPayload(_:debugName:nodePath:type:)
// Purpose:
// - encoding=1：根据 type 推导 expectedBytes，解压为 raw bytes
// - 输出 raw payload 交给 arrayInt32/arrayDouble 等继续解析
switch h.encoding {
case 0:
    return (h.count, payload)
case 1:
    let expectedBytes = /* type=f/i => 4*count; d/l => 8*count; b => 1*count */
    let decoded = try decodeZlib(payload, expectedBytes: expectedBytes, ...)
    return (h.count, decoded)
default:
    throw FBXError.corrupt(...)
}
```

---

## 2) Phase0.5：压缩数组解码的所有尝试与最终方案

### Before（一次性解码，失败信息不足）

```swift
// Path: GameEngine_Ver_1/SharedHost/Importers/FBX/FBXBinaryParser.swift
// Function: decodeZlib(...)
// Problem: compression_decode_buffer 单次解码失败时 decodedBytes=0，难以适配封装变体
compression_decode_buffer(dst, expectedBytes, src, src.count, nil, COMPRESSION_ZLIB)
```

### After（最终：Compression 快路径 + libz 流式 inflate 多策略）

```swift
// Path: GameEngine_Ver_1/SharedHost/Importers/FBX/FBXBinaryParser.swift
// Functions: decodeZlib(...), decodeBufferZlibInflateAll(...), looksLikeZlibHeader(...), hexPrefix(...)
// Purpose:
// - 快路径：Compression(COMPRESSION_ZLIB)
// - 兜底：libz 流式 inflate（动态扩容输出）并尝试 windowBits=15/-15/47
// - 错误增强：输出 zlibRC/windowBits/prefixHex
let a = decodeBufferCompression(compressed)
if a.decodedBytes == expectedBytes { return a.out }

let b = decodeBufferZlibInflateAll(compressed, windowBits: 15)      // zlib
let c = decodeBufferZlibInflateAll(compressed, windowBits: -15)     // raw deflate
let d = decodeBufferZlibInflateAll(compressed, windowBits: 15 + 32) // gzip/zlib auto

if looksLikeZlibHeader(compressed) {
    let raw = compressed.subdata(in: 2..<(compressed.count - 4)) // strip zlib header+adler
    let e = decodeBufferZlibInflateAll(raw, windowBits: -15)
}

throw FBXError.compressedArrayDecodeFailed(... zlibRC: best.rc, windowBits: best.windowBits, prefixHex: prefixHex)
```

---

## 3) 验收输出（修复后）

```text
[FBXDump] A2/2A.fbx version=7500 connections=729 Geometry=13 Model=147 Deformer=200 Pose=1 Material=8 Texture=14 Video=14
[FBXImport] OK dtMs=507
```

