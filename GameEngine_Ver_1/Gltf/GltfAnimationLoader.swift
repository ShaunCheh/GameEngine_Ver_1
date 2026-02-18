import Foundation
import simd

/// Minimal glTF animation loader for `.glb` (Scheme A: sample clips on CPU).
///
/// Scope:
/// - Reads `animations[]` (samplers + channels) for node TRS:
///   - translation (VEC3/FLOAT)
///   - rotation (VEC4/FLOAT, quaternion x,y,z,w)
///   - scale (VEC3/FLOAT)
/// - Supports `LINEAR` and `STEP` interpolation.
/// - `CUBICSPLINE` is not supported in this minimal version (falls back to LINEAR in DEBUG with a warning).
enum GltfAnimationLoader {
    struct AnimationInfo: Equatable {
        var index: Int
        var name: String
        var durationSec: Float
        var channelCount: Int
    }

    struct TRS: Equatable {
        var t: SIMD3<Float>?
        var r: simd_quatf?
        var s: SIMD3<Float>?
    }

    static func listAnimations(resourceName: String) -> [AnimationInfo] {
        let clips = loadOrCacheAnimations(resourceName: resourceName)
        return clips.enumerated().map { (i, c) in
            AnimationInfo(index: i, name: c.name, durationSec: c.durationSec, channelCount: c.channels.count)
        }
    }

    static func findFirstClipIndex(resourceName: String, nameContains needleLowercased: String) -> Int? {
        let clips = loadOrCacheAnimations(resourceName: resourceName)
        for (i, c) in clips.enumerated() {
            if c.name.lowercased().contains(needleLowercased) {
                return i
            }
        }
        return nil
    }

    /// Sample clip pose at time `tSec` (loops automatically).
    ///
    /// - Returns: mapping from nodeIndex -> TRS overrides (only for nodes targeted by channels).
    static func sampleTRSByNode(resourceName: String, clipIndex: Int, tSec: Float) -> [Int: TRS] {
        let clips = loadOrCacheAnimations(resourceName: resourceName)
        guard clipIndex >= 0, clipIndex < clips.count else { return [:] }
        let clip = clips[clipIndex]
        if clip.channels.isEmpty { return [:] }

        let tLoop: Float = {
            let d = max(0, clip.durationSec)
            if d <= 1e-8 { return 0 }
            var tt = tSec.truncatingRemainder(dividingBy: d)
            if tt < 0 { tt += d }
            return tt
        }()

        var out: [Int: TRS] = [:]
        out.reserveCapacity(clip.channels.count)
        for ch in clip.channels {
            let node = ch.nodeIndex
            var v = out[node] ?? TRS()
            switch ch.path {
            case .translation:
                v.t = ch.sampleVec3(tLoop)
            case .scale:
                v.s = ch.sampleVec3(tLoop)
            case .rotation:
                v.r = ch.sampleQuat(tLoop)
            }
            out[node] = v
        }
        return out
    }

    // MARK: - Internal representation + cache

    private enum Path {
        case translation
        case rotation
        case scale
    }

    private enum Interp {
        case linear
        case step
    }

    private struct ChannelCurve {
        var nodeIndex: Int
        var path: Path
        var interp: Interp
        var times: [Float]
        var valuesVec3: [SIMD3<Float>]? // translation/scale
        var valuesQuat: [simd_quatf]?   // rotation

        func sampleVec3(_ t: Float) -> SIMD3<Float> {
            guard let vals = valuesVec3, vals.count == times.count, !times.isEmpty else { return .zero }
            return sampleKeyframes(times: times, values: vals, t: t, interp: interp)
        }

        func sampleQuat(_ t: Float) -> simd_quatf {
            guard let vals = valuesQuat, vals.count == times.count, !times.isEmpty else {
                return simd_quatf(angle: 0, axis: SIMD3<Float>(0, 0, 1))
            }
            return sampleKeyframesQuat(times: times, values: vals, t: t, interp: interp)
        }
    }

    private struct Clip {
        var name: String
        var durationSec: Float
        var channels: [ChannelCurve]
    }

    private static var cache: [String: [Clip]] = [:]

