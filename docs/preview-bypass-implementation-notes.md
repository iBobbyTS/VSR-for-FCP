# VSR 剪辑旁路实验与全局开关决策

2026-12-12 · Final Cut Pro 13.0、Motion 7.0、FxPlug 4.3.4、macOS 27.0.1、Xcode 27.1、M4 Max 36 GiB

**停止深入自动识别预览状态。下一步验证显式全局旁路。** 当前去字幕滤镜只有单实例 Show frames。全局开关尚未实现，以下验收条件也尚未通过。仅接受 FCP 自身自动后台渲染，不引入修复帧缓存、磁盘缓存或 Analyze 流程。保留诊断工具供复查，本轮不卸载也不接入去字幕路径。

基线为 `b549281ef45c7b4c33462fb5ad3b510fe3449763`。它包含去字幕原型、模型工具与单实例预览。QualityMonitor、观察器和相关测试来自之后未提交的工作树。诊断滤镜各历史版本是实验记录，不能从此提交检出。

## 实际处理路径

- [主滤镜](../Plugin/main.swift)在收集状态时读取矩形和参数 104。Show frames 勾选时只取当前帧，Metal 原图拷贝，跳过模型。取消时由 [FramePlan](../Plugin/FramePlan.swift) 调度三帧并重排，[Restorer](../Plugin/Restorer.swift) 运行 STTN_AUTO 的三帧变体并回贴中心帧选区。[时间对齐记录](engineering-notes/fxplug-temporal-preview.md)解释了为何删除旧三分栏。此开关也影响导出。
- 参考模型采用全宽、宽度 3/16 高的条带，单条带缩放至 640×120。超高选区分条处理。当前未实现原版长窗口参考帧和重叠融合。GPU 配置单次预测中位数 96.86 ms，串行约 10.3 次/秒，尚未计入取帧和回贴。仅靠换播放质量无法保证流畅。
- 矩形 OSC 仍沿用 100–103 的 Left、Right、Bottom、Top。角控制两边、边控制单边、框内平移，钳制在画面内。绘制与命中使用同一 CANVAS 点集，写回转 OBJECT。输入和输出分别按整图与分块边界扣留边。独立 Metal 对齐测试的选区为 (80,45,400,45)，框外意外变化 0 像素。未据此推断 FCP 所有缩放、变速和导出情形均已验证。

## 诊断实验与停止依据

| 实验 | 现场证据与结论 |
|---|---|
| Quality Monitor 1.0 | 播放、暂停和导出均报告 MEDIUM。按质量放行 HIGH 会遗漏导出。 |
| 1.1 | Motion 能测到分辨率变化。FCP 选 Better Quality 和导出时仍显示估算的 Better Performance。旧判断已用截图参数复现。 |
| 1.2 | 删除模式推断，直接显示质量、图像、纹理和缩放。用户后续提供的原始、Proxy Only 截图与导出静帧仍没有可区分信号。详见[数值与对照条件](engineering-notes/fxplug-render-intent.md)。 |
| 1.3 + VSR Playhead | 通过 [扩展发现修复](engineering-notes/fcp-workflow-extension-discovery.md)后，小窗首次显示 5.380 s、1 次回调、0 次命中。红线掠读的录屏中计数不变。用户随后按住白色播放头拖动，仍始终看到 RENDER。详见[事件与渲染的证据边界](engineering-notes/fcp-playhead-events.md)。 |

### 如何复核最后一版

1. 从工程根目录执行 `bash tools/build-quality-monitor.sh` 与 `bash tools/build-playhead-observer.sh`。前者生成 `outputs/VSR Quality Monitor.app` 和同名 moef。注册命令为 `pluginkit -a "$PWD/outputs/VSR Quality Monitor.app/Contents/PlugIns/QualityMonitor.pluginkit"`。模板安装目录为 `~/Movies/Motion Templates.localized/Effects.localized/VSR Development/VSR Quality Monitor/`。
2. 容器由 `outputs/VSR Playhead.app` 安装到 `/Applications/VSR Playhead.app`，首次启动容器，再检查 Window → Extensions → VSR Playhead。观察器 1.1 用本机 FCP 内的 ProExtension.framework，构建路径由 FCP_APP 指定，仅验证了本机配置。构建时 [包检查](../tests/check_playhead_bundle.py) 会拦截错误的专用扩展标记。
3. 在测试时间线上只放一个诊断实例，保持浮窗打开。正常绘制蓝色 RENDER，命中则原图直通。Callbacks 表示观察器收到的位置通知，Matches 表示观察到的成功旁路回执。两者不能直接相除作命中率。诊断文字也会出现在输出，正式导出前移除诊断滤镜。
4. [观察器](../QualityMonitor/Observer/Observer.m)通过 [Darwin notify](../QualityMonitor/Playhead.h) 传最近一次事件的单调时钟毫秒和播放头位置毫秒。关闭或切序列时清空。[滤镜](../QualityMonitor/main.swift)在 pluginState 调用时间转换，绘制时由 [PlayheadGate](../QualityMonitor/QualityLabel.swift) 在 200 ms 有效期内、位置误差不超过 1 ms 时每实例最多消费一次。GPU 成功后回写。小窗每 50 ms 轮询，可能合并多次回执。没有帧缓存或序列与渲染请求的唯一关联。
5. 独立测试验证了跨进程收发、相邻帧拒绝、过期、重复消费、GPU 叠字、整帧复制及模拟观察者注册与注销。沙盒发送器用带 Info.plist 的应用包复测成功。没有证据把白线失败归因到具体一环。不能把混合时间窗口作为保护导出的机制。

