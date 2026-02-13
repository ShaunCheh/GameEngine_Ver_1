---
name: msaa_antialiasing_scheme1
overview: 按方案1启用 MSAA 抗锯齿：在 MTKView 上设置 sampleCount，并让所有 render pipeline 的 sampleCount 与之匹配，从根本缓解模型轮廓锯齿。
todos:
  - id: set-mtkview-samplecount
    content: 在 `EngineRuntime.init` 中设置 `mtkView.sampleCount`（macOS=4 / iOS=2），并确保发生在创建 Renderer 之前
    status: pending
  - id: pipeline-samplecount
    content: 在 `Renderer.makePipeline(...)` 中设置 `MTLRenderPipelineDescriptor.sampleCount = view.sampleCount`（影响 unlit/lit 两套 pipeline）
    status: pending
  - id: record-commit
    content: 新增 `commit_records/<timestamp>_msaa_antialiasing_scheme1.md` 记录修改前后代码
    status: pending
isProject: false
---