    private static func loadOrCacheAnimations(resourceName: String) -> [Clip] {
        if let cached = cache[resourceName] { return cached }

        let url = Bundle.main.url(forResource: resourceName, withExtension: "glb")
            ?? Bundle.main.url(forResource: resourceName, withExtension: "glb", subdirectory: "GameEngine_Ver_1")
        guard let url else {
#if DEBUG
            print("[GltfAnimationLoader] GLB resource not found: \(resourceName).glb")
#endif
            cache[resourceName] = []
            return []
        }

        do {
            let data = try Data(contentsOf: url)
            let glb = try GlbParser.parse(data)
            guard let bin = glb.bin else {
                cache[resourceName] = []
                return []
            }
            let root = try JSONDecoder().decode(GltfRoot.self, from: glb.json)
            guard let animations = root.animations, !animations.isEmpty else {
                cache[resourceName] = []
                return []
            }
            guard let accessors = root.accessors, !accessors.isEmpty else { cache[resourceName] = []; return [] }
            guard let bufferViews = root.bufferViews, !bufferViews.isEmpty else { cache[resourceName] = []; return [] }

            var clips: [Clip] = []
            clips.reserveCapacity(animations.count)

            for a in animations {
                let samplers = a.samplers ?? []
                let channels = a.channels ?? []
                var outChannels: [ChannelCurve] = []
                outChannels.reserveCapacity(channels.count)
                var duration: Float = 0

                for ch in channels {
                    guard let samplerIndex = ch.sampler, samplerIndex >= 0, samplerIndex < samplers.count else { continue }
                    guard let target = ch.target else { continue }
                    guard let nodeIndex = target.node else { continue }
                    guard let pathStr = target.path else { continue }

                    let path: Path
                    switch pathStr {
                    case "translation": path = .translation
                    case "rotation": path = .rotation
                    case "scale": path = .scale
                    default: continue
                    }

                    let samp = samplers[samplerIndex]
                    guard let inputAcc = samp.input, let outputAcc = samp.output else { continue }

                    guard let times = readScalarFloatAccessor(inputAcc, accessors: accessors, bufferViews: bufferViews, bin: bin) else { continue }
                    if let last = times.last { duration = max(duration, last) }

                    let interp: Interp = {
                        switch (samp.interpolation ?? "LINEAR").uppercased() {
                        case "STEP": return .step
                        case "CUBICSPLINE":
#if DEBUG
                            let animName = a.name ?? "(unnamed)"
                            print("[GltfAnimationLoader] WARN: CUBICSPLINE not supported; falling back to LINEAR (resource=\(resourceName) anim=\(animName) node=\(nodeIndex) path=\(pathStr))")
#endif
                            return .linear
                        default:
                            return .linear
                        }
                    }()

                    switch path {
                    case .translation, .scale:
                        guard let vals = readVec3FloatAccessor(outputAcc, accessors: accessors, bufferViews: bufferViews, bin: bin),
                              vals.count == times.count else { continue }
                        outChannels.append(ChannelCurve(nodeIndex: nodeIndex,
                                                       path: path,
                                                       interp: interp,
                                                       times: times,
                                                       valuesVec3: vals,
                                                       valuesQuat: nil))
                    case .rotation:
                        guard let vals = readVec4FloatAccessor(outputAcc, accessors: accessors, bufferViews: bufferViews, bin: bin),
                              vals.count == times.count else { continue }
                        let qs = vals.map { simd_normalize(simd_quatf(ix: $0.x, iy: $0.y, iz: $0.z, r: $0.w)) }
                        outChannels.append(ChannelCurve(nodeIndex: nodeIndex,
                                                       path: .rotation,
                                                       interp: interp,
                                                       times: times,
                                                       valuesVec3: nil,
                                                       valuesQuat: qs))
                    }
                }

                let clipName = a.name ?? ""
                clips.append(Clip(name: clipName, durationSec: duration, channels: outChannels))
            }

            cache[resourceName] = clips
            return clips
        } catch {
#if DEBUG
            print("[GltfAnimationLoader] Failed to load animations from \(resourceName).glb: \(error)")
#endif
            cache[resourceName] = []
            return []
        }
    }

    // MARK: - Sampling helpers

    private static func sampleKeyframes<T>(
        times: [Float],
        values: [T],
        t: Float,
        interp: Interp
    ) -> T where T: SIMD {
        // Unused: we provide typed overloads below.
        return values[0]
    }

    private static func sampleKeyframes(times: [Float], values: [SIMD3<Float>], t: Float, interp: Interp) -> SIMD3<Float> {
        if times.count == 1 { return values[0] }
        // Find segment via linear scan (good enough for minimal version; can optimize later).
        var i1 = 0
        while i1 < times.count && times[i1] < t { i1 += 1 }
        if i1 <= 0 { return values[0] }
        if i1 >= times.count { return values[times.count - 1] }
        let i0 = i1 - 1
        if interp == .step { return values[i0] }
        let t0 = times[i0], t1 = times[i1]
        let a = (t1 > t0) ? ((t - t0) / (t1 - t0)) : 0
        return simd_mix(values[i0], values[i1], SIMD3<Float>(repeating: a))
    }

    private static func sampleKeyframesQuat(times: [Float], values: [simd_quatf], t: Float, interp: Interp) -> simd_quatf {
        if times.count == 1 { return values[0] }
        var i1 = 0
        while i1 < times.count && times[i1] < t { i1 += 1 }
        if i1 <= 0 { return values[0] }
        if i1 >= times.count { return values[times.count - 1] }
        let i0 = i1 - 1
        if interp == .step { return values[i0] }
        let t0 = times[i0], t1 = times[i1]
        let a = (t1 > t0) ? ((t - t0) / (t1 - t0)) : 0
        return simd_slerp(values[i0], values[i1], a)
    }

    // MARK: - Accessor reads (minimal subset)

