/// Render gather system: bridge World (ECS-lite) -> Renderer inputs.
///
/// Stage A goal:
/// - Keep `Renderer` API unchanged (`drawFrame(camera:lighting:items:)`).
/// - Move scene-side "hand-written renderItems array" into a reusable gather pass.
enum RenderGatherSystem {
    static func gatherRenderItems(from world: World) -> [RenderItem] {
        var out: [RenderItem] = []
        out.reserveCapacity(world.renderables.count)

        // Stable ordering: world.entities is creation order.
        for id in world.entities {
            guard let r = world.renderables[id] else { continue }
            let t = world.transforms[id] ?? .identity
            let jointMats = world.ragdolls.jointMatricesModel[id]

            out.append(RenderItem(
                mesh: r.mesh,
                shading: r.shading,
                modelMatrix: t.matrix,
                skinningMode: r.skinningMode,
                jointMatricesModel: jointMats,
                debugDrawAxes: r.debugDrawAxes,
                debugDrawSkeleton: r.debugDrawSkeleton,
                debugSkeletonStyle: r.debugSkeletonStyle,
                debugSkeletonDepthMode: r.debugSkeletonDepthMode,
                debugSkeletonPickable: r.debugSkeletonPickable,
                debugSelectedSkeletonBone: r.debugSelectedSkeletonBone,
                debugSkeletonGizmoJointIndex: r.debugSkeletonGizmoJointIndex,
                debugSkeletonGizmoFacingMode: r.debugSkeletonGizmoFacingMode,
                debugShowSkeletonRotationGizmo: r.debugShowSkeletonRotationGizmo,
                debugGizmoHotAxis: r.debugGizmoHotAxis,
                debugGizmoActiveAxis: r.debugGizmoActiveAxis
            ))
        }
        return out
    }
}

