import Foundation

enum PoseStoreError: Error, Equatable, CustomStringConvertible {
    case invalidName
    case io(String)
    case encodeFailed
    case decodeFailed
    case notFound
    case incompatibleSkeleton(String)

    var description: String {
        switch self {
        case .invalidName: return "invalidName"
        case .io(let s): return "io(\(s))"
        case .encodeFailed: return "encodeFailed"
        case .decodeFailed: return "decodeFailed"
        case .notFound: return "notFound"
        case .incompatibleSkeleton(let s): return "incompatibleSkeleton(\(s))"
        }
    }
}

struct PoseSummary: Equatable {
    var id: String
    var name: String
    var createdAtUnixSec: Double
    var skeletonResourceName: String
    var jointCount: Int

    var titleForMenu: String {
        let n = name.isEmpty ? "(unnamed)" : name
        return "\(n) [\(jointCount)]"
    }
}

protocol PoseStore {
    func save(_ pose: PoseAsset) -> Result<URL, PoseStoreError>
    func load(id: String) -> Result<PoseAsset, PoseStoreError>
    func delete(id: String) -> Result<Void, PoseStoreError>
    func list(skeletonResourceName: String?) -> Result<[PoseSummary], PoseStoreError>
}

