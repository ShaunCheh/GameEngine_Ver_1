---
name: col-proxy-character-collider
overview: 把 Blender 作者的 `COL_*` 长方体代理从“只读+绘制”的调试功能升级为一套可切换的角色碰撞模式：用 compound OBB boxes 作为角色动态碰撞体，替代原来的球体，并保持位置/朝向与 `COL_*` 一致。
todos:
  - id: extend-col-loader-obb
    content: 扩展 `GltfCollisionProxyLoader` 输出 OBB（center/axes/halfExtents），支持按前缀收集多个 `COL_*` boxes 并保留 name→OBB 映射
    status: pending
  - id: add-character-proxy-component
    content: 在 World 里新增角色用的 `CollisionProxyCharacterComponent`（velocity/grounded/proxies/iterations 等），并在 `PhysicsStore` 增加存储
    status: pending
  - id: implement-obb-vs-static-solver
    content: 新增系统 `CollisionProxyCharacterSystem`：fixed-step 积分 root 位移，然后对 compound OBB 与 static colliders（groundZ0 + AABB）做迭代分离（SAT 求 MTV），回写 `world.transforms[characterEntity]` 并更新 grounded/velocity
    status: pending
  - id: wire-into-nier2b-scene-mode
    content: 在 `Nier2BScene` 增加 `CharacterCollisionMode`（sphere / colProxyCompoundOBB）和切换键（默认切到 COL 模式），切换时创建/销毁 sphereBody 与 proxyBody；更新 `objectPosition` setter 同步当前模式的 body
    status: pending
  - id: controller-support-for-proxy
    content: 在 COL 模式下实现角色移动/跳跃驱动 proxy body（最小可用：WASD 设置水平速度、grounded 时允许 jump），并保留现有 sphere 模式行为不变
    status: pending
  - id: debugdraw-proxy-colliders
    content: 继续绘制 `COL_*` 线框，并新增“当前用于碰撞的 compound OBB”可视化（同色/不同色），便于验证 collider 与 mesh 对齐
    status: pending
isProject: false
---

### 现状与目标

- 现状：角色（`characterEntity`）的动态碰撞体是 `PhysicsSphereBody`，由 `WorldPhysicsSystem.stepDynamicSphereBodies` + `ThirdPersonControllerSystem` 驱动。你已经能在 `Nier2BScene` 里读取并绘制 `COL_*`（见 `GltfCollisionProxyLoader` + `appendCollisionProxyDebugDraw()`），但它目前只用于 debug 线框。
- 目标：把 `COL_*` 当作 **compound OBB boxes** 的角色动态碰撞体模式，替代球体；并确保 **形状=COL 的 box，位置/朝向与 COL 保持一致**。

### 关键设计（按你已确认的偏好）

- **compound**：多个 `COL_*` 同时参与碰撞（不是只取一个）。
- **OBB**：COL 的 box 需要随角色朝向旋转（精确 OBB，不是 AABB 近似）。
- **shape 约定**：`COL_*` 只用 Blender 的长方体（Cube 缩放），引擎按 box/OBB 处理。

### 实现步骤（文件级落点）

- **扩展 glb 读取层（OBB 形式）**
  - 修改 `[GameEngine_Ver_1/Gltf/GltfCollisionProxyLoader.swift](/Users/shaun/Library/Mobile%20Documents/com~apple~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/Gltf/GltfCollisionProxyLoader.swift)`：
    - 现在输出的是 `cornersModel`；将其升级/补充输出：
      - `centerModel: SIMD3<Float>`
      - `axisXModel/axisYModel/axisZModel: SIMD3<Float>`（单位向量）
      - `halfExtents: SIMD3<Float>`
    - 这些信息从 `node.globalMatrix` 的旋转/缩放列向量 + local AABB 推导。
- **World 数据：新增角色 proxy body 组件**
  - 修改 `[GameEngine_Ver_1/World/PhysicsStore.swift](/Users/shaun/Library/Mobile%20Documents/com~apple~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/World/PhysicsStore.swift)`：
    - 增加 `collisionProxyCharacters: [EntityId: CollisionProxyCharacterComponent]`。
  - 新增 `CollisionProxyCharacterComponent`（建议放在 `World/PhysicsStore.swift` 附近或新文件 `World/CollisionProxyCharacterStore.swift`）：
    - `velocity: SIMD3<Float>`
    - `isGrounded: Bool`
    - `proxiesModel: [OBBBoxModel]`（来自 loader）
    - `solverIterations: Int`（例如 4~8）
- **系统：compound OBB vs static colliders 解算**
  - 新增 `Systems/CollisionProxyCharacterSystem.swift`：
    - **输入**：`world.transforms[entity]`（root TR）+ `CollisionProxyCharacterComponent` + `world.physics.staticCollidersOrdered`。
    - **流程**：
      - integrate：`pos += vel * dt`（可选重力）
      - for iteration in N：
        - 对每个 proxy OBB（MODEL→WORLD 由 root transform）
          - vs `groundZ0`：取 OBB 8 corners 的 minZ，若 < 0 则上推
          - vs static `AABB`：SAT（OBB vs AABB 视作 OBB）求 MTV，平移 root
      - velocity 更新：`vel = (pos - prevPos)/dt` + kill inward component
      - grounded：若 MTV normal.z > 阈值（例如 0.7）
- **场景模式切换：sphere ↔ COL proxy**
  - 修改 `[GameEngine_Ver_1/Runtime/Nier2BScene.swift](/Users/shaun/Library/Mobile%20Documents/com~apple~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/Runtime/Nier2BScene.swift)`：
    - 增加 `CharacterCollisionMode`（`.sphere` / `.colProxyCompoundOBB`）
    - 增加切换键（例如 `P` 或 `C`）
    - 切换到 COL：
      - 从 `GltfCollisionProxyLoader` 读取 proxies（可缓存）
      - 移除/停用 `world.physics.sphereBodies[characterEntity]`
      - 创建 `world.physics.collisionProxyCharacters[characterEntity]`
    - 切换回 sphere：反向操作。
    - 调整 `objectPosition` setter：按当前模式同步对应 body 的位置/速度。
- **控制器支持**
  - 先实现最小可用控制：在 third-person fixed-step 内，COL 模式下直接写 `proxy.velocity.xy`（WASD）+ `jump`（grounded 才允许）。
  - 现有 `ThirdPersonControllerSystem`（sphere 专用）保持不动，sphere 模式继续使用。
- **验证与可视化**
  - 保留现有 `COL_*` 橙色线框绘制（authoring 参考）。
  - 额外绘制“实际参与碰撞的 compound OBB”（建议不同颜色），确认碰撞体与 `COL_*` 完全一致。

### 影响面与注意事项

- 现有 `PhysicsWorld` 只支持 sphere；因此 COL 模式将走新的 `CollisionProxyCharacterSystem`（不修改 `PhysicsWorld` 的 sphere 解算）。
- compound OBB 的 SAT 复杂度会随 `COL_*` 数量线性增长；但你现在的意图是少量主 proxy（脚/腿/手掌等），可控。
- `fbx-nier.glb` 与 `project.pbxproj` 会随新增/修改源文件产生变更（需要保持新 loader/system 被编译进 target）。

### 验收标准

- 切到 COL 模式后，角色不再使用 sphere 碰撞；碰撞行为由 `COL_*` boxes 决定。
- 角色移动/跳跃可用；脚底高度与障碍接触更贴近 proxy box。
- debug draw 显示的“参与碰撞的 OBB”与 Blender 中的 `COL_*` 线框一致（位置/朝向一致）。

