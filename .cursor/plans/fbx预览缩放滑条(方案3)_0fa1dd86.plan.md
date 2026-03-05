---
name: FBX预览缩放滑条(方案3)
overview: 在 MotionEditor 的 FBX 面板加入缩放滑条，采用方案3：ToolState 持久化 scale，UI 拖动时更新 ToolState；通过节流 commit 的 ToolEvent 将 scale 同步到 Runtime 缓存，并在渲染 `modelMatrix` 中应用对数缩放。
todos:
  - id: add-events
    content: 为 FBX 缩放新增 ToolEvent：fbxPreviewScaleCommit
    status: pending
  - id: toolstate-scale
    content: 在 MotionEditorToolState 增加 fbxPreviewScale + get/set + clamp
    status: pending
  - id: ui-ios-slider
    content: iOS FBX 面板新增 UISlider+label，做对数映射与 30Hz 节流 commit
    status: pending
  - id: ui-macos-slider
    content: macOS FBX 面板新增 NSSlider+label，做对数映射与 30Hz 节流 commit
    status: pending
  - id: runtime-apply-scale
    content: Runtime 处理 commit 事件并缓存 scale；makeFrame 中使用 T* S *T 应用缩放
    status: pending
  - id: lints-build
    content: 对修改文件跑 lints；本机 xcodebuild Debug 验证编译通过
    status: pending
isProject: false
---

## 目标

- 在 FBX 面板增加 **Scale 滑条**，控制 `.fbxTemp` 预览网格缩放。
- 采用 **方案3**：
  - ToolState 保存 scale（可被 UI 读取/显示）
  - UI 拖动时高频写 ToolState
  - UI 以 **30Hz 节流 + 松手强制一次** enqueue commit 事件
  - Runtime 收到 commit 后读取 ToolState 一次，写入本地 `fbxPreviewMeshScale`，渲染时只用本地值

## 约定（本次已选）

- **缩放范围**：对数映射 `0.01x ～ 10x`
- **commit 策略**：拖动时 30Hz 节流 commit + 松手再 commit 一次

## 需要修改的代码点

- `[GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolEvents.swift](GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolEvents.swift)`
  - 增加事件：`case fbxPreviewScaleCommit`（不带参数；Runtime commit 时 pull ToolState）
- `[GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolState.swift](GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolState.swift)`
  - 增加字段：`fbxPreviewScale: Float = 1.0`
  - 增加 API：`getFbxPreviewScale()` / `setFbxPreviewScale(_:)`（finite + clamp 到 `[0.01,10]`）
  - 可选 observer：`onFbxPreviewScaleChanged: ((Float)->Void)?`（用于 UI label 同步）
- iOS 面板 `[GameEngine_Ver_1/MotionEditorApp/UI/iOS/MotionEditorFbxImportPanelView_iOS.swift](GameEngine_Ver_1/MotionEditorApp/UI/iOS/MotionEditorFbxImportPanelView_iOS.swift)`
  - 添加 `UISlider` + `UILabel("Scale: …x")`
  - Slider 取值 `t∈[0,1]`，映射：`scale = 10^(lerp(log10(0.01), log10(10), t))`
  - `valueChanged`：
    - `tools.setFbxPreviewScale(scale)`
    - 更新 label
    - 30Hz 节流 enqueue `fbxPreviewScaleCommit`
  - `touchUpInside/Outside/Cancel`：强制 enqueue `fbxPreviewScaleCommit`
- macOS 面板 `[GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorFbxImportPanelView_macOS.swift](GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorFbxImportPanelView_macOS.swift)`
  - 添加 `NSSlider` + label，同步同一套对数映射与节流/松手 commit
- Runtime `[GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift](GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift)`
  - 增加字段：`fbxPreviewMeshScale: Float = 1.0`
  - 在 `tick(ctx:)` 的 toolEvents switch 中处理 `fbxPreviewScaleCommit`：
    - `fbxPreviewMeshScale = ctx.tools.getFbxPreviewScale()`
    - 可选日志：`[FBXScale] scale=...`
  - 在 `makeFrame(...)` 预览 item 组装 `modelMatrix` 时应用缩放：
    - 从当前的 `translation(offset - center)` 改为矩阵连乘：
      - `T(offset) * S(scale) * T(-center)`
- 数学辅助（如缺少 scale 矩阵构造）
  - 复用或在 `[GameEngine_Ver_1/SharedHost/SimdMath.swift](GameEngine_Ver_1/SharedHost/SimdMath.swift)` 增加 `simd_float4x4.scaleUniform(_:)`（或在 runtime 内局部构造）

## 测试/验收

- MotionEditor 打开 FBX 面板：拖动 Scale 滑条时，预览 `.fbxTemp` 网格应实时缩放。
- 松手后缩放值保持；再次点击 Run 不影响 scale（除非你希望 Run 重置 scale，本次默认不重置）。
- iOS/macOS 两端 UI 都能显示当前 scale 文本且可复制日志仍正常。

## 变更范围控制

- 只改 MotionEditor 侧 UI/ToolState/Runtime 与小量数学辅助；不触及渲染管线与 AssetManager 存储结构。

