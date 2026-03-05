# 20260305_152335_motioneditor_fbx_preview_scale_slider_scheme3

## 目的

FBX 文件中的网格预览需要支持缩放。基于当前架构（**原生面板 UI → ToolState → ToolEvent → Runtime → RenderItem.modelMatrix**），实现一个在 FBX 面板内可拖动的滑动条来控制缩放。

本次采用 **方案 3**：

- **ToolState 持久化参数**：`fbxPreviewScale`
- **UI 高/中频写 ToolState**：拖动时更新 scale + UI 文本
- **ToolEvent 低频 commit**：拖动时 30Hz 节流 enqueue commit，松手再强制 enqueue 一次 commit
- **Runtime 缓存热路径值**：收到 commit 后把 scale 同步到本地变量，渲染时只用本地值，避免每帧 pull ToolState（锁）

缩放范围采用对数映射：**0.01x ～ 10x**。

---

## 修改文件

- `GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolEvents.swift`
- `GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolState.swift`
- `GameEngine_Ver_1/MotionEditorApp/UI/iOS/MotionEditorFbxImportPanelView_iOS.swift`
- `GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorFbxImportPanelView_macOS.swift`
- `GameEngine_Ver_1/SharedHost/SimdMath.swift`
- `GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift`

---

## 详细修改（前/后对照）

### 1) 新增 ToolEvent：缩放 commit

#### Before

```swift
// Path: GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolEvents.swift
// Type: MotionEditorToolEvent
// Purpose: FBX 面板仅支持 Run/Clear
enum MotionEditorToolEvent: Equatable {
    case gizmoSliderBegan(axis: MotionEditorGizmoAxis)
    case gizmoSliderChanged(axis: MotionEditorGizmoAxis, valueDeg: Float)
    case gizmoSliderEnded(axis: MotionEditorGizmoAxis)

    case fbxImportRunA2_2A
    case fbxImportClearLog
}
```

#### After

```swift
// Path: GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolEvents.swift
// Type: MotionEditorToolEvent
// Purpose: 方案3：用 commit 事件驱动 Runtime 同步 ToolState 的 scale（避免每帧 pull）
enum MotionEditorToolEvent: Equatable {
    case gizmoSliderBegan(axis: MotionEditorGizmoAxis)
    case gizmoSliderChanged(axis: MotionEditorGizmoAxis, valueDeg: Float)
    case gizmoSliderEnded(axis: MotionEditorGizmoAxis)

    case fbxImportRunA2_2A
    case fbxImportClearLog
    /// Commit the current FBX preview scale from `MotionEditorToolState` to Runtime cache.
    case fbxPreviewScaleCommit
}
```

---

### 2) ToolState：增加 fbxPreviewScale（持久化参数 + observer）

#### Before

```swift
// Path: GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolState.swift
// Type: MotionEditorToolState
// Purpose: ToolState 无 FBX 预览缩放参数
final class MotionEditorToolState {
    private let lock = NSLock()
    private var queue: [MotionEditorToolEvent] = []

    // FBX import logs ...
    var onFbxImportLogTextChanged: ((String) -> Void)?
}
```

#### After

```swift
// Path: GameEngine_Ver_1/MotionEditorApp/Tools/MotionEditorToolState.swift
// Functions: getFbxPreviewScale(), setFbxPreviewScale(_:)
// Purpose:
// - 方案3：scale 存在 ToolState（可用于 UI 显示/未来持久化），但渲染热路径走 Runtime cache
final class MotionEditorToolState {
    private let lock = NSLock()
    private var queue: [MotionEditorToolEvent] = []

    // MARK: - FBX preview parameters
    private var fbxPreviewScale: Float = 1.0

    var onFbxPreviewScaleChanged: ((Float) -> Void)?

    func getFbxPreviewScale() -> Float {
        lock.lock(); defer { lock.unlock() }
        return fbxPreviewScale
    }

    func setFbxPreviewScale(_ scale: Float) {
        let clamped: Float = {
            let s = scale.isFinite ? scale : fbxPreviewScale
            return min(10.0, max(0.01, s))
        }()

        let changed: Bool = {
            lock.lock(); defer { lock.unlock() }
            if abs(fbxPreviewScale - clamped) < 1e-4 { return false }
            fbxPreviewScale = clamped
            return true
        }()
        if changed { onFbxPreviewScaleChanged?(clamped) }
    }
}
```

---

