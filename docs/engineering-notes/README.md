# Final Cut Pro 与 Motion 插件踩坑记录

按现象选择排查入口。每篇都记录了观察环境和验证方法，换宿主版本后可用相同条件复测。

| 现象 | 先检查什么 |
| --- | --- |
| [多帧滤镜看起来前后错了一帧](fxplug-temporal-preview.md) | 分别核对请求时间、返回时间、模型输入顺序和预览拼接。 |
| [切换预览质量、代理或导出，插件读数相同](fxplug-render-intent.md) | 对照 FxQuality、纹理尺寸和像素变换，确认读数能否唯一对应宿主操作。 |
| [拖动播放头时，滤镜仍在渲染](fcp-playhead-events.md) | 区分掠读与移动播放头，分别记录工作流扩展通知和渲染回调。 |
| [PlugInKit 已注册，FCP 没有 Extensions 菜单](fcp-workflow-extension-discovery.md) | 检查扩展声明、容器位置及系统发现日志。 |

VSR 的处理分支与代码入口见[渲染流程](../rendering.md)。
