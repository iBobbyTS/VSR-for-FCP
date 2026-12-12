# VSR 剪辑旁路实验与全局开关决策

2026-12-12 · Final Cut Pro 13.0、Motion 7.0、FxPlug 4.3.4、macOS 27.0.1、Xcode 27.1、M4 Max 36 GiB

**停止深入自动识别预览状态。下一步验证显式全局旁路。** Temporal Debug 与 Quality Monitor 1.5 已共用单按钮，FCP 验收尚未完成。仅接受 FCP 自身自动后台渲染，不引入修复帧缓存、磁盘缓存或 Analyze 流程。播放头观察器不接入去字幕路径。

基线为 `b549281ef45c7b4c33462fb5ad3b510fe3449763`。它包含去字幕原型、模型工具与单实例预览。Quality Monitor 1.3、观察器和相关测试见 `af9dd22`。诊断滤镜各历史版本是实验记录，不能从此提交检出。

## 实际处理路径

- [主滤镜](../Plugin/main.swift)在收集状态时读取矩形和参数 104。新添加的 Temporal 默认勾选 Show frames，Quality Monitor 默认关闭以显示诊断文字。全局旁路关闭且 Show frames 勾选时只取当前帧，Metal 原图拷贝，跳过模型。取消时由 [FramePlan](../Plugin/FramePlan.swift) 调度三帧并重排，[Restorer](../Plugin/Restorer.swift) 运行 STTN_AUTO 的三帧变体并回贴中心帧选区。[时间对齐记录](engineering-notes/fxplug-temporal-preview.md)解释了为何删除旧三分栏。此开关也影响导出。
- 参考模型采用全宽、宽度 3/16 高的条带，单条带缩放至 640×120。超高选区分条处理。当前未实现原版长窗口参考帧和重叠融合。[默认导出](../tools/export_sttn.py)将四个注意力头的特征维分别分成 64、8、8、1 组，点积累加后做一次 softmax。三帧输入只输出中心帧。M4 Max 上打包模型的 4K 单条带中位耗时 49.56 ms，包含纹理打包、预测和回贴，未计入 FCP 取帧、排队和编码。
- Temporal 在发布列表末尾追加 Mask Count（108，1–8，默认 1）。保留原滤镜 UUID、版本和已有发布顺序。第 2–8 个框通过查看器编辑，分别使用未发布的四个连续参数（200–227）。调低数量只隐藏后面的框并停止处理，调高后恢复位置。全局旁路逐框渐隐和标记。修复时完全相同的输入条带在当帧只推理一次，分别裁切回贴，跨条带会增加推理次数。Motion 7 已验证 3→1→3 恢复拖动位置，旧单框模板打开后数量为 1。FCP 存量工程的参数发布与重开仍待验证。
- 第一个矩形 OSC 仍沿用 100–103 的 Left、Right、Bottom、Top。角控制两边、边控制单边、框内平移，钳制在画面内。绘制与命中使用同一 CANVAS 点集，写回转 OBJECT。输入和输出分别按整图与分块边界扣留边。独立 Metal 对齐测试的选区为 (80,45,400,45)，框外意外变化 0 像素。未据此推断 FCP 所有缩放、变速和导出情形均已验证。

## 诊断实验与停止依据

| 实验 | 现场证据与结论 |
|---|---|
| Quality Monitor 1.0 | 播放、暂停和导出均报告 MEDIUM。按质量放行 HIGH 会遗漏导出。 |
| 1.1 | Motion 能测到分辨率变化。FCP 选 Better Quality 和导出时仍显示估算的 Better Performance。旧判断已用截图参数复现。 |
| 1.2 | 删除模式推断，直接显示质量、图像、纹理和缩放。用户后续提供的原始、Proxy Only 截图与导出静帧仍没有可区分信号。详见[数值与对照条件](engineering-notes/fxplug-render-intent.md)。 |
| 1.3 + VSR Playhead | 通过 [扩展发现修复](engineering-notes/fcp-workflow-extension-discovery.md)后，小窗首次显示 5.380 s、1 次回调、0 次命中。红线掠读的录屏中计数不变。用户随后按住白色播放头拖动，仍始终看到 RENDER。详见[事件与渲染的证据边界](engineering-notes/fcp-playhead-events.md)。 |

### 如何复核播放头实验（使用 af9dd22 的源码）

