# VSR Temporal 渲染流程

[主滤镜](../Plugin/main.swift)在 `pluginState` 中保存帧间隔、启用的矩形坐标和处理模式。输入调度与绘制读取同一份快照，避免在一次请求中途切换模式导致帧数不匹配。

## 模式和取帧

[FramePlan](../Plugin/FramePlan.swift) 按下表顺序选择模式。预览和导出走相同的分支。

| 全局旁路 | Show frames | 请求 | 输出 |
| --- | --- | --- | --- |
| 开 | 任意 | 当前帧 | 各选区模糊、向外渐隐并叠加水印 |
| 关 | 勾选（默认） | 当前帧 | Metal 整帧复制 |
| 关 | 取消勾选 | 当前、前一、后一帧 | 按时间顺序输入模型，只回贴当前帧的选区 |

[全局旁路](../Plugin/GlobalBypass.swift)通过 Darwin 通知在同一用户、同一插件包标识符下共享状态。按钮 105 不改写各片段的 Show frames（104）。主滤镜与诊断滤镜各自同步。实例收到通知后通过 `refresh()` 翻转隐藏参数 107 请求重绘。FCP 暂停时可能延迟到下一次请求才更新画面。

[旁路画面](../Plugin/DisabledPreview.swift)以选区高度 h 为基准，框内高斯模糊的标准差为 max(1, h/6) 像素，框外在 0.5h 范围内渐隐。多个框依次合成，重叠处可能被多次模糊。

## 遮罩与坐标

[参数读取](../Plugin/MaskParameters.swift)从 Mask Count（108）获取 1–8 个矩形，缺少该参数时使用一个。首框使用已发布的 100–103，后续框使用 200–227。减少数量只改变参与处理的框数，保留其他框坐标。

[查看器控件](../Plugin/SelectionControl.swift)在 CANVAS 空间绘制和命中，写回前转换到 OBJECT 空间。[矩形几何](../Plugin/Selection.swift)限制拖动范围，按角、边、内部的顺序判断命中。`pictureInTile` 根据整图与分块边界计算画面在纹理内的位置。

## 条带修复

[Restorer.strips](../Plugin/Restorer.swift)以画面宽度的 3/16 为基准高度提取全宽条带。较高的选区会拆成多条。同一帧内完全相同的条带只推理一次，结果按各自的矩形裁切回贴。插件不跨帧缓存修复结果。

[模型转换脚本](../tools/export_sttn.py)将 640×120 的三帧条带作为输入。注意力按特征维分块计算点积，合并后统一做 softmax。最后一层保留三帧的键和值，只计算中心帧的查询并解码这一帧。Swift 从唯一输出的索引 0 读取结果。

[帧调度测试](../tests/FramePreview.swift)覆盖请求顺序和整帧复制。[修复测试](../tests/check_restoration.py)对照 PyTorch 中心帧和插件回贴结果。[模板检查](../tests/check_bypass_template.py)核对参数发布顺序、默认值和插件绑定。
