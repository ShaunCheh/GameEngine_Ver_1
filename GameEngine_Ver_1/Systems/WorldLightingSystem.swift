import simd

/// Builds a renderer-ready `RenderLightingRig` from World lighting components.
///
/// Stage C goals:
/// - Scene no longer owns `RenderLightingRig` directly.
/// - Lighting is data-driven via World components (ambient + light entities).
/// - Headlight is bound to the active camera via `HeadlightComponent`.
enum WorldLightingSystem {
    static func step(world: inout World) {
        // 1) Ambient (deterministic): pick the first AmbientComponent in entity creation order.
        var ambient: Float = 0.12
        for id in world.entities {
            if let a = world.lighting.ambients[id] {
                ambient = a.intensity
                break
            }
        }
        ambient = max(0, ambient)

        // 2) World lights (deterministic): gather by entity creation order.
        var worldLights: [RenderLight] = []
        worldLights.reserveCapacity(world.lighting.lights.count)
        for id in world.entities {
            guard let l = world.lighting.lights[id] else { continue }
            switch l {
            case .directional(let dirWorld, let color, let intensity):
                worldLights.append(.directional(directionWorld: dirWorld,
                                                color: color,
                                                intensity: intensity))
            case .point(let posWorld, let color, let intensity, let range):
                worldLights.append(.point(positionWorld: posWorld,
                                          color: color,
                                          intensity: intensity,
                                          range: range))
            }
        }

        // 3) Camera headlight (active camera bound).
        var head: HeadlightConfig?
        if let cam = world.cameras.active,
           let h = world.cameras.headlights[cam],
           h.enabled {
            head = h.config
        } else {
            head = nil
        }

        world.lighting.renderRig = RenderLightingRig(
            ambientIntensity: ambient,
            worldLights: worldLights,
            headlight: head
        )
    }
}