1. 从工程根目录执行 `bash tools/build-quality-monitor.sh` 与 `bash tools/build-playhead-observer.sh`。前者生成 `outputs/VSR Quality Monitor.app` 和同名 moef。注册命令为 `pluginkit -a "$PWD/outputs/VSR Quality Monitor.app/Contents/PlugIns/QualityMonitor.pluginkit"`。模板安装目录为 `~/Movies/Motion Templates.localized/Effects.localized/VSR Development/VSR Quality Monitor/`。
2. 容器由 `outputs/VSR Playhead.app` 安装到 `/Applications/VSR Playhead.app`，首次启动容器，再检查 Window → Extensions → VSR Playhead。观察器 1.1 用本机 FCP 内的 ProExtension.framework，构建路径由 FCP_APP 指定，仅验证了本机配置。构建时 [包检查](../tests/check_playhead_bundle.py) 会拦截错误的专用扩展标记。
3. 在测试时间线上只放一个诊断实例，保持浮窗打开。正常绘制蓝色 RENDER，命中则原图直通。Callbacks 表示观察器收到的位置通知，Matches 表示观察到的成功旁路回执。两者不能直接相除作命中率。诊断文字也会出现在输出，正式导出前移除诊断滤镜。
4. [观察器](../QualityMonitor/Observer/Observer.m)通过 [Darwin notify](../QualityMonitor/Playhead.h) 传最近一次事件的单调时钟毫秒和播放头位置毫秒。关闭或切序列时清空。当时的滤镜在 pluginState 调用时间转换，绘制时由 [PlayheadGate](../QualityMonitor/QualityLabel.swift) 在 200 ms 有效期内、位置误差不超过 1 ms 时每实例最多消费一次。GPU 成功后回写。小窗每 50 ms 轮询，可能合并多次回执。没有帧缓存或序列与渲染请求的唯一关联。
5. 独立测试验证了跨进程收发、相邻帧拒绝、过期、重复消费、GPU 叠字、整帧复制及模拟观察者注册与注销。沙盒发送器用带 Info.plist 的应用包复测成功。没有证据把白线失败归因到具体一环。不能把混合时间窗口作为保护导出的机制。

## 调研过的替代方案