    private static func readScalarFloatAccessor(
        _ accessorIndex: Int,
        accessors: [GltfAccessor],
        bufferViews: [GltfBufferView],
        bin: Data
    ) -> [Float]? {
        guard accessorIndex >= 0 && accessorIndex < accessors.count else { return nil }
        let a = accessors[accessorIndex]
        guard a.componentType == 5126, a.type == "SCALAR", a.count > 0 else { return nil } // FLOAT
        guard let bvIndex = a.bufferView, bvIndex >= 0, bvIndex < bufferViews.count else { return nil }
        let bv = bufferViews[bvIndex]
        guard bv.buffer == 0 else { return nil }

        let baseOff = (bv.byteOffset ?? 0) + (a.byteOffset ?? 0)
        let stride = bv.byteStride ?? 4
        let needed = baseOff + stride * (a.count - 1) + 4
        guard baseOff >= 0, needed <= bin.count else { return nil }

        var out: [Float] = []
        out.reserveCapacity(a.count)
        for i in 0..<a.count {
            let o = baseOff + i * stride
            out.append(readF32LE(bin, o))
        }
        return out
    }

    private static func readVec3FloatAccessor(
        _ accessorIndex: Int,
        accessors: [GltfAccessor],
        bufferViews: [GltfBufferView],
        bin: Data
    ) -> [SIMD3<Float>]? {
        guard accessorIndex >= 0 && accessorIndex < accessors.count else { return nil }
        let a = accessors[accessorIndex]
        guard a.componentType == 5126, a.type == "VEC3", a.count > 0 else { return nil } // FLOAT
        guard let bvIndex = a.bufferView, bvIndex >= 0, bvIndex < bufferViews.count else { return nil }
        let bv = bufferViews[bvIndex]
        guard bv.buffer == 0 else { return nil }

        let baseOff = (bv.byteOffset ?? 0) + (a.byteOffset ?? 0)
        let stride = bv.byteStride ?? 12
        let needed = baseOff + stride * (a.count - 1) + 12
        guard baseOff >= 0, needed <= bin.count else { return nil }

        var out: [SIMD3<Float>] = []
        out.reserveCapacity(a.count)
        for i in 0..<a.count {
            let o = baseOff + i * stride
            out.append(SIMD3<Float>(readF32LE(bin, o + 0),
                                    readF32LE(bin, o + 4),
                                    readF32LE(bin, o + 8)))
        }
        return out
    }

    private static func readVec4FloatAccessor(
        _ accessorIndex: Int,
        accessors: [GltfAccessor],
        bufferViews: [GltfBufferView],
        bin: Data
    ) -> [SIMD4<Float>]? {
        guard accessorIndex >= 0 && accessorIndex < accessors.count else { return nil }
        let a = accessors[accessorIndex]
        guard a.componentType == 5126, a.type == "VEC4", a.count > 0 else { return nil } // FLOAT
        guard let bvIndex = a.bufferView, bvIndex >= 0, bvIndex < bufferViews.count else { return nil }
        let bv = bufferViews[bvIndex]
        guard bv.buffer == 0 else { return nil }

        let baseOff = (bv.byteOffset ?? 0) + (a.byteOffset ?? 0)
        let stride = bv.byteStride ?? 16
        let needed = baseOff + stride * (a.count - 1) + 16
        guard baseOff >= 0, needed <= bin.count else { return nil }

        var out: [SIMD4<Float>] = []
        out.reserveCapacity(a.count)
        for i in 0..<a.count {
            let o = baseOff + i * stride
            out.append(SIMD4<Float>(readF32LE(bin, o + 0),
                                    readF32LE(bin, o + 4),
                                    readF32LE(bin, o + 8),
                                    readF32LE(bin, o + 12)))
        }
        return out
    }

    @inline(__always)
    private static func readF32LE(_ data: Data, _ offset: Int) -> Float {
        let v: UInt32 = data.withUnsafeBytes { raw in
            raw.load(fromByteOffset: offset, as: UInt32.self)
        }
        return Float(bitPattern: UInt32(littleEndian: v))
    }
}

// MARK: - Minimal glTF JSON (Codable)

private struct GltfRoot: Decodable {
    var animations: [GltfAnimation]?
    var accessors: [GltfAccessor]?
    var bufferViews: [GltfBufferView]?
}

private struct GltfAnimation: Decodable {
    var name: String?
    var samplers: [GltfAnimSampler]?
    var channels: [GltfAnimChannel]?
}

private struct GltfAnimSampler: Decodable {
    var input: Int?
    var output: Int?
    var interpolation: String?
}

private struct GltfAnimChannel: Decodable {
    var sampler: Int?
    var target: GltfAnimTarget?
}

private struct GltfAnimTarget: Decodable {
    var node: Int?
    var path: String?
}

private struct GltfBufferView: Decodable {
    var buffer: Int
    var byteOffset: Int?
    var byteLength: Int
    var byteStride: Int?
}

private struct GltfAccessor: Decodable {
    var bufferView: Int?
    var byteOffset: Int?
    var componentType: Int
    var count: Int
    var type: String
}

