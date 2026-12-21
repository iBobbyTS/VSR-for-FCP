# VSR for Final Cut Pro

在 Final Cut Pro 查看器里框选烧录字幕，用相邻帧的信息修复背景。插件面向 Apple Silicon，使用 FxPlug 4、Metal 和 Core ML，推理在本机完成，运行时无需 Python。

当前提供可从源码构建的 **VSR Temporal (Debug)**。算法移植自 [YaoFANGUK/video-subtitle-remover](https://github.com/YaoFANGUK/video-subtitle-remover) 的 STTN_AUTO，采用三帧输入、GPU 分块计算和中心帧输出。插件只回贴矩形内的修复结果，没有自动文字检测。没有字幕的帧也会重绘选区，建议只对有字幕的片段应用效果。

## 使用

1. 按[构建与安装指南](docs/build.md)安装，在 FCP 效果浏览器的 **VSR Development** 分类中，将 **VSR Temporal (Debug)** 拖到片段上。
2. 在检查器中选中效果。新实例默认勾选 **Show frames**，此时显示完整原图，方便定位字幕。
3. 在 **Mask Count** 输入 1–8。拖角调整两条边，拖边调整一条边，拖框内平移。第一个框还可用 Left、Right、Bottom、Top 精调，纵坐标从底部起算。调低数量会隐藏多余的框并停止处理这些区域。
4. **取消勾选 Show frames** 查看修复结果。剪辑时可用 **Toggle Global Bypass** 一次暂停所有 VSR Temporal 实例的推理。旁路时选区会模糊并显示水印，再按一次恢复各片段自己的设置。

**导出前请关闭全局旁路，并逐个确认需要修复的效果已取消勾选 Show frames。** 两项设置都影响导出。暂停时切换全局旁路，当前帧可能暂时不刷新，可移动播放头检查水印是否消失。

目前主要验证了不透明 SDR 素材。跨多个条带的遮罩会增加计算量。HDR、透明素材、变速以及旧 FCP 工程重新打开后的多遮罩状态仍需验证。

## 文档与源码

- [项目文档](docs/README.md)涵盖构建、安装、验证和渲染方案。
- [工程踩坑记录](docs/engineering-notes/README.md)按故障现象整理，可供其他 FCP 和 Motion 插件开发者参考。
- [Plugin](Plugin/) 包含主滤镜、屏幕控件和 Motion 模板。[tools](tools/) 包含模型转换、性能测试与构建脚本，[tests](tests/) 包含回归测试。
- [QualityMonitor](QualityMonitor/) 用于诊断宿主行为，使用去字幕滤镜无需安装诊断工具。

## 上游与许可

| 项目 | 用途 |
| --- | --- |
| [YaoFANGUK/video-subtitle-remover @ 66241f6](https://github.com/YaoFANGUK/video-subtitle-remover/tree/66241f64c1be5ea6673bb33d10862324258e97ad) | STTN_AUTO 生成器、权重与回归样片。构建时单独检出。 |
| [iBobbyTS/AnyUpright](https://github.com/iBobbyTS/AnyUpright) | FxPlug 工程、Motion 模板发布和查看器交互参考。构建无需检出。 |

本项目采用混合许可：独立的 FxPlug 插件封装采用 [MITNC-1.0](LICENSE)；STTN_AUTO 的移植、推理与模型转换等上游衍生部分继续采用 [Apache License 2.0](LICENSES/Apache-2.0.txt)；其余原创代码与文档采用 [MIT License](LICENSES/MIT-iBobbyTS.txt)。具体范围见[第三方声明](THIRD_PARTY_NOTICES.md)。

本仓库不随源码提供模型权重、样片或 Apple SDK。分发包含转换后模型的应用前，需另行核实权重和第三方组件的再分发条件。
