import Foundation

/// Debug helpers for inspecting parsed FBX DOM.
enum FBXDump {
    /// Print a concise summary for Phase 0 validation.
    static func printSummary(_ doc: FBXDocument) {
#if DEBUG
        let objects = doc.findFirst(path: ["Objects"])
        let conns = doc.findFirst(path: ["Connections"])

        if objects == nil || conns == nil {
            print("[FBXDump] \(doc.debugName) version=\(doc.version) objects=\(objects != nil) connections=\(conns != nil)")
            return
        }

        var counts: [String: Int] = [:]
        for n in objects?.children ?? [] {
            counts[n.name, default: 0] += 1
        }

        let interesting = [
            "Geometry", "Model", "Deformer", "Pose",
            "Material", "Texture", "Video",
            "AnimationStack", "AnimationLayer", "AnimationCurveNode", "AnimationCurve"
        ]

        var parts: [String] = []
        for k in interesting {
            if let v = counts[k] {
                parts.append("\(k)=\(v)")
            }
        }

        let connCount = conns?.children.count ?? 0
        let preview = parts.isEmpty ? "" : (" " + parts.joined(separator: " "))
        print("[FBXDump] \(doc.debugName) version=\(doc.version) connections=\(connCount)\(preview)")
#else
        _ = doc
#endif
    }
}