## 调研过的替代方案

- [Neat Video](https://www.neatvideo.com/blog/post/fc-smooth-play) 提供预渲染与手动停用重效果的工作流。[BRAW Toolbox](https://brawtoolbox.fcp.cafe/marketing/) 提供导出前统一切换解码质量的先例。两者均不能证明 FCP 会自动恢复其他插件的全局设置。
- [Apple FxAnalysisAPI](https://developer.apple.com/documentation/professional-video-applications/analyzing-media) 和 [Gyroflow Toolbox](https://github.com/latenitefilms/GyroflowToolbox/blob/5295bf11408fa70e2b36c24e3592c536e83da662/Source/Gyroflow/Plugin/GyroflowAnalysis.m#L99) 展示了后台分析。若用于预先保存本项目的修复像素，就需要自行处理持久化、失效与媒体隔离，超出本次选择。
- [CommandPost](https://github.com/CommandPost/CommandPost/blob/develop/src/extensions/cp/apple/finalcutpro/viewer/ControlBar.lua#L293-L311) 所查版本通过查看器播放按钮图像估计播放状态。界面状态不能给具体的后台或导出请求赋予身份。没有实现辅助功能监听、私有接口或基于调用频率的分类器。

## 全局旁路验证计划（尚未实现）

拟保留单实例设置，暂定下表。优先验证不依赖额外常驻程序的方案。全局范围是否跨资料库、跨项目或跨重启持久化，尚未决定。

| 全局旁路 | Show frames | 预期取帧与处理 |
|---|---|---|
| 关 | 关 | 请求三帧，执行修复 |
| 关 | 开 | 仅当前帧，原图直通 |
| 开 | 任意 | 所有受控实例只取当前帧，保留各自的复选框和关键帧 |

**可行性的关键是宿主是否会使旧结果失效。** 即使所有进程都读到同一个值，也不代表 FCP 会重新请求状态或重绘。建议先用诊断标记验证以下条件。

1. 两段独立片段及叠加实例设不同单实例值。保持播放头静止，从一个检查器切换全局值。核对其他实例、进程和未选中片段是否自动更新，检查器明确显示旁路来源。
2. 同一次请求只采样一次有效旁路值，调度与绘制共用快照。开关来回切换时检查取帧数、模型调用次数及重复请求，避免单帧调度进入三帧修复。关闭全局旁路应恢复各自的原状态。
3. 分别在 FCP 自动后台渲染前、进行中和完成后切换。检查已渲染区段、再访问的帧和重新打开的项目。不能靠移动播放头、逐个拨动参数或手动清缓存才恢复。
4. 单独验证全局开启时的警示和导出行为。尚无可靠的导出自动豁免，不能承诺导出时会强制恢复。关闭全局旁路并取消目标实例的 Show frames 后，导出带帧号的测试片，与始终开启修复的基准逐帧比较，检查旧原图是否混入。
5. 若刷新或导出一致性无法证明，保留现有单实例路径。暂不把跨进程状态接入真实修复，也不改回自动识别。

## 证据定位

本机原始证据保存在工作树的 `.agent-work/archive/`，不随 Git 分发。以下目录用于追溯，复现实验不依赖这些目录。

| 目录 | 可复核内容 |
|---|---|
| sttn-coreml、rectangle-osc、frame-preview | 每个设备配置 3×30 次预测、选区边界、宿主取帧日志和五段样片回归 |
| quality-monitor、viewer-scale、pixel-readout | GPU 叠字测试、Motion 各档日志、旧判断回放与原始读数测试 |
| workflow-discovery | discovery.log 中的拒绝原因、旧包失败、新包检查与 after.log 的加载成功记录 |
| playhead-monitor、skimmer-review | 通信与模拟生命周期测试、录屏计数及时间线截取 |

用户提供的菜单截图、导出静帧、拖动反馈属于现场观察。白色播放头反馈没有随附逐次事件日志。外部项目是调研依据，没有在本机对这些项目进行性能或兼容性测试。
