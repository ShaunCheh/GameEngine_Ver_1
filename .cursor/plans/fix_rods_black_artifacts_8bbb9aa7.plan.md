---
name: Fix Rods Black Artifacts
overview: 修复 3D 骨棒出现黑块/黑面的问题：把骨棒从“overlay always-pass 无深度写入”改为“单独深度缓冲 + 清深度 + 深度写入”，实现穿模可见同时骨棒自遮挡正确。
todos:
  - id: add-overlay-solids-pass
    content: 在 Renderer 新增 overlay depth texture + depth write 深度状态，并把 rods3D+overlay 移到第二个 render pass 绘制
    status: pending
  - id: samplecount-1-pipelines
    content: 补齐 sampleCount=1 的 pipelineLit/UI（必要时抽 makePipeline 支持显式 sampleCount），保证 pass2 能画到 drawable.texture
    status: pending
  - id: ui-move-to-pass2
    content: 将 UI overlay 从 pass1 移到 pass2，避免骨棒覆盖 UI
    status: pending
  - id: verify-and-record
    content: 在本机运行验证黑块消失；如需要，在 commit_records/ 新增修复记录
    status: pending
isProject: false
---

## 根因结论

- 现在 `rods3D` 走 `pipelineLit` 但用的是 `depthStateOverlayLines`（`compare=.always` 且 `writeEnabled=false`），再加上 `cullMode(.none)`，会导致骨棒三角形**没有自遮挡**、背面/内侧三角形可能覆盖正面，于是出现黑块/黑面。

## 实现策略（满足“穿模可见 + 正确自遮挡”）

- 对 `debugSkeletonDepthMode == .overlay` 且 `debugSkeletonStyle == .rods3D` 的骨棒：
  - **单独开一个 Metal pass**（同一帧、同一个 command buffer 里的第二个 render encoder）
  - **使用独立 depth texture**，并在该 pass 开始时把 depth **clear 到 1.0**
  - 用 **depthTest(.lessEqual) + depthWrite(true)** 绘制骨棒三角形，实现骨棒内部的正确前后遮挡
  - 因为 depth 是新清的，所以骨棒不会被角色网格的深度挡住（实现“穿模可见”）

## 需要改的代码点

- [GameEngine_Ver_1/Rendering/Renderer.swift](GameEngine_Ver_1/Rendering/Renderer.swift)
  - **新增 overlay-solid 深度状态**：例如 `depthStateOverlaySolids = makeDepthState(compare: .lessEqual, writeEnabled: true)`
  - **新增 overlay depth texture（sampleCount=1）缓存与按 drawableSize 重新分配逻辑**
  - **新增 sampleCount=1 的管线**（用于第二个 pass 直接画到 `drawable.texture`）：
    - `pipelineLit1x`（骨棒）
    - `pipelineUI1x`（把 UI 从 pass1 移到 pass2，确保 UI 仍在最上层）
    - 对应修改 `makePipeline(...)` / `makePipelineUI(...)` 支持显式 sampleCount
  - **重构 `drawFrame` 为两段**：
    - pass1（原本的 `currentRenderPassDescriptor`）：画 mesh / debug lines / 线段骨架等；对 `rods3D+overlay` **跳过**（不在 pass1 画）
    - pass2（新建 `MTLRenderPassDescriptor`，color=drawable.texture load=.load）：
      - depth=overlayDepthTexture load=.clear（清深度）
      - 遍历 viewports 与 extraPasses，只画 `rods3D+overlay` 的骨棒
      - 画 UI（使用 `pipelineUI1x`）
    - 最后统一 `present(drawable)` + `commit()`
  - `**rods3D + depthTest`**（如果未来用到）：仍可留在 pass1，但要改用 **depth write enabled** 的深度状态（避免继续出现自遮挡错误）。

## 验证点

- 在 “菜单 → 场景 → 角色骨架”
  - 骨棒保持穿模可见
  - 骨棒表面不再出现随机黑块（自遮挡稳定）
  - UI 仍覆盖在最上层（不被骨棒遮挡）

## 记录（可选，但建议）

- 在 `commit_records/` 新增一份本次修复的 markdown 记录（同样用 `date` 时间戳开头、含前后对比代码块）。

