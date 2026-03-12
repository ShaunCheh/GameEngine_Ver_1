# 20260312_121538_macos_log_panel_base_class_phase1

## 背景

这次记录对应的是 `日志搜索方案B` 的阶段1实施。

这一阶段没有直接加搜索框，而是先处理根因：把 `macOS` 下 `GLB/FBX` 两个面板里重复的 `mesh + log` 公共骨架抽成一层共享基类。这样后续再加 `NSSearchField + 匹配数 + 高亮` 时，不会在两个面板里各写一套。

## 时间戳来源

```bash
# 文件路径: system date
# 函数: shell command
# 作用: 生成本次 commit record 的时间戳前缀
date +"%Y%m%d_%H%M%S"
```

执行结果：`20260312_121538`

## 涉及文件

- `GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorSearchablePreviewPanelBase_macOS.swift`（新文件）
- `GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorGlbPanelView_macOS.swift`
- `GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorFbxImportPanelView_macOS.swift`

## 修改前的核心问题

修改前的主要问题不是“少一个搜索框”，而是 `GLB/FBX` 两个面板都各自持有完整的公共壳层：

1. 都自己维护 `NSVisualEffectView` 外壳。
2. 都自己维护 `Clear / Copy All / Close` 按钮行。
3. 都自己维护 `mesh table + log text + VerticalSplitContainerView_macOS`。
4. 都自己绑定 `log / meshList / selectedMesh` 的 source-specific callback。

如果直接在这个结构上加搜索框，后续的搜索 UI、高亮、滚动策略、匹配数统计都会复制两份。

## 修改1：新增 `MotionEditorSearchablePreviewPanelBase_macOS`

### 修改前

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorSearchablePreviewPanelBase_macOS.swift
// 函数: N/A（修改前不存在）
// 作用: 修改前没有共享基类，GLB/FBX 各自重复实现 mesh/log 面板骨架
// 该文件在修改前不存在。
```

### 修改后

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorSearchablePreviewPanelBase_macOS.swift
// 函数: init(tools:previewSource:) / installCommonUI(...) / bindSharedPreviewObservers()
// 作用: 新增 macOS 公共预览面板基类，统一收敛 HUD、按钮区、mesh/log split，以及按 source 绑定共享回调
class MotionEditorSearchablePreviewPanelBase_macOS: NSView, NSTableViewDataSource, NSTableViewDelegate {
    let tools: MotionEditorToolState
    let previewSource: MotionEditorToolState.PreviewSource

    var onRequestClose: (() -> Void)?

    let statusLabel = NSTextField(labelWithString: "")
    let textView = NSTextView()
    let scrollView = NSScrollView()
    let meshTableView = NSTableView()
    let meshScrollView = NSScrollView()
    let splitView = VerticalSplitContainerView_macOS()

    init(
        tools: MotionEditorToolState,
        previewSource: MotionEditorToolState.PreviewSource
    ) {
        self.tools = tools
        self.previewSource = previewSource
        super.init(frame: .zero)
        wantsLayer = true
    }

    final func installCommonUI(
        title: String,
        initialStatusText: String = " ",
        actionButtonPrefixViews: [NSView] = [],
        contentViewsBeforeStatus: [NSView] = []
    ) {
        buildCommonUI(
            title: title,
            actionButtonPrefixViews: actionButtonPrefixViews,
            contentViewsBeforeStatus: contentViewsBeforeStatus
        )
        bindSharedPreviewObservers()
        reloadSharedPreviewState()
        statusLabel.stringValue = initialStatusText
    }

    private func bindSharedPreviewObservers() {
        switch previewSource {
        case .glb:
            tools.onGlbPreviewLogTextChanged = { [weak self] text in
                DispatchQueue.main.async { self?.setLogText(text) }
            }
            tools.onGlbPreviewMeshListChanged = { [weak self] list in
                DispatchQueue.main.async {
                    self?.meshTableView.reloadData()
                    self?.syncMeshSelectionUI()
                }
            }
        case .fbx:
            tools.onFbxImportLogTextChanged = { [weak self] text in
                DispatchQueue.main.async { self?.setLogText(text) }
            }
            tools.onFbxPreviewMeshListChanged = { [weak self] list in
                DispatchQueue.main.async {
                    self?.meshTableView.reloadData()
                    self?.syncMeshSelectionUI()
                }
            }
        }
    }
}
```

### 说明

这一层解决的是“公共骨架没有抽象”的问题，而不是只做一次机械搬运。阶段1之后，`GLB/FBX` 面板公共部分已经有统一承载点，后续搜索能力就可以直接落在这层。

## 修改2：`MotionEditorGlbPanelView_macOS` 改成继承公共基类

