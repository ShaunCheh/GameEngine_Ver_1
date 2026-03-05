import Foundation

enum FBXBinaryParser {
    enum FBXError: Error, CustomStringConvertible {
        case tooSmall(debugName: String)
        case badMagic(debugName: String)
        case unsupportedVersion(version: Int, debugName: String)
        case corrupt(message: String, debugName: String, nodePath: String?)
        case compressedArrayNotSupported(debugName: String, nodePath: String, type: Character, encoding: Int, compressedBytes: Int, elementCount: Int)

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
            case .compressedArrayNotSupported(let n, let path, let type, let encoding, let bytes, let count):
                return "FBX compressed array unsupported: type=\(type) encoding=\(encoding) bytes=\(bytes) count=\(count) file=\(n) nodePath=\(path)"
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

