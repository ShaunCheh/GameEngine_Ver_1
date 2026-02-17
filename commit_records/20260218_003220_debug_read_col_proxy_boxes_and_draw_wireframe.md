20260218_003220_debug_read_col_proxy_boxes_and_draw_wireframe

## Summary

- **Goal**: 在 `fbx-nier.glb` 中读取由 Blender 作者添加的 `COL_*` mesh/node（例如 `COL_foot`），并在运行时用 debug line 绘制出其长方体线框，验证“碰撞代理体”能被引擎识别。
- **Also fixed**: Swift 编译错误 `Unterminated string literal`（来自一条包含复杂插值/转义的 debug `print`）。

## Changes (before/after)

### 1) 新增：从 GLB 扫描 `COL_*` 节点并计算 box 线框（MODEL space）

- **File**: `GameEngine_Ver_1/Gltf/GltfCollisionProxyLoader.swift` (new)
- **Type**: `GltfCollisionProxyLoader`
- **Function**: `loadBoxProxiesFromGlb(resourceName:namePrefix:)`
- **Convention**:
  - `node.name` 以 `COL_` 开头
  - `node.mesh != nil`
  - 读取该 mesh 的 primitives 的 `POSITION` accessor，扫描 min/max，得到 local AABB
  - 用 node 的 global matrix 把 8 个角点变换到 **MODEL space**

**Key code (new)**

```swift
// Any glTF node whose `name` starts with `COL_` and references a mesh is treated as a box proxy.
guard let name = n.name, name.hasPrefix(namePrefix) else { continue }
guard let meshIndex = n.mesh, meshIndex >= 0 && meshIndex < meshes.count else { continue }

// Union POSITION bounds across primitives.
var mn = SIMD3<Float>(repeating: Float.greatestFiniteMagnitude)
var mx = SIMD3<Float>(repeating: -Float.greatestFiniteMagnitude)
// ... readVec3FloatAccessorBounds(...) ...

// 8 corners in LOCAL space -> transform to MODEL space by node global matrix.
let localCorners = [c000, c100, c110, c010, c001, c101, c111, c011]
let g = global[ni]
for c in localCorners {
    let v = g * SIMD4<Float>(c.x, c.y, c.z, 1)
    cornersModel.append(SIMD3<Float>(v.x, v.y, v.z))
}
```

### 2) 集成：在 `Nier2BScene` 启动时读取 proxies，并在每帧追加线框 debug draw

- **File**: `GameEngine_Ver_1/Runtime/Nier2BScene.swift`
- **Functions**:
  - `init()`：DEBUG 下加载一次 `collisionProxyBoxesModel`
  - `update(...)`：在 `DebugDrawSystem.step(...)` 之后追加 `appendCollisionProxyDebugDraw()`
  - `appendCollisionProxyDebugDraw()`：把 proxy 的 corners 从 MODEL space 乘 `objectModelMatrix` 转成 WORLD space，并画 12 条边

**Before**

```swift
WorldLightingSystem.step(world: &world)
DebugDrawSystem.step(world: &world)
PhysicsDebugDrawSystem.step(world: &world)
updateViewMatrix()
```

**After**

```swift
WorldLightingSystem.step(world: &world)
DebugDrawSystem.step(world: &world)

#if DEBUG
appendCollisionProxyDebugDraw()
#endif

PhysicsDebugDrawSystem.step(world: &world)
updateViewMatrix()
```

**New (DEBUG)**

```swift
// init(): load once
collisionProxyBoxesModel =
    GltfCollisionProxyLoader.loadBoxProxiesFromGlb(resourceName: "fbx-nier", namePrefix: "COL_")

// update(): draw wireframe boxes in WORLD space
private func appendCollisionProxyDebugDraw() {
    for b in collisionProxyBoxesModel {
        // corners MODEL -> WORLD via objectModelMatrix
        // draw 12 edges (bottom/top/verticals)
    }
    world.debugDraw.lineBatches.append(RenderLineBatch(vertices: verts, depthMode: .depthTest))
}
```

### 3) 修复编译错误：`Unterminated string literal`（复杂插值/转义导致）

- **File**: `GameEngine_Ver_1/Gltf/GltfCollisionProxyLoader.swift`
- **Problem line**: debug `print` 中出现 `mesh.name ?? \"(unnamed)\"` 这类转义插值，Swift 解析时误判字符串结束。

**Before (compile error)**

```swift
print("[GltfCollisionProxyLoader] proxy node=\(ni) name=\(name) mesh=\(mesh.name ?? \"(unnamed)\") skinnedNode=\(isSkinnedNode)"
      + " aabbLocalMin=(...) aabbLocalMax=(...)")
```

**After (fixed)**

```swift
let meshName = mesh.name ?? "(unnamed)"
print("[GltfCollisionProxyLoader] proxy node=\(ni) name=\(name) mesh=\(meshName) skinnedNode=\(isSkinnedNode)"
      + " aabbLocalMin=(...) aabbLocalMax=(...)")
```

## Asset / project file notes

- **`GameEngine_Ver_1/fbx-nier.glb`**：更新了资源（在 Blender 中新增了名为 `COL_foot` 的 mesh/node）。
- **`GameEngine_Ver_1.xcodeproj/project.pbxproj`**：Xcode 自动同步产生了变更（与资源/目录同步设置相关）；本次不展开全部内容。

## How to verify

1) 运行 `Nier2BScene`（DEBUG）。
2) 看控制台：
   - 预期出现 `[GltfCollisionProxyLoader] proxy ... name=COL_foot ...`
3) 看画面：
   - 预期在角色附近看到 **橙色的长方体线框**（depth test 开启，会被模型遮挡）。

