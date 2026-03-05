import Foundation

/// Parsed FBX document (Binary FBX Phase 0).
///
/// Notes:
/// - This is a DOM-like tree of FBX NodeRecords.
/// - Higher-level semantic extraction (mesh/skeleton/skin/anim) builds on this.
struct FBXDocument: Equatable {
    var version: Int
    var nodes: [FBXNode]
    /// For diagnostics/logging only.
    var debugName: String
}

/// A single FBX NodeRecord.
struct FBXNode: Equatable {
    var name: String
    var properties: [FBXProperty]
    var children: [FBXNode]
}

/// FBX NodeRecord property.
///
/// Phase 0 focuses on faithful decoding; semantic meaning is handled by extractors later.
enum FBXProperty: Equatable {
    // Scalars
    case int16(Int16)       // 'Y'
    case int32(Int32)       // 'I'
    case int64(Int64)       // 'L'
    case float(Float)       // 'F'
    case double(Double)     // 'D'
    case bool(Bool)         // 'C'
    case string(String)     // 'S' (UTF-8)
    case raw(Data)          // 'R'

    // Arrays
    case arrayInt32([Int32])    // 'i'
    case arrayInt64([Int64])    // 'l'
    case arrayFloat([Float])    // 'f'
    case arrayDouble([Double])  // 'd'
    case arrayBool([Bool])      // 'b' (stored as bytes 0/1)
}

extension FBXNode {
    func children(named name: String) -> [FBXNode] {
        children.filter { $0.name == name }
    }

    func firstChild(named name: String) -> FBXNode? {
        children.first { $0.name == name }
    }
}

extension FBXDocument {
    /// Finds the first node by a simple name path from the document root.
    ///
    /// Example: `findFirst(path: ["Objects", "Geometry"])`
    func findFirst(path: [String]) -> FBXNode? {
        guard !path.isEmpty else { return nil }
        var level = nodes
        var node: FBXNode? = nil
        for name in path {
            node = level.first(where: { $0.name == name })
            guard let node else { return nil }
            level = node.children
        }
        return node
    }
}

