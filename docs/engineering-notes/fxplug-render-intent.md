# FxPlug 的渲染质量、图像尺寸与请求用途

Last updated: 2026-12-12 13:10 America/Edmonton

Reference commit: b549281ef45c7b4c33462fb5ad3b510fe3449763

Observed versions: Final Cut Pro 13.0、Motion 7.0、FxPlug 4.3.4、macOS 27.0.1、Apple M4 Max

**决定是否跳过昂贵处理时，不能把质量等级、像素缩放或纹理尺寸当作导出标志。** 在这组宿主和素材上，查看器与导出给出了相同的读数。参考提交标识基础工程，观测来自之后的本机实验。

## 分清三个层次

| 层次 | 可以验证 | 无法单独推出 |
|---|---|---|
| 查看器 | 菜单选中的播放质量、原始或代理媒体策略 | 当前回调服务于查看器、缩略图或共享任务 |
| 状态收集 | [pluginState](https://developer.apple.com/documentation/professional_video_applications/fxtileableeffect/pluginstate%28_%3Aat%3Aquality%3A%29) 的时间、请求质量、效果参数 | 用户正在操作什么、是否最终输出 |
| 渲染 | 输入与输出各自的整图边界、分块、变换和 GPU 资源 | 磁盘文件的编码尺寸、媒体来源、全局渲染模式 |

[Apple 的优化说明](https://developer.apple.com/documentation/professional-video-applications/optimizing-fxplug-plug-ins)说 Better Performance 和缩略图等缩放信息会体现在像素变换里。文档没有给出从矩阵反查菜单的规则，也没有承诺切换菜单后每个效果都收到不同的矩阵。没有观察到变化时，还要区分宿主是否重新请求了该帧。

按 SDK 的 `FxImageTile.h`，在源与目标上分别计算 `imagePixelBounds` 的宽高（右减左、上减下），并另记 `tilePixelBounds` 和 Metal 纹理宽高。纹理可能含留边。申请完整缓冲区只限制分块，不能强制原始解码尺寸。对仅支持缩放和平移的效果，可记录矩阵对角元绝对值。遇到旋转或透视时，应当按矩阵变换坐标，不能沿用这个简化。像素坐标经逆变换得到的是理想画面空间，不能据此反算代理文件尺寸。

## 复现和反例

1. 先按 [Apple 的测试方法](https://developer.apple.com/documentation/professional-video-applications/testing-fxplug-plug-ins)在 Motion 切换分辨率。独立 3840×2160 模板的整图尺寸和两轴比例实测如下。

   | 请求 | 输入和输出 | 每轴比例 |
   |---|---|---|
   | 最高 | 3840×2160 | 1.0000 |
   | 一半 | 1920×1080 | 0.5000 |
   | 四分之一 | 960×540 | 0.2500 |
   | 同一时刻的小图请求 | 112×64 | 0.0292 |

2. 在 FCP 建立 1080p、23.98 fps 时间线，使用 2560×1080 宽画幅素材，固定片段、播放头、空间符合和效果顺序。记录菜单截图与同帧的诊断叠字。用 Proxy Only 排除 Proxy Preferred 在代理缺失时的回落。媒体选择与播放质量是[两个不同的控制项](https://support.apple.com/guide/final-cut-pro/ver2fd7a8b94/mac)。
3. 本次 Better Quality 配合 Optimized/Original、Proxy Only 以及用户提供的导出静帧，均显示 MEDIUM。输入和输出的整图与纹理均为 2560×1080，X、Y 均为 0.5000。用户另报告正常播放、暂停、导出都为 MEDIUM，切换两种查看器质量也没能区分。导出静帧能证明最终像素含该读数，不能证明导出时新执行了回调。
4. 若需追踪物理尺寸来源，再交叉测试同素材不同项目、同项目不同模板、代理开关、额外变换。逐次记录项目帧率、时间、源与目标、进程及调用次数。当前结果无法证明素材或画布哪一方构成尺寸上限，也不能证明 0.5 来自模板高度或代理被重新采样。

## 实现边界

[状态收集和实际绘制分离](https://developer.apple.com/documentation/professional-video-applications/communicating-with-the-plug-in-state)，[宿主可以交错处理多个帧](https://developer.apple.com/documentation/professional-video-applications/thread-safety-in-plug-ins)。将用户明确选择的处理状态写入一次请求的不可变快照，取帧和绘制复用该快照。用途不明时保留正常处理。判断交互事件的局限见[播放头通知](fcp-playhead-events.md)。

## Previous Wrong Attempts

- 把 HIGH 留给正式输出、LOW 和 MEDIUM 全部旁路。实际导出也显示 MEDIUM，会把需要修复的画面放过。
- 把等比缩小标成 Better Performance。在明确勾选 Better Quality 时同样触发。Motion 的半尺寸测试只能验证矩阵读取。
- 看到代理切换后整图尺寸相同就改查纹理。该样本的两种尺寸都没变，不能由此认定代理未生效。
- 用连续请求或帧间隔判断播放。导出也可连续取帧，异步调度还会改变到达顺序。此方案在设计评估时排除，未实测分类准确率。
