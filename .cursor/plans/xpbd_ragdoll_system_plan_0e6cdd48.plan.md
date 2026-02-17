---
name: xpbd_ragdoll_system_plan
overview: 在当前 ECS-lite World+Systems 架构上，分阶段实现 XPBD 布娃娃（多刚体+关节约束）并驱动 glb skinned mesh（CPU 计算 joint matrices + GPU skinning），保持每阶段可运行、可验证、可记录。
todos:
  - id: phase0-skinning-pipeline
    content: 扩展 glTF loader + Renderer，打通 skinned mesh 渲染通路（rest pose 可渲染）。
    status: pending
  - id: phase1-xpbd-rigidbodies
    content: 新增刚体+碰撞体组件与 XPBD 固定步进系统，支持与静态碰撞体接触。
    status: pending
  - id: phase2-xpbd-joints
    content: 实现 XPBD 关节约束（ball/socket + swing/twist limits），骨链稳定。
    status: pending
  - id: phase3-ragdoll-builder
    content: 从 glb skeleton/skin 生成 ragdoll 刚体实体与关节约束，debug draw 可见人形。
    status: pending
  - id: phase4-ragdoll-drives-skin
    content: 由 ragdoll 姿态生成 jointMatrices，驱动 skinned mesh 变形渲染。
    status: pending
  - id: phase5-switch-blend
    content: 实现 controller↔ragdoll 切换与（可选）站起/回归控制的姿态匹配与 blend。
    status: pending
  - id: phase6-polish
    content: 丰富 debug draw（capsule/constraints/contact）、稳定性参数与性能优化。
    status: pending
isProject: false
---

## 目标与约束

- **最终目标**：实现可切换的 **Ragdoll Physics（布娃娃）**：多刚体（骨骼刚体）+ 关节约束 + 与静态场景碰撞，并把布娃娃姿态驱动到 **glb skinned mesh**（角色网格随布娃娃摆动）。
- **架构约束**：遵循现有 **ECS-lite** 模式（`World` stores + `System.step(...)`），固定步进仍沿用 `world.physics.simFixedDt`。
- **现状基线**：当前物理求解器仅支持 `PhysicsSphereBody` + `PhysicsWorld.step(body:dt:)`（见 [GameEngine_Ver_1/PhysicsWorld.swift](/Users/shaun/Library/Mobile%20Documents/com~apple~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/PhysicsWorld.swift) 与 [GameEngine_Ver_1/PhysicsTypes.swift](/Users/shaun/Library/Mobile%20Documents/com~apple~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/PhysicsTypes.swift)）。glb 加载目前 **忽略 skin/动画**（见 [GameEngine_Ver_1/Gltf/GltfMeshLoader.swift](/Users/shaun/Library/Mobile%20Documents/com~apple~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/Gltf/GltfMeshLoader.swift) 头部注释）。

```mermaid
flowchart TD
  input[InputSnapshot] --> ctrl[ThirdPersonControllerSystem]
  ctrl --> charBody[CharacterBody]
  charBody -->|switch_to_ragdoll| ragdollBodies[RagdollRigidBodies]

  ragdollBodies --> xpbd[XPBDConstraintSolver]
  worldStatic[world.physics.staticColliders] --> xpbd
  xpbd --> bonePose[JointGlobalTransforms]
  bonePose --> skinCPU[ComputeSkinMatricesCPU]
  skinCPU --> skinGPU[VertexShaderSkinning]
  skinGPU --> renderer[Renderer]

  xpbd --> debugDraw[PhysicsDebugDrawSystem]
```



---

## Phase 0：打地基（可观测性与“皮肤”通路先跑通）

- **0.1 扩展 glTF skeleton/skin 读取能力（只读数据，不做动画）**
  - 扩展/新增 loader：在 [GameEngine_Ver_1/Gltf/GltfSkeletonLoader.swift](/Users/shaun/Library/Mobile%20Documents/com~apple~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/Gltf/GltfSkeletonLoader.swift) 的思路上，读取：
    - `skins[0].joints`
    - `skins[0].inverseBindMatrices` accessor
    - 关节层级（node parent）
  - 新增结构：`GltfSkin`（joints + inverseBindMatrices + nodeToJoint 映射）。
  - **验收**：能在 CPU 得到 `jointGlobalModel[]` + `inverseBind[]`。
- **0.2 扩展 glTF mesh 读取 skinning attributes**
  - 扩展 [GameEngine_Ver_1/Gltf/GltfMeshLoader.swift](/Users/shaun/Library/Mobile%20Documents/com~apple~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/Gltf/GltfMeshLoader.swift)（或新增 `GltfSkinnedMeshLoader`）读取：
    - `JOINTS_0`（通常 U16/U8）
    - `WEIGHTS_0`（通常 float/normalized U8/U16）
    - `POSITION/NORMAL/INDICES`（保持现有）
  - **验收**：能输出 `VertexSkinned` 所需数组：pos/normal/joints/weights/indices。
- **0.3 Renderer：增加 skinned mesh 渲染路径（最小）**
  - 修改 [GameEngine_Ver_1/Rendering/Renderer.swift](/Users/shaun/Library/Mobile%20Documents/com~apple~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/Rendering/Renderer.swift)：
    - 为 `.glb` 增加“skinned variant”缓存与顶点布局（新增 `VertexSkinned`）。
    - 新增 uniform：`jointMatrices[]`（上限建议 **256**），每帧从 CPU 上传（当前 `fbx-nier` joints=198，需 ≥198；且 `JOINTS_0` 是 U8）。
    - 新增/改 `.metal` shader：对 pos/normal 做 4-bone skinning（线性混合）。
  - 修改 `RenderItem`（在 [GameEngine_Ver_1/Rendering/Renderer.swift](/Users/shaun/Library/Mobile%20Documents/com~apple~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/Rendering/Renderer.swift) 里定义）：增加可选 `skinning` payload（meshName + jointMatrices 指针/数组）。
  - **验收**：不引入布娃娃之前，先用“静态 rest pose jointMatrices”渲染，确认 skinning 通路正确。

