import Foundation

/// Debug helpers for inspecting parsed FBX DOM.
enum FBXDump {
    /// Print a concise summary for Phase 0 validation.
    static func printSummary(_ doc: FBXDocument) {
#if DEBUG
        for line in makeSummaryLines(doc) {
            print(line)
        }
#else
        _ = doc
#endif
    }

    /// Build summary lines for Phase 0 validation (suitable for both console and UI log panels).
    static func makeSummaryLines(_ doc: FBXDocument) -> [String] {
        let objects = doc.findFirst(path: ["Objects"])
        let conns = doc.findFirst(path: ["Connections"])

        if objects == nil || conns == nil {
            return ["[FBXDump] \(doc.debugName) version=\(doc.version) objects=\(objects != nil) connections=\(conns != nil)"]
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
        return ["[FBXDump] \(doc.debugName) version=\(doc.version) connections=\(connCount)\(preview)"]
    }
}