- [Neat Video](https://www.neatvideo.com/blog/post/fc-smooth-play) 提供预渲染与手动停用重效果的工作流。[BRAW Toolbox](https://brawtoolbox.fcp.cafe/marketing/) 提供导出前统一切换解码质量的先例。两者均不能证明 FCP 会自动恢复其他插件的全局设置。
- [Apple FxAnalysisAPI](https://developer.apple.com/documentation/professional-video-applications/analyzing-media) 和 [Gyroflow Toolbox](https://github.com/latenitefilms/GyroflowToolbox/blob/5295bf11408fa70e2b36c24e3592c536e83da662/Source/Gyroflow/Plugin/GyroflowAnalysis.m#L99) 展示了后台分析。若用于预先保存本项目的修复像素，就需要自行处理持久化、失效与媒体隔离，超出本次选择。
- [CommandPost](https://github.com/CommandPost/CommandPost/blob/develop/src/extensions/cp/apple/finalcutpro/viewer/ControlBar.lua#L293-L311) 所查版本通过查看器播放按钮图像估计播放状态。界面状态不能给具体的后台或导出请求赋予身份。没有实现辅助功能监听、私有接口或基于调用频率的分类器。

## 历史实验 1.4

当时的 VSR Quality Monitor 无需打开观察器。两个按钮通过模板发布，Bypass All（105）显示橙色 GLOBAL BYPASS，Resume All（106）恢复蓝色 RENDER 或已勾选 Show frames（104）的无字原图。标记会进入导出。不要用此滤镜制作成片。

[共享信号](../Plugin/GlobalBypass.swift)按本机用户隔离，在订阅期间跨项目和宿主共享，不保证跨重启保留。1.4 仅诊断滤镜订阅。[实例](../Plugin/main.swift)收到通知后尝试在主队列的 startAction 与 endAction 期间读写隐藏且不保存的 107，提示宿主刷新。每次 pluginState 采样一次，渲染只使用该快照。Apple 的[参数接口](https://developer.apple.com/documentation/professional-video-applications/adding-parameters-to-plug-ins)和[状态传递说明](https://developer.apple.com/documentation/professional-video-applications/communicating-with-the-plug-in-state)以及本机 SDK 未提供可确认的全项目广播和强制丢弃所有已渲染片段的接口。这里的异步写入仅为实验，需检查撤销栈和文稿修改状态。

[独立测试](../tests/GlobalBypassTests.swift)验证子进程发送、两个订阅者、晚加入、重复命令及局部状态恢复。当前测试编译时使用 `-import-objc-header QualityMonitor/Playhead.h Plugin/FramePlan.swift Plugin/GlobalBypass.swift tests/GlobalBypassTests.swift`。Motion 首次试验未刷新。调整为在 action 内获取读写 API，并允许已经成功读取参数的实例参与后，进程 59399 在播放头固定 000001 时完成橙色与蓝色切换。每次通知各有一条 refresh=true 和一条 false，无法确定失败者身份，不能推断所有实例刷新成功。日志见本机 .agent-work/archive/global-bypass/refresh.log。

## Temporal Debug 与 Quality Monitor 1.5

旧版 FCP 选中的 Temporal 模板只发布 100–104，双按钮仅在诊断模板里。参考 AnyUpright Horizon，两个构建现在共用[主滤镜入口](../Plugin/main.swift)与 [Motion 模板](../Plugin/VSR%20Temporal%20(Debug).moef)。使用 addPushButton 注册 105，publishSettings 直接引用滤镜对象的 ./105，不保存按钮值。[发布测试](../tests/check_bypass_template.py)核对安装文件、OSC 和插件 UUID。宿主保留旧参数时重启 FCP，在测试片段新加一个实例确认。

Toggle Global Bypass 按本机用户及插件包标识符广播。同类实例可跨项目、宿主响应。诊断与主滤镜各自独立。关闭后保留各自 Show frames。全局开启时会影响导出，不会自动豁免。空选区直接返回原图。正常选区的[预览](../Plugin/DisabledPreview.swift)使用当前帧，框内高斯模糊标准差为 max(1, h/6) 像素，框外四边各在 0.5h 内平滑渐隐，四角权重相乘，最后在裁切后的区域居中叠加 VSR is currently disabled。

Motion 进程 62869 的主滤镜在第 1 帧点击两次，水印正向显示在底部选区，开启和关闭均记录 refresh=true。隐藏参数写入触发了 Motion 保存提示，测试未保存。FCP 多实例和后台渲染失效仍待验证。[Metal 测试](../tests/DisabledPreviewTests.swift)以纹理行坐标对照选区，检查四边渐变、角落、贴边及范围外字节。CPU 位图行序与 Metal 不同。日志见本机 .agent-work/archive/bypass-watermark/。

| 全局旁路 | Show frames | 预期取帧与处理 |
|---|---|---|
| 关 | 关 | 请求三帧，执行修复 |
| 关 | 开 | 仅当前帧，原图直通 |
| 开 | 任意 | 仅当前帧，模糊并叠加水印，保留各自的复选框和关键帧 |

**可行性的关键是宿主是否会使旧结果失效。** 即使所有进程都读到同一个值，也不代表 FCP 会重新请求状态或重绘。建议先用诊断标记验证以下条件。

1. 两段独立片段及叠加实例设不同单实例值。保持播放头静止，从一个检查器切换全局值。核对其他实例、进程和未选中片段是否自动更新，检查器明确显示旁路来源。
2. 同一次请求只采样一次有效旁路值，调度与绘制共用快照。开关来回切换时检查取帧数、模型调用次数及重复请求，避免单帧调度进入三帧修复。关闭全局旁路应恢复各自的原状态。
3. 分别在 FCP 自动后台渲染前、进行中和完成后切换。检查已渲染区段、再访问的帧和重新打开的项目。不能靠移动播放头、逐个拨动参数或手动清缓存才恢复。
4. 单独验证全局开启时的警示和导出行为。尚无可靠的导出自动豁免，不能承诺导出时会强制恢复。关闭全局旁路并取消目标实例的 Show frames 后，导出带帧号的测试片，与始终开启修复的基准逐帧比较，检查旧原图是否混入。
5. 若刷新或导出一致性无法证明，保留现有单实例路径。暂不作为发布版能力，也不改回自动识别。

### FCP 暂停帧刷新限制

用户已确认单按钮可跨片段同步。FCP 13 的测试时间线停在 00:00:20:12 时，按钮触发隐藏参数写入后，宿主能读取该帧的新模式，但没有为输入时间 6.464792 秒重新调用绘制。同步写入、延后其他实例刷新及发布隐藏参数均未解决。原生复选框对照实验能触发同帧绘制，按交互要求已撤回。保留单个按钮，暂停画面可能要等下一次请求才更新。日志见本机 .agent-work/archive/current-frame-refresh/host.log。

## 证据定位

本机原始证据保存在工作树的 `.agent-work/archive/`，不随 Git 分发。以下目录用于追溯，复现实验不依赖这些目录。

| 目录 | 可复核内容 |
|---|---|
| sttn-coreml、rectangle-osc、frame-preview | 每个设备配置 3×30 次预测、选区边界、宿主取帧日志和五段样片回归 |
| quality-monitor、viewer-scale、pixel-readout | GPU 叠字测试、Motion 各档日志、旧判断回放与原始读数测试 |
| workflow-discovery | discovery.log 中的拒绝原因、旧包失败、新包检查与 after.log 的加载成功记录 |
| playhead-monitor、skimmer-review | 通信与模拟生命周期测试、录屏计数及时间线截取 |

用户提供的菜单截图、导出静帧、拖动反馈属于现场观察。白色播放头反馈没有随附逐次事件日志。外部项目是调研依据，没有在本机对这些项目进行性能或兼容性测试。