---

## Phase 1：XPBD Rigid Bodies（先让骨骼刚体在 debug draw 中动起来）

- **1.1 新增刚体数据结构（World components）**
  - 扩展 [GameEngine_Ver_1/World/PhysicsStore.swift](/Users/shaun/Library/Mobile%20Documents/com~apple~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/World/PhysicsStore.swift)：
    - `RigidBodyComponent`：position/rotation, v/omega, invMass, invInertia, damping, gravityScale
    - `ColliderComponent`：capsule/box/sphere（先 capsule + box）
  - 保持与现有 `Transform` 的回写模型一致（系统回写 `world.transforms`）。
- **1.2 XPBD Solver 框架**
  - 新增系统：`WorldXPBDPhysicsSystem`（放在 `GameEngine_Ver_1/Systems/`）。
  - 做固定步进循环：读取 `world.physics.simAccumulator/simFixedDt/simMaxSteps`。
  - 先支持：
    - 积分（semi-implicit）
    - 与静态 collider 的接触约束（groundZ0 + AABB）
    - 位置/姿态修正 + 速度更新
  - **验收**：用 debug draw 看到多个 capsule 刚体掉落、碰地、不会爆炸。

---

## Phase 2：关节约束（XPBD joints）

- **2.1 约束组件化**
  - 新增 `JointConstraintComponent`：parent/child entity、锚点、允许的 swing/twist 范围、compliance。
- **2.2 XPBD 约束求解（迭代）**
  - 在 `WorldXPBDPhysicsSystem` 内加入约束迭代（典型 8~20 iterations）。
  - 先做最小：
    - 点到点（ball/socket）约束
    - 角度限制（锥角 swing）与扭转限制（twist）
  - **验收**：两三节骨链（pelvis-spine-head）稳定连接，可在地面上自然坠落。

---

## Phase 3：Ragdoll Rig（从 glb skeleton 组装物理骨架）

- **3.1 RagdollComponent（角色实体拥有一个 ragdoll）**
  - 新增 `RagdollComponent`（挂在角色 entity 上）：
    - glb resourceName
    - jointName/jointIndex 映射（或直接 jointIndex 列表）
    - 每个 joint 对应的刚体 entity
    - 状态：`animated`/`ragdoll`
- **3.2 Rig Builder System**
  - 新增 `RagdollBuildSystem`：读取 glTF skin/skeleton 数据，创建骨骼刚体实体（capsule/box）并创建关节约束。
  - **验收**：一键生成整套 ragdoll（至少 torso + limbs），并能在 debug draw 中看见人体形状。

---

## Phase 4：Skinned Mesh Binding（布娃娃驱动网格）

- **4.1 从刚体姿态生成 jointGlobal transforms**
  - 新增 `RagdollPoseSystem`：
    - 把 ragdoll 每个骨骼刚体的世界姿态转换为 glTF joint 的 global transform（或 joint-local 再累积）。
- **4.2 生成 skinning matrices 并注入 RenderItem**
  - `jointMatrix[i] = jointGlobalModel[i] * inverseBind[i]`（在 model space），再由 Renderer 乘 `item.modelMatrix` 进入 world/view。
  - 扩展 `RenderGatherSystem`（[GameEngine_Ver_1/Systems/RenderGatherSystem.swift](/Users/shaun/Library/Mobile%20Documents/com~apple~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/Systems/RenderGatherSystem.swift)）：当 entity 带 `RagdollComponent` 且处于 ragdoll 状态时，给 `RenderItem` 填充 skinning 数据。
  - **验收**：角色 mesh 随布娃娃摆动，且 debug skeleton lines 与 mesh 一致。

---

## Phase 5：切换与融合（角色控制器 ↔ ragdoll）

- **5.1 状态机**
  - `animated/controller` 状态：使用现有 `ThirdPersonControllerSystem` +（角色 capsule/刚体）驱动。
  - `ragdoll` 状态：停止 controller，启用 XPBD ragdoll。
- **5.2 站起（可选）**
  - ragdoll → controller 的姿态匹配：从 ragdoll 骨盆/脚底推回角色控制器位置与朝向，并逐帧 blend。
  - **验收**：切换不瞬移、不爆炸。

---

## Phase 6：Debug/性能/稳定性收尾

- **DebugDraw 扩展**：在现有 [GameEngine_Ver_1/Systems/PhysicsDebugDrawSystem.swift](/Users/shaun/Library/Mobile%20Documents/com~apple~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1/Systems/PhysicsDebugDrawSystem.swift) 基础上，增加：capsule/box 绘制、关节锥角、接触法线。
- **稳定性参数**：compliance、迭代次数、substep。
- **性能**：jointMatrices 上传使用 ring buffer / MTLBuffer，避免每帧大量 setBytes。

---

## 交付与记录

- 每个 Phase 结束写入 `commit_records/YYYYMMDD_HHMMSS_phaseX_*.md`（沿用当前工作流）。
- 每 Phase 保持可运行：至少在 `Nier2BScene` 中可开关 ragdoll，并在 debug draw 里可见。

