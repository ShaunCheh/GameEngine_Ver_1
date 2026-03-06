import Foundation
import Compression
import zlib

enum FBXBinaryParser {
    // MARK: - Debug hook (optional)

    struct ArrayDecodeDebugEvent: Sendable {
        var debugName: String
        var nodePath: String
        var type: Character
        var count: Int
        var encoding: Int
        var byteLen: Int
        var expectedBytes: Int?

        // For encoding=1 (compressed)
        var compressedBytes: Int?
        var compressedPrefixHex: String?
        var compressedHash: UInt64?

        // Decoded payload (encoding=0 raw payload; encoding=1 decoded output)
        var decodedBytes: Int?
        var decodedHash: UInt64?

        // Optional secondary decode (for cross-check / mismatch debugging)
        var altDecodedBytes: Int?
        var altDecodedHash: UInt64?
        var altMethod: String?
        var altZlibWindowBits: Int32?
        var altZlibRC: Int32?

        // How decoding succeeded (or what was attempted)
        var method: String
        var zlibWindowBits: Int32?
        var zlibRC: Int32?
    }

    /// Optional debug hook to observe array decode events.
    ///
    /// Notes:
    /// - This is intended for local debugging only.
    /// - If you call `parse(...)` concurrently from multiple threads, you should not use this global hook.
    static var arrayDecodeDebugHook: (@Sendable (ArrayDecodeDebugEvent) -> Void)? = nil

    enum FBXError: Error, CustomStringConvertible {
        case tooSmall(debugName: String)
        case badMagic(debugName: String)
        case unsupportedVersion(version: Int, debugName: String)
        case corrupt(message: String, debugName: String, nodePath: String?)
        case compressedArrayDecodeFailed(debugName: String, nodePath: String, type: Character, compressedBytes: Int, elementCount: Int, expectedBytes: Int, decodedBytes: Int, zlibRC: Int32, windowBits: Int32, prefixHex: String)

        var description: String {
            switch self {
            case .tooSmall(let n):
                return "FBX too small: \(n)"
            case .badMagic(let n):
                return "FBX bad magic: \(n)"
            case .unsupportedVersion(let v, let n):
                return "FBX unsupported version=\(v): \(n)"
            case .corrupt(let msg, let n, let path):
                if let path {
                    return "FBX corrupt: \(msg) file=\(n) nodePath=\(path)"
                }
                return "FBX corrupt: \(msg) file=\(n)"
            case .compressedArrayDecodeFailed(let n, let path, let type, let compressedBytes, let count, let expectedBytes, let decodedBytes, let rc, let wb, let hex):
                return "FBX compressed array decode failed: type=\(type) bytes=\(compressedBytes) count=\(count) expectedBytes=\(expectedBytes) decodedBytes=\(decodedBytes) zlibRC=\(rc) windowBits=\(wb) prefix=\(hex) file=\(n) nodePath=\(path)"
            }
        }
    }

    /// Parse a Binary FBX blob into a DOM tree (Phase 0).
    ///
    /// Supported:
    /// - Binary FBX versions: 7400/7500/7700 (and any >= 7400 with the same header rules).
    /// - NodeRecord tree + common scalar and array property types.
    ///
    /// Not yet supported:
    /// - Compressed arrays (encoding=1). This is handled in Phase 0.5.
    static func parse(_ data: Data, debugName: String = "<data>") throws -> FBXDocument {
        var r = Reader(data: data, debugName: debugName)

        let magic = "Kaydara FBX Binary  \u{00}\u{1A}\u{00}".data(using: .ascii)!
        if data.count < magic.count + 4 { throw FBXError.tooSmall(debugName: debugName) }
        if data.prefix(magic.count) != magic { throw FBXError.badMagic(debugName: debugName) }
        r.i = magic.count

        let version = Int(try r.readI32LE())
        if version < 7400 {
            throw FBXError.unsupportedVersion(version: version, debugName: debugName)
        }

        var pathStack: [String] = []
        let nodes = try readNodeList(&r, version: version, stopAtEndOffset: nil, pathStack: &pathStack)
        return FBXDocument(version: version, nodes: nodes, debugName: debugName)
    }