### 修改前

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorGlbPanelView_macOS.swift
// 函数: init(tools:) / buildUI()
// 作用: 修改前 GLB 面板自己持有完整 mesh/log 壳层，并自己绑定所有共享 observer
final class MotionEditorGlbPanelView_macOS: NSView, NSTableViewDataSource, NSTableViewDelegate {
    private let tools: MotionEditorToolState

    var onRequestClose: (() -> Void)?

    private let statusLabel = NSTextField(labelWithString: "")
    private let textView = NSTextView()
    private let scrollView = NSScrollView()
    private let meshTableView = NSTableView()
    private let meshScrollView = NSScrollView()
    private var meshList: [MotionEditorToolState.PreviewMeshListItem] = []
    private var selectedMeshResource: RenderMeshResource? = nil
    private var lastScrollWidth: CGFloat = -1

    init(tools: MotionEditorToolState) {
        self.tools = tools
        super.init(frame: .zero)
        wantsLayer = true
        buildUI()

        tools.onGlbPreviewLogTextChanged = { [weak self] text in
            DispatchQueue.main.async {
                self?.setLogText(text)
            }
        }
        tools.onGlbPreviewMeshListChanged = { [weak self] list in
            DispatchQueue.main.async {
                self?.meshList = list
                self?.meshTableView.reloadData()
                self?.syncMeshSelectionUI()
            }
        }

        setLogText(tools.getPreviewLogText(source: .glb))
        meshList = tools.getPreviewMeshList(source: .glb)
        meshTableView.reloadData()
    }
}
```

### 修改后

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorGlbPanelView_macOS.swift
// 函数: init(tools:)
// 作用: 修改后 GLB 面板只保留 source 语义和自身标题/状态文案，公共壳层全部交给基类
final class MotionEditorGlbPanelView_macOS: MotionEditorSearchablePreviewPanelBase_macOS {
    init(tools: MotionEditorToolState) {
        super.init(tools: tools, previewSource: .glb)
        installCommonUI(
            title: "GLB",
            initialStatusText: "GLB character overview."
        )
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}
```

### 说明

`GLB` 面板现在被压缩成一个很薄的子类，后续如果把搜索框加到基类里，`GLB` 不需要再单独接一次。

## 修改3：`MotionEditorFbxImportPanelView_macOS` 只保留 FBX 专属控件

### 修改前

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorFbxImportPanelView_macOS.swift
// 函数: init(tools:) / buildUI()
// 作用: 修改前 FBX 面板同时承担公共壳层和 FBX 专属控件，类职责混在一起
final class MotionEditorFbxImportPanelView_macOS: NSView, NSTableViewDataSource, NSTableViewDelegate {
    private let tools: MotionEditorToolState

    var onRequestClose: (() -> Void)?

    private let statusLabel = NSTextField(labelWithString: "")
    private let scaleLabel = NSTextField(labelWithString: "")
    private let textView = NSTextView()
    private let scrollView = NSScrollView()
    private let meshTableView = NSTableView()
    private let meshScrollView = NSScrollView()
    private var meshList: [MotionEditorToolState.PreviewMeshListItem] = []
    private var selectedMeshResource: RenderMeshResource? = nil
    private var lastScrollWidth: CGFloat = -1
    private var lastScaleCommitTs: CFAbsoluteTime = 0

    init(tools: MotionEditorToolState) {
        self.tools = tools
        super.init(frame: .zero)
        wantsLayer = true
        buildUI()

        tools.onFbxImportLogTextChanged = { [weak self] text in
            DispatchQueue.main.async {
                self?.setLogText(text)
            }
        }
        tools.onFbxPreviewMeshListChanged = { [weak self] list in
            DispatchQueue.main.async {
                self?.meshList = list
                self?.meshTableView.reloadData()
                self?.syncMeshSelectionUI()
            }
        }

        setLogText(tools.getPreviewLogText(source: .fbx))
        meshList = tools.getPreviewMeshList(source: .fbx)
        meshTableView.reloadData()
    }

