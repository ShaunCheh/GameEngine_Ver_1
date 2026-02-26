---
name: alpha_miss_pick_id
overview: 将 GPU picking 的“miss=RGB为0”改为“miss=Alpha为0”，从根因上去掉 packed 的 +1/-1 偏移，让 HUD/日志里的 jointIndex 与 packed 口径一致、可直观看出鼠标指针命中的是哪根骨骼。
todos:
  - id: update-id-encode
    content: 在 `Renderer.swift` picking pass 的 `idColor` 中去掉 packed 的 `+1`，改为直接 24-bit packed。
    status: pending
  - id: alpha-hit-detect
    content: 在 `Renderer.swift` readback 读回 RGBA，使用 alpha!=0 判定命中；解码与 3×3 直方图移除 `-1`。
    status: pending
  - id: result-struct-hud
    content: 扩展 `RenderPickResult` 携带 alpha/packed，并更新 `SceneStackGameInstance.swift` 的 Pick HUD 解码与显示口径。
    status: pending
  - id: verify
    content: 用 HUD 复测：空白 miss、joint=0、以及截图场景，确认不再出现 packed/chosen 差 1。
    status: pending
isProject: false
---

## 目标

- 让 pick ID 编码/解码不再依赖 `+1/-1` 偏移（避免图里“packed=137 但 chosen=136”的口径错位）。
- 用 **alpha** 区分 miss/hit：`clearColor.a=0` 表示 miss；命中像素 `fragment_main` 输出 `a=1`。
- HUD 同时展示 top-left 与 metal-flipped 两套采样的 **RGBA**（至少 A + packed），从而直观看出是否存在坐标约定/遮挡等问题。

## 现状定位（关键点）

- 编码端在 `Renderer.drawFrame` 的 picking pass 内部函数 `idColor(itemIndex:jointIndex:)` 里把 packed 做了 `UInt32(1) + (ii<<12) | ji`（见 `GameEngine_Ver_1/Rendering/Renderer.swift`）。
- 解码端在 readback completion handler 里对 `packed` 做了 `let v = packed - 1` 再拆 item/joint（同文件）。
- 当前 readback 只读 RGB，不读 alpha（`readPacked(...)` 只取 `p[0..2]`）。
- `Shaders.metal` 的 `fragment_main` 固定输出 `float4(in.color, 1.0)`，天然满足命中像素 alpha=1（`GameEngine_Ver_1/Rendering/Shaders.metal`）。

## 设计决策

- **ID 编码**：`packed24 = (itemIndex & 0xFFF) << 12 | (jointIndex & 0xFFF)`（不再 +1）。
- **命中判定**：读回 RGBA8，只有当 `a != 0` 才认为命中；此时使用 RGB 解码 packed。
- **packed=0 的合法性**：允许（例如 item=0,joint=0），依赖 alpha 来区分 miss/hit。
- **选用 Y 约定**：`packedChosen` 继续使用 yTop（top-left 纹理空间）；yMetal 仅作为 HUD/日志对照，不参与选择。

## 需要修改的文件

- `GameEngine_Ver_1/Rendering/Renderer.swift`
  - picking pass：修改 `idColor` 的 packed 计算，去掉 `+1`。
  - readback：新增 `readRGBA(...)` 或在现有函数里同时返回 `packed24` 与 `alpha`。
  - 命中判定：改为 `if alphaChosen == 0 { return }`。
  - 解码：移除 `packed - 1`，直接：
    - `itemIndex = (packed >> 12) & 0xFFF`
    - `jointIndex = packed & 0xFFF`
  - 邻域直方图：同样移除 `-1`，并且只统计 `alpha!=0` 的像素。
  - `RenderPickResult`：补充 alpha 字段（例如 `alphaTopLeft/alphaMetalFlipped/alphaChosen`），并把 `packedTopLeft/packedMetalFlipped/packedChosen` 的语义更新为“无偏移的 packed24”。
- `GameEngine_Ver_1/Runtime/SceneStackGameInstance.swift`
  - Pick HUD：`decodeJoint` 改为先看 alpha，再 `packed & 0xFFF`；并在文本里显示 `alpha` 与 `packed`（避免再出现“packed 与 chosen 差 1”的误解）。

## 验证步骤（不依赖新工具）

- **零号 joint 验证**：将鼠标移到应当能命中 joint=0 的区域（或用日志确认），确保 `packed=0` 仍能命中（alpha=255），HUD 显示 `chosen=0`。
- **miss 验证**：移到空白区域，HUD 应显示 `alpha=0` 且 hover/click 为 none（或 chosen 不更新）。
- **一致性验证**：重复你截图场景，HUD 中 `packed(top)` 与 `chosen`（jointIndex）应当一致（不再差 1）。

## 回滚策略

- 若出现误判 miss/hit：暂时保留旧 `+1/-1` 分支作为 DEBUG fallback（仅在 DEBUG 编译下），便于快速对照两种解码结果定位问题。

