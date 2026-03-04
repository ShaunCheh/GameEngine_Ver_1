import Foundation

final class AppSupportPoseStore: PoseStore {
    private let fm = FileManager.default
    private let rootDirName: String
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    init(rootDirName: String = "poses") {
        self.rootDirName = rootDirName
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        self.encoder = enc
        self.decoder = JSONDecoder()
    }

    private func appSupportDir() -> Result<URL, PoseStoreError> {
        do {
            let base = try fm.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            let dir = base.appendingPathComponent("GameEngine_Ver_1", isDirectory: true)
                .appendingPathComponent(rootDirName, isDirectory: true)
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            return .success(dir)
        } catch {
            return .failure(.io("appSupportDir: \(error)"))
        }
    }

    private func sanitize(_ s: String) -> String {
        if s.isEmpty { return "pose" }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        let out = s.unicodeScalars.map { allowed.contains($0) ? Character($0) : "_" }
        let collapsed = String(out).replacingOccurrences(of: "__", with: "_")
        return collapsed.isEmpty ? "pose" : collapsed
    }

    private func fileURL(for pose: PoseAsset, dir: URL) -> URL {
        let ts = Int(max(0, pose.createdAtUnixSec))
        let name = sanitize(pose.name)
        let res = sanitize(pose.skeletonResourceName)
        let id = sanitize(pose.id)
        let fn = "\(ts)_\(res)_\(name)_\(id).pose.json"
        return dir.appendingPathComponent(fn, isDirectory: false)
    }

    private func readAllPoses(dir: URL) -> Result<[(url: URL, pose: PoseAsset)], PoseStoreError> {
        do {
            let urls = try fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
                .filter { $0.pathExtension.lowercased() == "json" && $0.lastPathComponent.hasSuffix(".pose.json") }
            var out: [(URL, PoseAsset)] = []
            out.reserveCapacity(urls.count)
            for u in urls {
                do {
                    let data = try Data(contentsOf: u)
                    let pose = try decoder.decode(PoseAsset.self, from: data)
                    out.append((u, pose))
                } catch {
                    // Skip unreadable files but keep going.
#if DEBUG
                    print("[PoseStore] skip unreadable file=\(u.lastPathComponent) err=\(error)")
#endif
                }
            }
            return .success(out)
        } catch {
            return .failure(.io("listDir: \(error)"))
        }
    }

    func save(_ pose: PoseAsset) -> Result<URL, PoseStoreError> {
        guard !pose.id.isEmpty else { return .failure(.invalidName) }
        guard pose.version == PoseAsset.currentVersion else { return .failure(.encodeFailed) }
        guard pose.jointCount > 0,
              pose.jointParents.count == pose.jointCount,
              pose.extraLocalRot.count == pose.jointCount
        else { return .failure(.encodeFailed) }

        switch appSupportDir() {
        case .failure(let e):
            return .failure(e)
        case .success(let dir):
            do {
                let data = try encoder.encode(pose)
                let url = fileURL(for: pose, dir: dir)
                try data.write(to: url, options: [.atomic])
#if DEBUG
                print("[PoseStore] save ok id=\(pose.id) name=\(pose.name) url=\(url.path)")
#endif
                return .success(url)
            } catch {
                return .failure(.io("save: \(error)"))
            }
        }
    }

    func load(id: String) -> Result<PoseAsset, PoseStoreError> {
        switch appSupportDir() {
        case .failure(let e):
            return .failure(e)
        case .success(let dir):
            switch readAllPoses(dir: dir) {
            case .failure(let e):
                return .failure(e)
            case .success(let pairs):
                if let found = pairs.first(where: { $0.pose.id == id }) {
                    return .success(found.pose)
                }
                return .failure(.notFound)
            }
        }
    }

    func delete(id: String) -> Result<Void, PoseStoreError> {
        switch appSupportDir() {
        case .failure(let e):
            return .failure(e)
        case .success(let dir):
            switch readAllPoses(dir: dir) {
            case .failure(let e):
                return .failure(e)
            case .success(let pairs):
                guard let found = pairs.first(where: { $0.pose.id == id }) else {
                    return .failure(.notFound)
                }
                do {
                    try fm.removeItem(at: found.url)
#if DEBUG
                    print("[PoseStore] delete ok id=\(id) file=\(found.url.lastPathComponent)")
#endif
                    return .success(())
                } catch {
                    return .failure(.io("delete: \(error)"))
                }
            }
        }
    }

    func list(skeletonResourceName: String?) -> Result<[PoseSummary], PoseStoreError> {
        switch appSupportDir() {
        case .failure(let e):
            return .failure(e)
        case .success(let dir):
            switch readAllPoses(dir: dir) {
            case .failure(let e):
                return .failure(e)
            case .success(let pairs):
                var out: [PoseSummary] = []
                out.reserveCapacity(pairs.count)
                for (_, p) in pairs {
                    if let s = skeletonResourceName, p.skeletonResourceName != s { continue }
                    out.append(PoseSummary(
                        id: p.id,
                        name: p.name,
                        createdAtUnixSec: p.createdAtUnixSec,
                        skeletonResourceName: p.skeletonResourceName,
                        jointCount: p.jointCount
                    ))
                }
                out.sort { $0.createdAtUnixSec > $1.createdAtUnixSec }
                return .success(out)
            }
        }
    }
}