    private func buildUI() {
        let btnRun = makeButton(title: "Run (2A.fbx)", action: #selector(onRunClicked))
        let btnClear = makeButton(title: "Clear", action: #selector(onClearClicked))
        let btnCopy = makeButton(title: "Copy All", action: #selector(onCopyClicked))
        let btnClose = makeButton(title: "Close", action: #selector(onCloseClicked))

        let row = NSStackView(views: [btnRun, btnClear, btnCopy, btnClose])
        // ... 这里继续堆叠 scale/toggle/displayHint/status/mesh/log 的全部布局 ...
    }
}
```

### 修改后

```swift
// 文件路径: GameEngine_Ver_1/MotionEditorApp/UI/macOS/MotionEditorFbxImportPanelView_macOS.swift
// 函数: init(tools:) / configureControls() / bindFbxSpecificObservers()
// 作用: 修改后 FBX 面板只保留 Run、Scale、Toggle 等 source 专属行为，公共壳层交给基类
final class MotionEditorFbxImportPanelView_macOS: MotionEditorSearchablePreviewPanelBase_macOS {
    private let scaleLabel = NSTextField(labelWithString: "")
    private var lastScaleCommitTs: CFAbsoluteTime = 0

    private let skinnedCheck = NSButton(checkboxWithTitle: "Skinned Preview", target: nil, action: nil)
    private let skeletonEditableCheck = NSButton(checkboxWithTitle: "Skeleton Editable", target: nil, action: nil)
    private let testPoseCheck = NSButton(checkboxWithTitle: "Test Pose (auto rotate)", target: nil, action: nil)

    init(tools: MotionEditorToolState) {
        super.init(tools: tools, previewSource: .fbx)
        configureControls()
        installCommonUI(
            title: "FBX Import",
            actionButtonPrefixViews: [
                makeActionButton(title: "Run (2A.fbx)", action: #selector(onRunClicked))
            ],
            contentViewsBeforeStatus: [
                makeScaleRow(),
                makeToggleStack(),
                makeDisplayHintLabel(),
            ]
        )
        bindFbxSpecificObservers()
        setScaleUI(scale: tools.getFbxPreviewScale(), setSlider: true)
        setSkinnedUI(on: tools.getFbxPreviewSkinnedEnabled())
        setSkeletonEditableUI(on: tools.getFbxPreviewSkeletonEditableEnabled())
        setTestPoseUI(on: tools.getFbxPreviewAutoTestPoseEnabled())
    }

    private func configureControls() {
        scaleSlider.isContinuous = true
        scaleSlider.target = self
        scaleSlider.action = #selector(onScaleChanged)
        skinnedCheck.target = self
        skinnedCheck.action = #selector(onSkinnedToggled)
        skeletonEditableCheck.target = self
        skeletonEditableCheck.action = #selector(onSkeletonEditableToggled)
        testPoseCheck.target = self
        testPoseCheck.action = #selector(onTestPoseToggled)
    }

    private func bindFbxSpecificObservers() {
        tools.onFbxPreviewScaleChanged = { [weak self] scale in
            DispatchQueue.main.async {
                self?.setScaleUI(scale: scale, setSlider: true)
            }
        }
        tools.onFbxPreviewSkinnedEnabledChanged = { [weak self] on in
            DispatchQueue.main.async {
                self?.setSkinnedUI(on: on)
            }
        }
    }
}
```

### 说明

这里的关键不是“把代码移动一下”，而是明确职责边界：

- 基类负责 `mesh/log` 公共展示壳层。
- `FBX` 子类只负责 `Run / Scale / Toggle / 状态同步` 这类 source 专属行为。

这样后面加搜索时，`FBX` 不会再重复维护一整套日志区域。

## 验证

### Lint

```text
// 文件路径: IDE diagnostics
// 函数: ReadLints
// 作用: 检查本次新增/修改的 3 个 macOS Swift 文件是否引入新的诊断错误
No linter errors found.
```

### Swift 静态检查

```bash
# 文件路径: xcrun swiftc
# 函数: shell command
# 作用: 对全仓库 Swift 文件做 typecheck，确认阶段1没有引入新的编译问题
python3 - <<'PY'
from pathlib import Path
import subprocess
root = Path('/Users/shaun/Library/Mobile Documents/com~apple~CloudDocs/Develop/GameEngine_Ver_1/GameEngine_Ver_1')
files = sorted(str(p) for p in root.rglob('*.swift'))
cmd = ['xcrun', 'swiftc', '-typecheck', *files]
proc = subprocess.run(cmd, capture_output=True, text=True)
print(proc.stdout)
print(proc.stderr)
raise SystemExit(proc.returncode)
PY
```

结果说明：

- 这次新增/修改的 `3` 个文件没有出现新的 lint 问题。
- `swiftc -typecheck` 仍然停在仓库里已有的 `GameEngine_Ver_1/SharedHost/Rendering/Renderer.swift` 相关错误。
- 本次阶段1改动面没有新增新的静态检查错误。

## 阶段1结论

阶段1完成后，`macOS` 下 `GLB/FBX` 日志面板已经具备统一承载点：

1. 公共 `mesh/log` 骨架已收敛到 `MotionEditorSearchablePreviewPanelBase_macOS`。
2. `GLB` 子类已经变成轻量壳层。
3. `FBX` 子类已经只保留 source 专属控件和行为。

后续阶段再实现搜索框、匹配数和高亮时，可以直接落在这个新基类里，而不需要再在两个面板里各实现一套。
