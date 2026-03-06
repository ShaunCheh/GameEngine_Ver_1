20260306_125018_motioneditor_fbx_mesh_outline_flip_fix

## 背景 / 现象

在 MotionEditor 的 FBX 面板中点击 mesh 列表项后，会对“被选中的 mesh”绘制一层屏幕空间的高亮轮廓（outline）。

本次问题表现为：

- 列表中选中的 mesh 与场景中显示的 mesh 本身是对的
- 但 **高亮轮廓与实际 mesh 上下颠倒**（看起来像是把 mask 贴图翻转后再做边缘检测）

## 定位结论（根因）

### 关键链路

Runtime 侧对预览 mesh 与 outline 的资源选择是一致的：同一个 `e.name`、同一个 `modelMatrix`。因此**不是“选中 mesh 的索引/资源错配”**导致轮廓反向。

### 根因

根因在渲染侧 outline overlay pass 的采样坐标系不一致：

- `Outline.Mask` 是在 render-target 空间中绘制出来的（`maskTex`）
- overlay pass 用 `vertex_fullscreen` 输出的 `uv` 去采样 `maskTex` 做边缘检测
- 但 `vertex_fullscreen` 的 `uv` 与引擎整体约定的 **TopLeft（y-down）屏幕坐标体系**不一致，导致采样到的 mask 在屏幕空间发生 **V 轴翻转**，最终看起来像“轮廓与 mesh 颠倒”

## 修改内容

### 文件与函数

- 文件：`GameEngine_Ver_1/SharedHost/Rendering/Shaders.metal`
- 函数：`vertex_fullscreen(uint vid [[vertex_id]])`

### 修改前（如实代码片段）

```metal
// File: GameEngine_Ver_1/SharedHost/Rendering/Shaders.metal
// Function: vertex_fullscreen(uint vid [[vertex_id]])
// Purpose: 输出全屏三角形的位置与采样 UV，用于 outline overlay pass 采样 maskTex
vertex VertexOutFS vertex_fullscreen(uint vid [[vertex_id]])
{
    // Fullscreen triangle (no vertex buffer):
    // 0: (-1,-1) uv(0,0)
    // 1: ( 3,-1) uv(2,0)
    // 2: (-1, 3) uv(0,2)
    float2 pos;
    float2 uv;
    if (vid == 0) { pos = float2(-1.0, -1.0); uv = float2(0.0, 0.0); }
    else if (vid == 1) { pos = float2( 3.0, -1.0); uv = float2(2.0, 0.0); }
    else { pos = float2(-1.0,  3.0); uv = float2(0.0, 2.0); }

    VertexOutFS out;
    out.position = float4(pos, 0.0, 1.0);
    out.uv = uv; // 直接使用 uv 采样 maskTex
    return out;
}
```

### 修改后（如实代码片段）

```metal
// File: GameEngine_Ver_1/SharedHost/Rendering/Shaders.metal
// Function: vertex_fullscreen(uint vid [[vertex_id]])
// Purpose: 修正 outline overlay 对 maskTex 的采样坐标系，使其与 TopLeft(y-down) 屏幕约定一致
vertex VertexOutFS vertex_fullscreen(uint vid [[vertex_id]])
{
    // Fullscreen triangle (no vertex buffer):
    // 0: (-1,-1) uv(0,0)
    // 1: ( 3,-1) uv(2,0)
    // 2: (-1, 3) uv(0,2)
    float2 pos;
    float2 uv;
    if (vid == 0) { pos = float2(-1.0, -1.0); uv = float2(0.0, 0.0); }
    else if (vid == 1) { pos = float2( 3.0, -1.0); uv = float2(2.0, 0.0); }
    else { pos = float2(-1.0,  3.0); uv = float2(0.0, 2.0); }

    VertexOutFS out;
    out.position = float4(pos, 0.0, 1.0);
    // 核心修复：翻转 V 轴，避免 maskTex 在屏幕空间上下颠倒
    out.uv = float2(uv.x, 1.0 - uv.y);
    return out;
}
```

## 预期效果

- 点击 FBX 面板 mesh 列表任意项后，场景中 **outline 将与被选中 mesh 轮廓对齐**，不再发生上下颠倒。

## 备注 / 验证

- 此修复属于坐标系一致性修正：仅影响屏幕空间 outline overlay 对 `maskTex` 的采样方式，不改变 mesh 的实际渲染与变换矩阵。
- 当前环境无法直接使用 `xcodebuild`（系统提示需要完整 Xcode，命令行工具目录不足以编译工程），因此验证建议在 IDE 中直接运行 MotionEditor 并肉眼确认 outline 与 mesh 对齐。

