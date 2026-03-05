20260305_110143_fbx_phase0_binary_dom_debug_dump_and_crash_fixes

## Summary

- **目标**：开始实施 FBX 自研导入管线的 Phase 0（Binary FBX → DOM），并用目标资产 `A2/2A.fbx` 做运行时验证入口（MotionEditor DEBUG only）。
- **本次实现**：
  - 新增 `SharedHost/Importers/FBX/`：`FBXDOM` + `FBXBinaryParser` + `FBXDump`（DOM 构建与摘要打印）。
  - 在 MotionEditor 的 `tick` 中增加一次性 DEBUG 入口：尝试从 Bundle 读取 `SharedHost/Assets/Models/Raw/A2/2A.fbx`，解析并打印 `Objects/Connections` 摘要。
- **修复的问题**：
  - **编译错误**：`Ambiguous use of 'init(ascii:)'`（自定义 `UInt8.init(ascii:)` 与系统实现冲突）。
  - **编译错误**：`Unterminated string literal`（字符串插值闭包内误用转义引号）。
  - **运行时崩溃**：`Fatal error: load from misaligned raw pointer`（对 `Data` 使用未对齐的 `UnsafeRawPointer.load`）。

## 变更文件

- `GameEngine_Ver_1/SharedHost/Importers/FBX/FBXDOM.swift`（新增）
- `GameEngine_Ver_1/SharedHost/Importers/FBX/FBXBinaryParser.swift`（新增 + 多次修复）
- `GameEngine_Ver_1/SharedHost/Importers/FBX/FBXDump.swift`（新增）
- `GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift`（修改：Phase0 验证入口）

---

## 1) Phase0：新增 FBX DOM（NodeRecord 树）

### After（新增）

```swift
// Path: GameEngine_Ver_1/SharedHost/Importers/FBX/FBXDOM.swift
// Types: FBXDocument, FBXNode, FBXProperty
// Purpose: Phase0 DOM（NodeRecord 树）与基础查询（findFirst/childrenNamed）
import Foundation

struct FBXDocument: Equatable {
    var version: Int
    var nodes: [FBXNode]
    var debugName: String
}

struct FBXNode: Equatable {
    var name: String
    var properties: [FBXProperty]
    var children: [FBXNode]
}

enum FBXProperty: Equatable {
    case int16(Int16)       // 'Y'
    case int32(Int32)       // 'I'
    case int64(Int64)       // 'L'
    case float(Float)       // 'F'
    case double(Double)     // 'D'
    case bool(Bool)         // 'C'
    case string(String)     // 'S'
    case raw(Data)          // 'R'
    case arrayInt32([Int32])    // 'i'
    case arrayInt64([Int64])    // 'l'
    case arrayFloat([Float])    // 'f'
    case arrayDouble([Double])  // 'd'
    case arrayBool([Bool])      // 'b'
}
```

---

## 2) Phase0：Binary FBX 解析器（DOM 构建）+ 压缩数组明确报错

### After（新增）

```swift
// Path: GameEngine_Ver_1/SharedHost/Importers/FBX/FBXBinaryParser.swift
// Type: FBXBinaryParser
// Function: parse(_:,debugName:)
// Purpose:
// - 解析 Binary FBX（>=7400），构建 NodeRecord DOM
// - 维护 nodePath 栈，便于后续错误定位
// - Phase0 暂不支持 encoding=1 压缩数组：直接抛出带 nodePath 的错误，为 Phase0.5 准备
static func parse(_ data: Data, debugName: String = "<data>") throws -> FBXDocument {
    // ... magic/version 校验 ...
    var pathStack: [String] = []
    let nodes = try readNodeList(&r, version: version, stopAtEndOffset: nil, pathStack: &pathStack)
    return FBXDocument(version: version, nodes: nodes, debugName: debugName)
}
```

---

## 3) MotionEditor：增加 Phase0 一次性验证入口（目标资产 `A2/2A.fbx`）

### Before（HEAD）

```swift
// Path: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Function: tick(ctx:)
// Purpose: 原逻辑只加载 glb（fbx-nier）并渲染/编辑骨骼
func tick(ctx: MotionEditorHostFrameContext) -> RenderFrame {
    // ...
    lastConsumedInputSerial = ctx.rawInput.serial

    let vpRect: CGRect = {
        // ...
    }()
    // ...
}
```

### After（新增 DEBUG only）

```swift
// Path: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Function: tick(ctx:), debugDumpFbxA2Once()
// Purpose:
// - Phase0 验证：从 Bundle 读取 A2/2A.fbx → FBXBinaryParser.parse → FBXDump.printSummary
// - DEBUG only，且每次启动仅执行一次，避免刷屏/影响交互
#if DEBUG
private var didDumpFbxOnce: Bool = false
#endif

func tick(ctx: MotionEditorHostFrameContext) -> RenderFrame {
    // ...
    lastConsumedInputSerial = ctx.rawInput.serial

#if DEBUG
    if !didDumpFbxOnce {
        didDumpFbxOnce = true
        debugDumpFbxA2Once()
    }
#endif

    let vpRect: CGRect = {
        // ...
    }()
    // ...
}

#if DEBUG
private func debugDumpFbxA2Once() {
    let debugName = "A2/2A.fbx"
    let candidates: [String?] = [
        nil,
        "GameEngine_Ver_1",
        "GameEngine_Ver_1/SharedHost/Assets/Models/Raw/A2",
        "SharedHost/Assets/Models/Raw/A2",
    ]
    // ... Bundle 查找 → Data(contentsOf:) → parse → FBXDump.printSummary ...
}
#endif
```

