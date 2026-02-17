import simd

/// Physics query helpers against World's static colliders.
///
/// Phase 5 goal:
/// - Provide simple queries for gameplay/camera:
///   - raycast
///   - overlap sphere
///   - closest point on collider set
/// - Return collider `EntityId` so gameplay can map hits back to entities/components.
enum PhysicsQuerySystem {
    struct RaycastHit: Equatable {
        var colliderEntity: EntityId
        /// Distance along ray direction from origin.
        var t: Float
        var position: SIMD3<Float>
        var normal: SIMD3<Float>
    }

    /// Raycast against static colliders (ground + AABBs).
    ///
    /// - Parameters:
    ///   - origin: ray start in world space
    ///   - dir: ray direction (need not be normalized; we normalize internally)
    ///   - maxDistance: maximum hit distance along the ray
    /// - Returns: nearest hit, if any.
    static func raycastStatic(
        world: World,
        origin: SIMD3<Float>,
        dir: SIMD3<Float>,
        maxDistance: Float = 1_000
    ) -> RaycastHit? {
        let eps: Float = 1e-10
        let len2 = simd_length_squared(dir)
        if len2 <= eps { return nil }
        let d = dir / sqrt(len2)
        let maxT = max(0, maxDistance)

        var best: RaycastHit? = nil

        for id in world.entities {
            guard let sc = world.physics.staticColliders[id]?.collider else { continue }
            switch sc {
            case .groundZ0:
                // Plane z=0. Hit if moving towards plane and intersects within [0,maxT].
                if abs(d.z) <= eps { continue }
                let t = -origin.z / d.z
                if t < 0 || t > maxT { continue }
                // Only accept if ray points towards plane (so we don't report behind).
                let p = origin + d * t
                let n = SIMD3<Float>(0, 0, 1) * (d.z < 0 ? 1 : -1)
                if best == nil || t < best!.t {
                    best = RaycastHit(colliderEntity: id, t: t, position: p, normal: n)
                }

            case .aabb(let aabb):
                if let hit = rayAABB(origin: origin, dirN: d, maxT: maxT, aabb: aabb, colliderEntity: id) {
                    if best == nil || hit.t < best!.t { best = hit }
                }
            }
        }

        return best
    }

    struct OverlapHit: Equatable {
        var colliderEntity: EntityId
        var normal: SIMD3<Float>
        var penetration: Float
    }

    /// Overlap test between a sphere and static colliders.
    ///
    /// - Returns: list of colliders overlapped, including a simple push-out normal/penetration (useful for gameplay).
    static func overlapSphereStatic(
        world: World,
        center: SIMD3<Float>,
        radius: Float
    ) -> [OverlapHit] {
        let r = max(0, radius)
        var out: [OverlapHit] = []

        for id in world.entities {
            guard let sc = world.physics.staticColliders[id]?.collider else { continue }
            switch sc {
            case .groundZ0:
                let minZ = r
                if center.z < minZ {
                    out.append(OverlapHit(colliderEntity: id,
                                          normal: SIMD3<Float>(0, 0, 1),
                                          penetration: (minZ - center.z)))
                }
            case .aabb(let aabb):
                if let hit = overlapSphereAABB(center: center, radius: r, aabb: aabb, colliderEntity: id) {
                    out.append(hit)
                }
            }
        }

        return out
    }

    struct ClosestPointResult: Equatable {
        var colliderEntity: EntityId
        var point: SIMD3<Float>
        var normal: SIMD3<Float>
        var distance: Float
    }

    /// Closest point on any static collider to `p`.
    static func closestPointOnStatic(
        world: World,
        p: SIMD3<Float>
    ) -> ClosestPointResult? {
        let eps: Float = 1e-10
        var best: ClosestPointResult? = nil

        for id in world.entities {
            guard let sc = world.physics.staticColliders[id]?.collider else { continue }
            switch sc {
            case .groundZ0:
                let q = SIMD3<Float>(p.x, p.y, 0)
                let dist = abs(p.z)
                let n = SIMD3<Float>(0, 0, p.z >= 0 ? 1 : -1)
                let cand = ClosestPointResult(colliderEntity: id, point: q, normal: n, distance: dist)
                if best == nil || cand.distance < best!.distance { best = cand }

            case .aabb(let aabb):
                let q = clamp(p, aabb.min, aabb.max)
                let v = p - q
                let dist2 = simd_length_squared(v)
                let dist = sqrt(max(0, dist2))
                var n = SIMD3<Float>(0, 0, 1)
                if dist2 > eps {
                    n = v / dist
                } else {
                    // If inside/degenerate, pick a stable outward normal based on nearest face.
                    n = aabbOutNormal(pointInside: p, aabb: aabb)
                }
                let cand = ClosestPointResult(colliderEntity: id, point: q, normal: n, distance: dist)
                if best == nil || cand.distance < best!.distance { best = cand }
            }
        }

        return best
    }

