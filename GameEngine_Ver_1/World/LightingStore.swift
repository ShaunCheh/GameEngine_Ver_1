import simd

/// Global ambient lighting (Lambert baseline).
struct AmbientComponent: Equatable {
    /// Ambient intensity in [0, +inf). Typical: 0.05 ~ 0.25.
    var intensity: Float

    init(intensity: Float = 0.12) {
        self.intensity = intensity
    }
}

/// A world-space light component (directional / point).
///
/// This mirrors `RenderLight` so `WorldLightingSystem` can output `RenderLightingRig`
/// without changing the Renderer / shader contract.
enum LightComponent: Equatable {
    /// Directional light with a WORLD-space to-light direction.
    ///
    /// Convention: `directionWorld` is the direction from a shaded point towards the light source.
    case directional(directionWorld: SIMD3<Float>, color: SIMD3<Float>, intensity: Float)

    /// Point light with a WORLD-space position.
    case point(positionWorld: SIMD3<Float>, color: SIMD3<Float>, intensity: Float, range: Float)
}

/// World lighting component storage + system output.
struct LightingStore {
    /// Ambient components (usually 1).
    var ambients: [EntityId: AmbientComponent] = [:]

    /// World-space light components (0..N).
    var lights: [EntityId: LightComponent] = [:]

    /// System output (per frame): the renderer-ready lighting rig.
    var renderRig: RenderLightingRig = RenderLightingRig(ambientIntensity: 0.12, worldLights: [], headlight: nil)
}

