import Foundation
import simd

struct Quat4f: Codable, Equatable {
    var x: Float
    var y: Float
    var z: Float
    var w: Float

    init(x: Float, y: Float, z: Float, w: Float) {
        self.x = x
        self.y = y
        self.z = z
        self.w = w
    }

    init(_ q: simd_quatf) {
        self.x = q.imag.x
        self.y = q.imag.y
        self.z = q.imag.z
        self.w = q.real
    }

    var simdQuat: simd_quatf {
        simd_normalize(simd_quatf(ix: x, iy: y, iz: z, r: w))
    }
}

struct PoseAsset: Codable, Equatable {
    static let currentVersion: Int = 1

    var version: Int
    var id: String
    var name: String
    var createdAtUnixSec: Double

    /// Skeleton identity: resourceName in bundle/asset manager (e.g. "fbx-nier").
    var skeletonResourceName: String
    var jointCount: Int
    /// Parent indices in joint-space; -1 for roots.
    var jointParents: [Int]
    /// Joint node indices in glTF node array (`skins[0].joints`).
    var jointNodes: [Int]

    /// Per-joint extra local rotations to be multiplied onto bind-local TRS.
    var extraLocalRot: [Quat4f]

    init(
        id: String = UUID().uuidString,
        name: String,
        createdAtUnixSec: Double = Date().timeIntervalSince1970,
        skeletonResourceName: String,
        jointParents: [Int],
        jointNodes: [Int],
        extraLocalRot: [Quat4f]
    ) {
        self.version = Self.currentVersion
        self.id = id
        self.name = name
        self.createdAtUnixSec = createdAtUnixSec
        self.skeletonResourceName = skeletonResourceName
        self.jointParents = jointParents
        self.jointNodes = jointNodes
        self.jointCount = jointParents.count
        self.extraLocalRot = extraLocalRot
    }
}