### 3) iOS：FBX 面板新增 UISlider（对数映射 + 30Hz 节流 commit + 松手 commit）

#### Before

```swift
// Path: GameEngine_Ver_1/MotionEditorApp/UI/iOS/MotionEditorFbxImportPanelView_iOS.swift
// Function: buildUI()
// Purpose: 面板只有按钮行与日志视图
let row = UIStackView(arrangedSubviews: [btnRun, btnClear, btnCopy, btnClose])
// ...
let stack = UIStackView(arrangedSubviews: [title, row, statusLabel, textView])
```

#### After

```swift
// Path: GameEngine_Ver_1/MotionEditorApp/UI/iOS/MotionEditorFbxImportPanelView_iOS.swift
// Functions: onScaleChanged(), onScaleCommit()
// Purpose:
// - 滑条 t∈[0,1] → scale∈[0.01,10]（对数映射）写入 ToolState
// - 30Hz 节流 enqueue commit；松手再 enqueue 一次 commit
scaleLabel.text = "Scale: 1.00x"
scaleSlider.minimumValue = 0
scaleSlider.maximumValue = 1
scaleSlider.isContinuous = true
scaleSlider.addTarget(self, action: #selector(onScaleChanged), for: .valueChanged)
scaleSlider.addTarget(self, action: #selector(onScaleCommit), for: [.touchUpInside, .touchUpOutside, .touchCancel])

let scaleRow = UIStackView(arrangedSubviews: [scaleLabel, scaleSlider])
// ...
let stack = UIStackView(arrangedSubviews: [title, row, scaleRow, statusLabel, textView])
```

---

### 4) macOS：FBX 面板新增 NSSlider（对数映射 + 30Hz 节流 commit + mouseUp commit）

#### After（关键点：捕获 mouseUp）

```swift
// Path: GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorFbxImportPanelView_macOS.swift
// Type: FbxScaleSlider
// Purpose: 方案3要求“松手强制 commit”，macOS 侧通过覆盖 mouseUp 触发
private final class FbxScaleSlider: NSSlider {
    var onMouseUp: (() -> Void)?
    override func mouseUp(with event: NSEvent) {
        super.mouseUp(with: event)
        onMouseUp?()
    }
}
```

---

### 5) Runtime：处理 commit 并应用缩放到 modelMatrix（围绕 recenter 中心缩放）

#### Before

```swift
// Path: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Function: makeFrame(...)
// Purpose: 预览网格只有平移，不支持缩放
let m = simd_float4x4.translation(offset - fbxPreviewMeshCenter)
RenderItem(modelMatrix: m, ...)
```

#### After

```swift
// Path: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Functions: tick(ctx:), makeFrame(...)
// Purpose:
// - commit 时：Runtime 从 ToolState pull 一次 scale 并缓存
// - 渲染时：使用 T(offset) * S(scale) * T(-center) 围绕中心缩放
case .fbxPreviewScaleCommit:
    fbxPreviewMeshScale = ctx.tools.getFbxPreviewScale()

let s = simd_float4x4.scaleUniform(fbxPreviewMeshScale)
let t0 = simd_float4x4.translation(-fbxPreviewMeshCenter)
let t1 = simd_float4x4.translation(offset)
let m = t1 * s * t0
```

---

### 6) 数学辅助：增加 uniform scale 矩阵

#### After

```swift
// Path: GameEngine_Ver_1/SharedHost/SimdMath.swift
// Function: simd_float4x4.scaleUniform(_:)
// Purpose: 生成列主序 uniform scale 变换矩阵，供 modelMatrix 连乘使用
static func scaleUniform(_ s: Float) -> simd_float4x4 {
    let ss = s.isFinite ? s : 1.0
    let col0 = SIMD4<Float>(ss, 0, 0, 0)
    let col1 = SIMD4<Float>(0, ss, 0, 0)
    let col2 = SIMD4<Float>(0, 0, ss, 0)
    let col3 = SIMD4<Float>(0, 0, 0, 1)
    return simd_float4x4(col0, col1, col2, col3)
}
```

---

## 验收方式

1. MotionEditor 打开 FBX 面板，点击 Run 生成预览网格。\n2. 拖动 Scale 滑条：预览网格应实时缩放。\n3. 松手后缩放值保持不变；再次 Run 不应重置 scale。\n\n---\n\n## 备注\n\n- 本次修改不提交（仅工作区变更）。\n- 方案3的关键点是：**scale 存 ToolState，但渲染热路径用 Runtime cache**。\n
