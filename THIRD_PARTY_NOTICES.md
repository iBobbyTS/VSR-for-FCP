# 第三方与许可范围

本项目是混合许可仓库。根 [LICENSE](LICENSE) 的 MITNC-1.0 仅适用于下面列出的独立 FxPlug 封装；它不覆盖上游衍生代码或本仓库其余原创代码。

## MITNC-1.0：独立 FxPlug 封装

以下由 iBobby 独立编写的 FxPlug 宿主集成、界面、参数与选区封装采用 [MITNC-1.0](LICENSE)：

- `Plugin/main.swift`
- `Plugin/Bridge.h`
- `Plugin/Info.plist`
- `Plugin/Selection.swift`
- `Plugin/SelectionControl.swift`
- `Plugin/Selection.metal`
- `Plugin/MaskParameters.swift`
- `Plugin/GlobalBypass.swift`
- `Plugin/FramePlan.swift`
- `Plugin/DisabledPreview.swift`
- `Plugin/VSR Temporal (Debug).moef`
- `QualityMonitor/**`

## Apache-2.0：STTN_AUTO 上游与衍生部分

[YaoFANGUK/video-subtitle-remover](https://github.com/YaoFANGUK/video-subtitle-remover/tree/66241f64c1be5ea6673bb33d10862324258e97ad) 在提交 `66241f64c1be5ea6673bb33d10862324258e97ad` 的代码采用 Apache License 2.0。STTN_AUTO 的移植、GPU 分块推理、中心帧输出、模型转换，以及从上述上游代码复制或改写的其他部分继续采用 Apache-2.0，包括 `Plugin/Restorer.swift` 和 `tools/export_sttn.py`。完整许可文本见 `LICENSES/Apache-2.0.txt`。

这些部分已经针对 Core ML 和 FxPlug 做过修改。本仓库不随源码提供上游模型权重、样片或 Apple SDK；分发转换后的模型前仍需核实权重及第三方组件的再分发条件。

## 其他原创代码

未被上述 MITNC-1.0 范围或上游许可覆盖的原创代码和文档继续采用 MIT License。原 MIT 许可文本保存在 `LICENSES/MIT-iBobbyTS.txt`。