---

## 4) 编译错误修复：`Ambiguous use of 'init(ascii:)'`

### 问题现象

新增解析器后，在 `switch` 里写 `case UInt8(ascii: "Y")` 触发编译错误：

- `Ambiguous use of 'init(ascii:)'`

### Before（第一次实现，存在冲突）

```swift
// Path: GameEngine_Ver_1/SharedHost/Importers/FBX/FBXBinaryParser.swift
// Function: readProperty(_:,nodePath:)
// Problem: 自定义 UInt8.init(ascii:) 与系统实现冲突，导致调用歧义
switch t {
case UInt8(ascii: "Y"):
    // ...
default:
    break
}

private extension UInt8 {
    init(ascii: Character) {
        self = Character(String(ascii)).asciiValue!
    }
}
```

### After（修复：用明确的 ASCII 常量，移除冲突扩展）

```swift
// Path: GameEngine_Ver_1/SharedHost/Importers/FBX/FBXBinaryParser.swift
// Function: readProperty(_:,nodePath:)
// Fix: 移除自定义 init(ascii:)，改用不歧义的 UInt8 常量表
switch t {
case ASCII.Y:
    // ...
default:
    break
}

private enum ASCII {
    static let Y: UInt8 = 0x59 // 'Y'
    static let I: UInt8 = 0x49 // 'I'
    // ...
}
```

---

## 5) 编译错误修复：`Unterminated string literal`

### 问题现象

在 MotionEditor 的 DEBUG 打印里，字符串插值闭包内误用转义引号，导致 Swift 认为字符串没有正确结束：

- `Unterminated string literal`

### Before（错误写法）

```swift
// Path: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Function: debugDumpFbxA2Once()
// Problem: 插值闭包里写了 \"<root>\"，破坏字符串解析
print("[FBXDump] NOT_FOUND \(debugName) in bundle (searched subdirectories: \(candidates.map { $0 ?? \"<root>\" }))")
```

### After（修复）

```swift
// Path: GameEngine_Ver_1/MotionEditorApp/Runtime/MotionEditorPhase1Runtime.swift
// Function: debugDumpFbxA2Once()
// Fix: 插值闭包内直接使用普通 Swift 字符串，无需转义
print("[FBXDump] NOT_FOUND \(debugName) in bundle (searched subdirectories: \(candidates.map { $0 ?? "<root>" }))")
```

---

## 6) 运行时错误修复：`load from misaligned raw pointer`

### 问题现象

运行时解析 FBX 时崩溃：

- `Swift/UnsafeRawPointer.swift: Fatal error: load from misaligned raw pointer`
- 触发点：`Reader.readI32LE()` / `Reader.readI64LE()` 等函数内部，用 `Data.withUnsafeBytes { load(fromByteOffset:as:) }` 从任意偏移读取整数。

### 根因

`Data` 的底层字节缓冲区 **不保证** 在任意 `offset` 上满足 `Int32/Int64/UInt64` 所需的对齐（4/8 字节）。`UnsafeRawPointer.load` 对未对齐地址会直接 `fatalError`。

### Before（存在未对齐 load）

```swift
// Path: GameEngine_Ver_1/SharedHost/Importers/FBX/FBXBinaryParser.swift
// Type: Reader
// Function: readI32LE()
// Problem: 使用 load(fromByteOffset:as:) 读取可能未对齐
mutating func readI32LE() throws -> Int32 {
    try require(4)
    let v: Int32 = data.withUnsafeBytes { $0.load(fromByteOffset: i, as: Int32.self) }
    i += 4
    return Int32(littleEndian: v)
}
```

### After（修复：按字节拼 little-endian，alignment-safe）

```swift
// Path: GameEngine_Ver_1/SharedHost/Importers/FBX/FBXBinaryParser.swift
// Type: Reader
// Function: readU32LE(), readI32LE(), u32LE()
// Fix: 逐字节拼装 little-endian，不依赖指针对齐
mutating func readU32LE() throws -> UInt32 {
    try require(4)
    let v = u32LE(data, i)
    i += 4
    return v
}

mutating func readI32LE() throws -> Int32 {
    let u = try readU32LE()
    return Int32(bitPattern: u)
}

private func u32LE(_ data: Data, _ offset: Int) -> UInt32 {
    let b0 = UInt32(data[offset])
    let b1 = UInt32(data[offset + 1]) << 8
    let b2 = UInt32(data[offset + 2]) << 16
    let b3 = UInt32(data[offset + 3]) << 24
    return b0 | b1 | b2 | b3
}
```

> 同类修复也应用到了数组读取（`readArrayInt32/Int64/Float/Double`），避免 `payload.withUnsafeBytes { load(...) }` 触发同样的未对齐崩溃。

---

## 验证方式（Phase0）

1. 确保 `2A.fbx` 位于 Bundle 可被找到的路径之一：\n
   - `GameEngine_Ver_1/SharedHost/Assets/Models/Raw/A2/2A.fbx`（你当前约定的来源目录）\n
2. 运行 MotionEditor（DEBUG）。首次 tick 会打印一条：\n
   - 成功示例：`[FBXDump] A2/2A.fbx version=... connections=... Geometry=... Model=... Deformer=... AnimationStack=...` \n
   - 若遇到压缩数组（encoding=1），会打印带 `nodePath` 的错误，为 Phase0.5（zlib inflate）提供定位信息。\n

