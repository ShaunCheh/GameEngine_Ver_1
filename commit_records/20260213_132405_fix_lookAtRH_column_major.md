20260213_132405_fix_lookAtRH_column_major

## 背景 / 现象

在使用相机 `viewMatrix = lookAtRH(eye, target, up)` 的流程里，出现“屏幕上看到的轴方向”和“相机计算出来的 right/up 轴”不一致的现象（例如：某些视角下鼠标上下拖拽的 pitch 看起来仍像绕固定 X 轴旋转）。

根因是 `simd_float4x4` **是 column-major 存储**，而 `lookAtRH` 的列向量构造在实现上写错了（把应当放在“行”的基向量按“列”塞进去了），导致 view 矩阵的基底被转置，进而造成投影/屏幕方向判断错位。

## 修改文件

- `GameEngine_Ver_1/SimdMath.swift`

## 修改前（错误的 column/row 布局）

```swift
// Path: GameEngine_Ver_1/SimdMath.swift
// Function: simd_float4x4.lookAtRH(eye:center:up:)
// Behavior (before):
// - 将 (s, u, -f) 直接当作矩阵的三列写入，但这对应的是“行向量形式”；
// - 在 simd_float4x4 的 column-major 布局下会等价于把基底转置，导致 view basis 错位。

static func lookAtRH(eye: SIMD3<Float>, center: SIMD3<Float>, up: SIMD3<Float>) -> simd_float4x4 {
    let f = simd_normalize(center - eye)
    let s = simd_normalize(simd_cross(f, up))
    let u = simd_cross(s, f)

    // Column-major (simd_float4x4 stores columns).
    let col0 = SIMD4<Float>(s.x, s.y, s.z, 0)
    let col1 = SIMD4<Float>(u.x, u.y, u.z, 0)
    let col2 = SIMD4<Float>(-f.x, -f.y, -f.z, 0)
    let col3 = SIMD4<Float>(
        -simd_dot(s, eye),
        -simd_dot(u, eye),
        simd_dot(f, eye),
        1
    )
    return simd_float4x4(col0, col1, col2, col3)
}
```

## 修改后（正确的 column-major lookAtRH）

```swift
// Path: GameEngine_Ver_1/SimdMath.swift
// Function: simd_float4x4.lookAtRH(eye:center:up:)
// Behavior (after):
// - 先按标准 RH lookAt 的“行”形式写出矩阵，再转成 column-major（把行转置到列）；
// - col0/1/2 的写入方式变为 (s.x,u.x,-f.x) 这种布局，匹配 simd_float4x4 的列存储。

static func lookAtRH(eye: SIMD3<Float>, center: SIMD3<Float>, up: SIMD3<Float>) -> simd_float4x4 {
    let f = simd_normalize(center - eye)
    let s = simd_normalize(simd_cross(f, up))
    let u = simd_cross(s, f)

    // Column-major (simd_float4x4 stores columns).
    // This is the column-major form of the standard RH lookAt matrix:
    //
    // [  s.x   s.y   s.z  -dot(s,eye) ]
    // [  u.x   u.y   u.z  -dot(u,eye) ]
    // [ -f.x  -f.y  -f.z   dot(f,eye) ]
    // [   0     0     0        1      ]
    //
    // Note: rows above correspond to camera basis; columns below are the transposed layout.
    let col0 = SIMD4<Float>(s.x, u.x, -f.x, 0)
    let col1 = SIMD4<Float>(s.y, u.y, -f.y, 0)
    let col2 = SIMD4<Float>(s.z, u.z, -f.z, 0)
    let col3 = SIMD4<Float>(
        -simd_dot(s, eye),
        -simd_dot(u, eye),
        simd_dot(f, eye),
        1
    )
    return simd_float4x4(col0, col1, col2, col3)
}
```

## 影响

- `lookAtRH` 生成的 viewMatrix 基底方向恢复正确，屏幕空间“水平线/垂直线”与相机的 `right/up` 一致。
- 对于“用相机的 up/right 计算 yaw/pitch”这类控制逻辑，视觉反馈不再出现“看起来像绕固定世界/物体轴旋转”的错位感。