    // MARK: - Node records

    private static func readNodeList(
        _ r: inout Reader,
        version: Int,
        stopAtEndOffset: Int?,
        pathStack: inout [String]
    ) throws -> [FBXNode] {
        var out: [FBXNode] = []
        while true {
            if let end = stopAtEndOffset, r.i >= end { break }
            let start = r.i
            guard let node = try readNodeRecord(&r, version: version, pathStack: &pathStack) else {
                break
            }
            out.append(node)

            if let end = stopAtEndOffset {
                // Safety: ensure progress within child section.
                if r.i <= start {
                    throw FBXError.corrupt(message: "nodeRecord made no progress", debugName: r.debugName, nodePath: pathStack.joined(separator: "/"))
                }
                if r.i > end {
                    throw FBXError.corrupt(message: "nodeRecord overflowed endOffset (pos=\(r.i) end=\(end))", debugName: r.debugName, nodePath: pathStack.joined(separator: "/"))
                }
            }
        }
        return out
    }

    private static func readNodeRecord(
        _ r: inout Reader,
        version: Int,
        pathStack: inout [String]
    ) throws -> FBXNode? {
        let use64 = (version >= 7500)

        let endOffset: Int
        let numProps: Int
        let propListLen: Int
        if use64 {
            endOffset = Int(try r.readI64LE())
            numProps = Int(try r.readI64LE())
            propListLen = Int(try r.readI64LE())
        } else {
            endOffset = Int(try r.readI32LE())
            numProps = Int(try r.readI32LE())
            propListLen = Int(try r.readI32LE())
        }
        let nameLen = Int(try r.readU8())

        // Null record sentinel: all zeros.
        if endOffset == 0, numProps == 0, propListLen == 0, nameLen == 0 {
            return nil
        }

        if endOffset < r.i {
            throw FBXError.corrupt(message: "endOffset < currentPos (end=\(endOffset) pos=\(r.i))", debugName: r.debugName, nodePath: pathStack.joined(separator: "/"))
        }

        let name = try r.readString(count: nameLen)
        pathStack.append(name)
        defer { _ = pathStack.popLast() }

        var props: [FBXProperty] = []
        if numProps > 0 { props.reserveCapacity(numProps) }
        for _ in 0..<max(0, numProps) {
            props.append(try readProperty(&r, nodePath: pathStack.joined(separator: "/")))
        }

        // Children occupy the region until endOffset.
        let children = try readNodeList(&r, version: version, stopAtEndOffset: endOffset, pathStack: &pathStack)

        // Align to endOffset if there are remaining bytes (some exporters may include padding).
        if r.i < endOffset {
            _ = try r.skip(bytes: endOffset - r.i)
        }

        return FBXNode(name: name, properties: props, children: children)
    }

    // MARK: - Properties

    private static func readProperty(_ r: inout Reader, nodePath: String) throws -> FBXProperty {
        let t = try r.readU8()
        switch t {
        // Scalars
        case ASCII.Y:
            return .int16(try r.readI16LE())
        case ASCII.I:
            return .int32(try r.readI32LE())
        case ASCII.L:
            return .int64(try r.readI64LE())
        case ASCII.F:
            return .float(try r.readF32LE())
        case ASCII.D:
            return .double(try r.readF64LE())
        case ASCII.C:
            return .bool((try r.readU8()) != 0)
        case ASCII.S:
            let n = Int(try r.readU32LE())
            return .string(try r.readString(count: n))
        case ASCII.R:
            let n = Int(try r.readU32LE())
            return .raw(try r.readData(count: n))

        // Arrays
        case ASCII.f:
            return .arrayFloat(try readArrayFloat(&r, debugName: r.debugName, nodePath: nodePath))
        case ASCII.d:
            return .arrayDouble(try readArrayDouble(&r, debugName: r.debugName, nodePath: nodePath))
        case ASCII.i:
            return .arrayInt32(try readArrayInt32(&r, debugName: r.debugName, nodePath: nodePath))
        case ASCII.l:
            return .arrayInt64(try readArrayInt64(&r, debugName: r.debugName, nodePath: nodePath))
        case ASCII.b:
            return .arrayBool(try readArrayBool(&r, debugName: r.debugName, nodePath: nodePath))

        default:
            let ch = Character(UnicodeScalar(t))
            throw FBXError.corrupt(message: "unsupported property type '\(ch)' (\(t))", debugName: r.debugName, nodePath: nodePath)
        }
    }

