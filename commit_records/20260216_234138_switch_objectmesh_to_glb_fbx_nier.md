20260216_234138_switch_objectmesh_to_glb_fbx_nier

## Summary

- **切换默认模型资源**：在 `Nier2BScene` 中将 `objectMesh` 从 STL（`nier_2b.stl`）切换为 GLB（`fbx-nier.glb`）。\n
- **按要求注释 STL 加载语句**：保留原 STL 语句但注释掉，方便后续回切对比。\n

---

## 1) Nier2BScene：objectMesh 从 `.stl` 改为 `.glb`

### Before（默认加载 STL）

```swift
// Path: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Property: objectMesh
// Purpose (before): 默认渲染 `nier_2b.stl`（STL 模型）。
private let objectMesh: RenderMeshResource = .stl(name: "nier_2b")
```

### After（默认加载 GLB，并注释掉 STL 语句）

```swift
// Path: GameEngine_Ver_1/Runtime/Nier2BScene.swift
// Property: objectMesh
// Purpose (after):
// - 默认渲染 `fbx-nier.glb`\n
// - 原 STL 语句按要求注释掉
// private let objectMesh: RenderMeshResource = .stl(name: "nier_2b") // disabled (STL)
private let objectMesh: RenderMeshResource = .glb(name: "fbx-nier")
```

---

## Files changed

- **Updated**: `GameEngine_Ver_1/Runtime/Nier2BScene.swift`
- **Added (asset)**: `GameEngine_Ver_1/fbx-nier.glb`

---

## Test plan（手工验证）

1. 运行 `Nier2BScene`。\n
2. 观察 `RenderItem(mesh: .glb(name: \"fbx-nier\"))` 是否使用 GLB 资源。\n
3. 如需回切 STL：取消注释 `.stl(name: \"nier_2b\")` 并注释 `.glb(...)`。\n

