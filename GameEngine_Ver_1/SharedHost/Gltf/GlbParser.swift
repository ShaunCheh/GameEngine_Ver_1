import Foundation

/// Minimal GLB (glTF binary) parser.
/// Supports glTF 2.0: extracts the JSON chunk and optional BIN chunk.
enum GlbParser {
    struct Glb {
        let json: Data
        let bin: Data?
    }

    enum Error: Swift.Error, CustomStringConvertible {
        case invalidHeader
        case unsupportedVersion(UInt32)
        case invalidLength
        case invalidChunk
        case missingJSONChunk

        var description: String {
            switch self {
            case .invalidHeader: return "Invalid GLB header"
            case .unsupportedVersion(let v): return "Unsupported GLB version \(v)"
            case .invalidLength: return "Invalid GLB length"
            case .invalidChunk: return "Invalid GLB chunk"
            case .missingJSONChunk: return "Missing JSON chunk"
            }
        }
    }

    static func parse(_ data: Data) throws -> Glb {
        // GLB header is 12 bytes:
        // - magic: 0x46546C67 ("glTF")
        // - version: 2
        // - length: total file length
        guard data.count >= 12 else { throw Error.invalidHeader }

        let magic = readU32LE(data, 0)
        // "glTF" little-endian
        guard magic == 0x46546C67 else { throw Error.invalidHeader }

        let version = readU32LE(data, 4)
        guard version == 2 else { throw Error.unsupportedVersion(version) }

        let length = Int(readU32LE(data, 8))
        guard length == data.count else { throw Error.invalidLength }

        var offset = 12
        var jsonChunk: Data?
        var binChunk: Data?

        while offset + 8 <= data.count {
            let chunkLength = Int(readU32LE(data, offset))
            let chunkType = readU32LE(data, offset + 4)
            offset += 8

            guard offset + chunkLength <= data.count else { throw Error.invalidChunk }
            let chunkData = data.subdata(in: offset..<(offset + chunkLength))
            offset += chunkLength

            // Chunk types:
            // - JSON: 0x4E4F534A ("JSON")
            // - BIN:  0x004E4942 ("BIN\0")
            if chunkType == 0x4E4F534A {
                jsonChunk = chunkData
            } else if chunkType == 0x004E4942 {
                binChunk = chunkData
            } else {
                // Unknown chunk type: ignore.
            }
        }

        guard let jsonChunk else { throw Error.missingJSONChunk }
        return Glb(json: jsonChunk, bin: binChunk)
    }

    // MARK: - Little-endian reads

    @inline(__always)
    private static func readU32LE(_ data: Data, _ offset: Int) -> UInt32 {
        let b0 = UInt32(data[offset + 0])
        let b1 = UInt32(data[offset + 1]) << 8
        let b2 = UInt32(data[offset + 2]) << 16
        let b3 = UInt32(data[offset + 3]) << 24
        return b0 | b1 | b2 | b3
    }
}