    private static func readArrayHeader(_ r: inout Reader) throws -> (count: Int, encoding: Int, byteLen: Int) {
        let count = Int(try r.readI32LE())
        let encoding = Int(try r.readI32LE())
        let byteLen = Int(try r.readI32LE())
        return (count, encoding, byteLen)
    }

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
            if let hook = arrayDecodeDebugHook,
               nodePath.hasSuffix("Vertices"),
               (type == "d" || type == "f") {
                var ev = ArrayDecodeDebugEvent(
                    debugName: debugName,
                    nodePath: nodePath,
                    type: type,
                    count: h.count,
                    encoding: h.encoding,
                    byteLen: h.byteLen,
                    expectedBytes: nil,
                    compressedBytes: nil,
                    compressedPrefixHex: nil,
                    compressedHash: nil,
                    decodedBytes: payload.count,
                    decodedHash: hashSampleFNV1a64(payload),
                    altDecodedBytes: nil,
                    altDecodedHash: nil,
                    altMethod: nil,
                    altZlibWindowBits: nil,
                    altZlibRC: nil,
                    method: "raw",
                    zlibWindowBits: nil,
                    zlibRC: nil
                )
                hook(ev)
            }
            return (h.count, payload)

        case 1:
            let expectedBytes: Int = {
                switch type {
                case "f", "i":
                    return max(0, h.count) * 4
                case "d", "l":
                    return max(0, h.count) * 8
                case "b":
                    return max(0, h.count) * 1
                default:
                    return -1
                }
            }()
            if expectedBytes < 0 {
                throw FBXError.corrupt(message: "compressed array unsupported elemType=\(type)", debugName: debugName, nodePath: nodePath)
            }

            let decoded = try decodeZlib(payload,
                                         expectedBytes: expectedBytes,
                                         debugName: debugName,
                                         nodePath: nodePath,
                                         type: type,
                                         elementCount: h.count)

            if let hook = arrayDecodeDebugHook,
               nodePath.hasSuffix("Vertices"),
               (type == "d" || type == "f") {
                var ev = ArrayDecodeDebugEvent(
                    debugName: debugName,
                    nodePath: nodePath,
                    type: type,
                    count: h.count,
                    encoding: h.encoding,
                    byteLen: h.byteLen,
                    expectedBytes: expectedBytes,
                    compressedBytes: payload.count,
                    compressedPrefixHex: hexPrefix(payload, maxBytes: 16),
                    compressedHash: hashSampleFNV1a64(payload),
                    decodedBytes: decoded.count,
                    decodedHash: hashSampleFNV1a64(decoded),
                    altDecodedBytes: nil,
                    altDecodedHash: nil,
                    altMethod: nil,
                    altZlibWindowBits: nil,
                    altZlibRC: nil,
                    method: "compressed(decoded)",
                    zlibWindowBits: nil,
                    zlibRC: nil
                )
                hook(ev)
            }
            return (h.count, decoded)

