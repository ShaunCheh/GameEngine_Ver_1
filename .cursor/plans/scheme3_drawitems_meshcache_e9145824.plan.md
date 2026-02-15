---
name: scheme3_drawitems_meshcache
overview: "Implement Scheme 3: Scene owns renderable objects; Renderer becomes a mesh cache + draws a per-frame draw list. Add a minimal macOS object-manipulation mapping (right-drag rotate, Shift+right-drag translate) without changing existing camera gestures; iOS keeps camera-only for now."
todos:
  - id: render-types
    content: Make `RenderMeshResource` Hashable; add `RenderItem` type (mesh, modelMatrix, shading, debug flags).
    status: completed
  - id: renderer-meshcache
    content: Refactor `Renderer` to hold `MeshCache` and load meshes lazily using existing builders.
    status: completed
  - id: renderer-drawitems
    content: Change `Renderer.drawFrame` to `drawFrame(camera:lighting:items:)` and render grid + per-item mesh + optional per-item axes.
    status: pending
  - id: scene-object-layer
    content: Introduce minimal `SceneObject` (mesh + modelMatrix + shading) and have scenes expose `renderItems`.
    status: pending
  - id: nier2b-macos-controls
    content: Update `Nier2BScene` to own the STL object and add macOS right-drag rotate + Shift+right-drag translate (camera controls unchanged).
    status: pending
  - id: engine-runtime-wiring
    content: Update `EngineRuntime` to construct Renderer without meshResource and to pass scene render items each frame.
    status: pending
  - id: cube-scene-compile
    content: Update `CubeDemoScene` to the new renderer API so everything compiles cleanly.
    status: pending
  - id: manual-verify
    content: Run macOS + iOS sanity checks; tune object-rotation sign if needed.
    status: pending
isProject: false
---