    // MARK: - Internals

    private static func rayAABB(
        origin: SIMD3<Float>,
        dirN d: SIMD3<Float>,
        maxT: Float,
        aabb: PhysicsAABB,
        colliderEntity: EntityId
    ) -> RaycastHit? {
        let eps: Float = 1e-10

        var tmin: Float = 0
        var tmax: Float = maxT
        var hitNormal = SIMD3<Float>(0, 0, 1)

        func slab(_ o: Float, _ d: Float, _ mn: Float, _ mx: Float, axis: SIMD3<Float>) -> Bool {
            if abs(d) <= eps {
                return o >= mn && o <= mx
            }
            var t1 = (mn - o) / d
            var t2 = (mx - o) / d
            var n = -axis
            if t1 > t2 {
                swap(&t1, &t2)
                n = axis
            }
            if t1 > tmin {
                tmin = t1
                hitNormal = n
            }
            tmax = min(tmax, t2)
            return tmin <= tmax
        }

        if !slab(origin.x, d.x, aabb.min.x, aabb.max.x, axis: SIMD3<Float>(1, 0, 0)) { return nil }
        if !slab(origin.y, d.y, aabb.min.y, aabb.max.y, axis: SIMD3<Float>(0, 1, 0)) { return nil }
        if !slab(origin.z, d.z, aabb.min.z, aabb.max.z, axis: SIMD3<Float>(0, 0, 1)) { return nil }

        if tmin < 0 || tmin > maxT { return nil }
        let p = origin + d * tmin
        return RaycastHit(colliderEntity: colliderEntity, t: tmin, position: p, normal: hitNormal)
    }

    private static func overlapSphereAABB(
        center c: SIMD3<Float>,
        radius r: Float,
        aabb: PhysicsAABB,
        colliderEntity: EntityId
    ) -> OverlapHit? {
        let eps: Float = 1e-10
        let q = clamp(c, aabb.min, aabb.max)
        let v = c - q
        let dist2 = simd_length_squared(v)
        if dist2 > r * r { return nil }

        if dist2 > eps {
            let dist = sqrt(dist2)
            let n = v / dist
            return OverlapHit(colliderEntity: colliderEntity, normal: n, penetration: (r - dist))
        } else {
            // Inside AABB: choose a stable outward normal (nearest face).
            let n = aabbOutNormal(pointInside: c, aabb: aabb)
            return OverlapHit(colliderEntity: colliderEntity, normal: n, penetration: r)
        }
    }

    private static func aabbOutNormal(pointInside p: SIMD3<Float>, aabb: PhysicsAABB) -> SIMD3<Float> {
        // Pick nearest face by distance.
        let dxMin = p.x - aabb.min.x
        let dxMax = aabb.max.x - p.x
        let dyMin = p.y - aabb.min.y
        let dyMax = aabb.max.y - p.y
        let dzMin = p.z - aabb.min.z
        let dzMax = aabb.max.z - p.z

        var best = dxMin
        var n = SIMD3<Float>(-1, 0, 0)
        func consider(_ d: Float, _ nn: SIMD3<Float>) {
            if d < best { best = d; n = nn }
        }
        consider(dxMax, SIMD3<Float>( 1, 0, 0))
        consider(dyMin, SIMD3<Float>( 0,-1, 0))
        consider(dyMax, SIMD3<Float>( 0, 1, 0))
        consider(dzMin, SIMD3<Float>( 0, 0,-1))
        consider(dzMax, SIMD3<Float>( 0, 0, 1))
        return simd_normalize(n)
    }
}

@inline(__always)
private func clamp(_ v: SIMD3<Float>, _ lo: SIMD3<Float>, _ hi: SIMD3<Float>) -> SIMD3<Float> {
    SIMD3<Float>(
        max(lo.x, min(hi.x, v.x)),
        max(lo.y, min(hi.y, v.y)),
        max(lo.z, min(hi.z, v.z))
    )
}