        default:
            throw FBXError.corrupt(message: "unknown array encoding=\(h.encoding) type=\(type) count=\(h.count) bytes=\(h.byteLen)", debugName: debugName, nodePath: nodePath)
        }
    }

    private static func decodeZlib(
        _ compressed: Data,
        expectedBytes: Int,
        debugName: String,
        nodePath: String,
        type: Character,
        elementCount: Int
    ) throws -> Data {
        if expectedBytes <= 0 {
            throw FBXError.corrupt(message: "decodeZlib expectedBytes=\(expectedBytes)", debugName: debugName, nodePath: nodePath)
        }

        func decodeBufferCompression(_ src: Data) -> (decodedBytes: Int, out: Data) {
            var out = Data(count: expectedBytes)
            let decoded: Int = out.withUnsafeMutableBytes { dstRaw in
                src.withUnsafeBytes { srcRaw in
                    guard let dst = dstRaw.baseAddress?.assumingMemoryBound(to: UInt8.self),
                          let s = srcRaw.baseAddress?.assumingMemoryBound(to: UInt8.self)
                    else { return 0 }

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
            let enableCrossCheck = nodePath.hasSuffix("Vertices") && (type == "d" || type == "f") && elementCount == 15342
            let z15 = enableCrossCheck ? decodeBufferZlibInflateAll(compressed, windowBits: 15) : (rc: Int32(0), windowBits: Int32(15), out: Data())
            let aHash = hashSampleFNV1a64(a.out)
            let zHash: UInt64? = enableCrossCheck && z15.rc == Z_STREAM_END && z15.out.count == expectedBytes
                ? hashSampleFNV1a64(z15.out)
                : nil

            if let hook = arrayDecodeDebugHook, nodePath.hasSuffix("Vertices"), (type == "d" || type == "f") {
                let compHash = hashSampleFNV1a64(compressed)
                let prefix = hexPrefix(compressed, maxBytes: 16)

                // 1) Always emit the fast-path event (as before).
                hook(
                    ArrayDecodeDebugEvent(
                        debugName: debugName,
                        nodePath: nodePath,
                        type: type,
                        count: elementCount,
                        encoding: 1,
                        byteLen: compressed.count,
                        expectedBytes: expectedBytes,
                        compressedBytes: compressed.count,
                        compressedPrefixHex: prefix,
                        compressedHash: compHash,
                        decodedBytes: a.out.count,
                        decodedHash: aHash,
                        altDecodedBytes: nil,
                        altDecodedHash: nil,
                        altMethod: nil,
                        altZlibWindowBits: nil,
                        altZlibRC: nil,
                        method: "compression_decode_buffer(COMPRESSION_ZLIB)",
                        zlibWindowBits: nil,
                        zlibRC: nil
                    )
                )

                // 2) If enabled, emit a mismatch summary event.
                if enableCrossCheck {
                    hook(
                        ArrayDecodeDebugEvent(
                            debugName: debugName,
                            nodePath: nodePath,
                            type: type,
                            count: elementCount,
                            encoding: 1,
                            byteLen: compressed.count,
                            expectedBytes: expectedBytes,
                            compressedBytes: compressed.count,
                            compressedPrefixHex: prefix,
                            compressedHash: compHash,
                            decodedBytes: a.out.count,
                            decodedHash: aHash,
                            altDecodedBytes: (z15.rc == Z_STREAM_END ? z15.out.count : nil),
                            altDecodedHash: zHash,
                            altMethod: "zlib.inflate(windowBits=15)[crossCheck]",
                            altZlibWindowBits: 15,
                            altZlibRC: z15.rc,
                            method: (zHash != nil && zHash != aHash) ? "DECODE_MISMATCH" : "DECODE_MATCH_OR_NO_ALT",
                            zlibWindowBits: nil,
                            zlibRC: nil
                        )
                    )
                }
            }
            return a.out
        }

        // Attempt B: robust fallback using zlib inflate with different windowBits (streaming, dynamic output).
        //
        // FBX binary arrays are documented as "zlib compressed" but in the wild the payload sometimes behaves like:
        // - zlib stream (RFC1950)              -> windowBits = 15
        // - raw DEFLATE stream (RFC1951)       -> windowBits = -15
        // - gzip stream (RFC1952)              -> windowBits = 15+32
        //
        // Using libz here is more tolerant than `compression_decode_buffer` in practice.
        let prefixHex = hexPrefix(compressed, maxBytes: 16)

        let b = decodeBufferZlibInflateAll(compressed, windowBits: 15)
        if b.rc == Z_STREAM_END, b.out.count == expectedBytes {
            if let hook = arrayDecodeDebugHook,
               nodePath.hasSuffix("Vertices"),
               (type == "d" || type == "f") {
                hook(
                    ArrayDecodeDebugEvent(
                        debugName: debugName,
                        nodePath: nodePath,
                        type: type,
                        count: elementCount,
                        encoding: 1,
                        byteLen: compressed.count,
                        expectedBytes: expectedBytes,
                        compressedBytes: compressed.count,
                        compressedPrefixHex: prefixHex,
                        compressedHash: hashSampleFNV1a64(compressed),
                        decodedBytes: b.out.count,
                        decodedHash: hashSampleFNV1a64(b.out),
                        method: "zlib.inflate(windowBits=15)",
                        zlibWindowBits: 15,
                        zlibRC: b.rc
                    )
                )
            }
            return b.out
        }

        let c = decodeBufferZlibInflateAll(compressed, windowBits: -15)
        if c.rc == Z_STREAM_END, c.out.count == expectedBytes {
            if let hook = arrayDecodeDebugHook,
               nodePath.hasSuffix("Vertices"),
               (type == "d" || type == "f") {
                hook(
                    ArrayDecodeDebugEvent(
                        debugName: debugName,
                        nodePath: nodePath,
                        type: type,
                        count: elementCount,
                        encoding: 1,
                        byteLen: compressed.count,
                        expectedBytes: expectedBytes,
                        compressedBytes: compressed.count,
                        compressedPrefixHex: prefixHex,
                        compressedHash: hashSampleFNV1a64(compressed),
                        decodedBytes: c.out.count,
                        decodedHash: hashSampleFNV1a64(c.out),
                        method: "zlib.inflate(windowBits=-15)",
                        zlibWindowBits: -15,
                        zlibRC: c.rc
                    )
                )
            }
            return c.out
        }

        let d = decodeBufferZlibInflateAll(compressed, windowBits: 15 + 32)
        if d.rc == Z_STREAM_END, d.out.count == expectedBytes {
            if let hook = arrayDecodeDebugHook,
               nodePath.hasSuffix("Vertices"),
               (type == "d" || type == "f") {
                hook(
                    ArrayDecodeDebugEvent(
                        debugName: debugName,
                        nodePath: nodePath,
                        type: type,
                        count: elementCount,
                        encoding: 1,
                        byteLen: compressed.count,
                        expectedBytes: expectedBytes,
                        compressedBytes: compressed.count,
                        compressedPrefixHex: prefixHex,
                        compressedHash: hashSampleFNV1a64(compressed),
                        decodedBytes: d.out.count,
                        decodedHash: hashSampleFNV1a64(d.out),
                        method: "zlib.inflate(windowBits=47)",
                        zlibWindowBits: 47,
                        zlibRC: d.rc
                    )
                )
            }
            return d.out
        }

        // As a last attempt, if this looks like a zlib stream, try stripping zlib header+adler and inflate as raw.
        if looksLikeZlibHeader(compressed), compressed.count > 6 {
            let raw = compressed.subdata(in: 2..<(compressed.count - 4))
            let e = decodeBufferZlibInflateAll(raw, windowBits: -15)
            if e.rc == Z_STREAM_END, e.out.count == expectedBytes {
                if let hook = arrayDecodeDebugHook,
                   nodePath.hasSuffix("Vertices"),
                   (type == "d" || type == "f") {
                    hook(
                        ArrayDecodeDebugEvent(
                            debugName: debugName,
                            nodePath: nodePath,
                            type: type,
                            count: elementCount,
                            encoding: 1,
                            byteLen: compressed.count,
                            expectedBytes: expectedBytes,
                            compressedBytes: compressed.count,
                            compressedPrefixHex: prefixHex,
                            compressedHash: hashSampleFNV1a64(compressed),
                            decodedBytes: e.out.count,
                            decodedHash: hashSampleFNV1a64(e.out),
                            method: "zlib.stripHeaderThenInflateRaw(windowBits=-15)",
                            zlibWindowBits: -15,
                            zlibRC: e.rc
                        )
                    )
                }
                return e.out
            }

            // Prefer error details from the stripped attempt if it made progress.
            if e.out.count > 0 || e.rc != Z_OK {
                throw FBXError.compressedArrayDecodeFailed(
                    debugName: debugName,
                    nodePath: nodePath,
                    type: type,
                    compressedBytes: compressed.count,
                    elementCount: elementCount,
                    expectedBytes: expectedBytes,
                    decodedBytes: e.out.count,
                    zlibRC: e.rc,
                    windowBits: -15,
                    prefixHex: prefixHex
                )
            }
        }

        // Prefer the attempt with the largest decoded output (if any), otherwise prefer a non-OK rc.
        let attempts = [b, c, d]
        let best = attempts.max { (lhs, rhs) -> Bool in
            if lhs.out.count != rhs.out.count { return lhs.out.count < rhs.out.count }
            return lhs.rc == Z_STREAM_END ? false : (lhs.rc == Z_OK && rhs.rc != Z_OK)
        } ?? b

        throw FBXError.compressedArrayDecodeFailed(
            debugName: debugName,
            nodePath: nodePath,
            type: type,
            compressedBytes: compressed.count,
            elementCount: elementCount,
            expectedBytes: expectedBytes,
            decodedBytes: best.out.count,
            zlibRC: best.rc,
            windowBits: best.windowBits,
            prefixHex: prefixHex
        )
    }

    private static func decodeBufferZlibInflateAll(_ src: Data, windowBits: Int32) -> (rc: Int32, windowBits: Int32, out: Data) {
        var stream = z_stream()
        stream.zalloc = nil
        stream.zfree = nil
        stream.opaque = nil

        let initRc = inflateInit2_(&stream, windowBits, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size))
        if initRc != Z_OK {
            return (initRc, windowBits, Data())
        }
        defer { inflateEnd(&stream) }

        var out = Data()
        out.reserveCapacity(min(max(1024, src.count * 2), 8 * 1024 * 1024))

        let chunkSize = 64 * 1024

        let rcFinal: Int32 = src.withUnsafeBytes { srcRaw in
            guard let srcBase = srcRaw.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return Z_DATA_ERROR }
            stream.next_in = UnsafeMutablePointer<UInt8>(mutating: srcBase)
            stream.avail_in = uInt(src.count)

            while true {
                let baseOutCount = out.count
                out.count += chunkSize
                let rc: Int32 = out.withUnsafeMutableBytes { dstRaw in
                    guard let dstBase = dstRaw.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return Z_MEM_ERROR }
                    stream.next_out = dstBase.advanced(by: baseOutCount)
                    stream.avail_out = uInt(chunkSize)
                    return inflate(&stream, Z_NO_FLUSH)
                }

                // Shrink by unused.
                let wrote = chunkSize - Int(stream.avail_out)
                out.count = baseOutCount + max(0, wrote)

                if rc == Z_STREAM_END {
                    return rc
                }
                if rc != Z_OK {
                    return rc
                }
                // Need more output if avail_out == 0, or continue while input remains.
                if stream.avail_in == 0 && stream.avail_out > 0 {
                    // No more input and not ended -> likely truncated stream.
                    return Z_DATA_ERROR
                }
            }
        }

        return (rcFinal, windowBits, out)
    }

    private static func readArrayInt32(_ r: inout Reader, debugName: String, nodePath: String) throws -> [Int32] {
        let (count, payload) = try readArrayPayload(&r, debugName: debugName, nodePath: nodePath, type: "i")
        let stride = MemoryLayout<Int32>.stride
        if count < 0 || count * stride != payload.count {
            throw FBXError.corrupt(message: "int32 array size mismatch (count=\(count) bytes=\(payload.count))", debugName: debugName, nodePath: nodePath)
        }
        var out: [Int32] = []
        out.reserveCapacity(count)
        for idx in 0..<count {
            let base = idx * stride
            let u = u32LE(payload, base)
            out.append(Int32(bitPattern: u))
        }
        return out
    }

    private static func readArrayInt64(_ r: inout Reader, debugName: String, nodePath: String) throws -> [Int64] {
        let (count, payload) = try readArrayPayload(&r, debugName: debugName, nodePath: nodePath, type: "l")
        let stride = MemoryLayout<Int64>.stride
        if count < 0 || count * stride != payload.count {
            throw FBXError.corrupt(message: "int64 array size mismatch (count=\(count) bytes=\(payload.count))", debugName: debugName, nodePath: nodePath)
        }
        var out: [Int64] = []
        out.reserveCapacity(count)
        for idx in 0..<count {
            let base = idx * stride
            let u = u64LE(payload, base)
            out.append(Int64(bitPattern: u))
        }
        return out
    }

    private static func readArrayFloat(_ r: inout Reader, debugName: String, nodePath: String) throws -> [Float] {
        let (count, payload) = try readArrayPayload(&r, debugName: debugName, nodePath: nodePath, type: "f")
        let stride = MemoryLayout<UInt32>.stride
        if count < 0 || count * stride != payload.count {
            throw FBXError.corrupt(message: "float array size mismatch (count=\(count) bytes=\(payload.count))", debugName: debugName, nodePath: nodePath)
        }
        var out: [Float] = []
        out.reserveCapacity(count)
        for idx in 0..<count {
            let base = idx * stride
            let u = u32LE(payload, base)
            out.append(Float(bitPattern: u))
        }
        return out
    }

    private static func readArrayDouble(_ r: inout Reader, debugName: String, nodePath: String) throws -> [Double] {
        let (count, payload) = try readArrayPayload(&r, debugName: debugName, nodePath: nodePath, type: "d")
        let stride = MemoryLayout<UInt64>.stride
        if count < 0 || count * stride != payload.count {
            throw FBXError.corrupt(message: "double array size mismatch (count=\(count) bytes=\(payload.count))", debugName: debugName, nodePath: nodePath)
        }
        var out: [Double] = []
        out.reserveCapacity(count)
        for idx in 0..<count {
            let base = idx * stride
            let u = u64LE(payload, base)
            out.append(Double(bitPattern: u))
        }
        return out
    }

    private static func readArrayBool(_ r: inout Reader, debugName: String, nodePath: String) throws -> [Bool] {
        let (count, payload) = try readArrayPayload(&r, debugName: debugName, nodePath: nodePath, type: "b")
        if count < 0 || count != payload.count {
            throw FBXError.corrupt(message: "bool array size mismatch (count=\(count) bytes=\(payload.count))", debugName: debugName, nodePath: nodePath)
        }
        return payload.map { $0 != 0 }
    }
}

// MARK: - Binary reader

private struct Reader {
    let data: Data
    var i: Int = 0
    let debugName: String

    mutating func require(_ n: Int) throws {
        if i + n > data.count {
            throw FBXBinaryParser.FBXError.tooSmall(debugName: debugName)
        }
    }

    mutating func skip(bytes: Int) throws {
        try require(bytes)
        i += bytes
    }

    mutating func readU8() throws -> UInt8 {
        try require(1)
        let v = data[i]
        i += 1
        return v
    }

    mutating func readU32LE() throws -> UInt32 {
        try require(4)
        let v = u32LE(data, i)
        i += 4
        return v
    }

    mutating func readI16LE() throws -> Int16 {
        try require(2)
        let b0 = UInt16(data[i])
        let b1 = UInt16(data[i + 1]) << 8
        i += 2
        return Int16(bitPattern: b0 | b1)
    }

    mutating func readI32LE() throws -> Int32 {
        let u = try readU32LE()
        return Int32(bitPattern: u)
    }

    mutating func readI64LE() throws -> Int64 {
        try require(8)
        let u = u64LE(data, i)
        i += 8
        return Int64(bitPattern: u)
    }

    mutating func readF32LE() throws -> Float {
        let bits = try readU32LE()
        return Float(bitPattern: bits)
    }

    mutating func readF64LE() throws -> Double {
        try require(8)
        let u = u64LE(data, i)
        i += 8
        return Double(bitPattern: u)
    }

    mutating func readData(count: Int) throws -> Data {
        if count < 0 {
            throw FBXBinaryParser.FBXError.corrupt(message: "negative blob length", debugName: debugName, nodePath: nil)
        }
        try require(count)
        let sub = data.subdata(in: i..<(i + count))
        i += count
        return sub
    }

    mutating func readString(count: Int) throws -> String {
        let d = try readData(count: count)
        guard let s = String(data: d, encoding: .utf8) else {
            throw FBXBinaryParser.FBXError.corrupt(message: "invalid UTF-8 string length=\(count)", debugName: debugName, nodePath: nil)
        }
        return s
    }
}

// MARK: - Little-endian byte loads (alignment-safe)

private func u32LE(_ data: Data, _ offset: Int) -> UInt32 {
    let b0 = UInt32(data[offset])
    let b1 = UInt32(data[offset + 1]) << 8
    let b2 = UInt32(data[offset + 2]) << 16
    let b3 = UInt32(data[offset + 3]) << 24
    return b0 | b1 | b2 | b3
}

private func u64LE(_ data: Data, _ offset: Int) -> UInt64 {
    let b0 = UInt64(data[offset])
    let b1 = UInt64(data[offset + 1]) << 8
    let b2 = UInt64(data[offset + 2]) << 16
    let b3 = UInt64(data[offset + 3]) << 24
    let b4 = UInt64(data[offset + 4]) << 32
    let b5 = UInt64(data[offset + 5]) << 40
    let b6 = UInt64(data[offset + 6]) << 48
    let b7 = UInt64(data[offset + 7]) << 56
    return b0 | b1 | b2 | b3 | b4 | b5 | b6 | b7
}

private func looksLikeZlibHeader(_ data: Data) -> Bool {
    if data.count < 2 { return false }
    let cmf = Int(data[0])
    let flg = Int(data[1])
    // Common zlib CMF for deflate is 0x78. Still validate checksum rule.
    let header = (cmf << 8) | flg
    return (header % 31) == 0
}

private func hexPrefix(_ data: Data, maxBytes: Int) -> String {
    let n = min(max(0, maxBytes), data.count)
    if n == 0 { return "" }
    let bytes = data.prefix(n)
    var s = ""
    s.reserveCapacity(n * 2)
    for b in bytes {
        s += String(format: "%02x", b)
    }
    return s
}

private func hashSampleFNV1a64(_ data: Data, maxBytes: Int = 256 * 1024) -> UInt64 {
    if data.isEmpty { return 1469598103934665603 }
    let n = data.count
    let take = min(maxBytes, n)
    let stride = max(1, n / take)
    var h: UInt64 = 1469598103934665603
    data.withUnsafeBytes { raw in
        guard let base = raw.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return }
        var i = 0
        while i < n {
            h ^= UInt64(base[i])
            h &*= 1099511628211
            i += stride
        }
    }
    return h
}

private enum ASCII {
    // Scalar property type tags (FBX Binary)
    static let Y: UInt8 = 0x59 // 'Y'
    static let I: UInt8 = 0x49 // 'I'
    static let L: UInt8 = 0x4C // 'L'
    static let F: UInt8 = 0x46 // 'F'
    static let D: UInt8 = 0x44 // 'D'
    static let C: UInt8 = 0x43 // 'C'
    static let S: UInt8 = 0x53 // 'S'
    static let R: UInt8 = 0x52 // 'R'

    // Array property type tags
    static let f: UInt8 = 0x66 // 'f'
    static let d: UInt8 = 0x64 // 'd'
    static let i: UInt8 = 0x69 // 'i'
    static let l: UInt8 = 0x6C // 'l'
    static let b: UInt8 = 0x62 // 'b'
}

