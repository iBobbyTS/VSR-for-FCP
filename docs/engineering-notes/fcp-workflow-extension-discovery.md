# PlugInKit 已注册，FCP 却没有 Extensions 菜单

Last updated: 2026-12-12 13:10 America/Edmonton

Reference commit: b549281ef45c7b4c33462fb5ad3b510fe3449763

Observed versions: Final Cut Pro 13.0、macOS 27.0.1 (26A434)、Xcode 27.1 (27A9275)

**先查宿主查询是否被过滤。** 参考提交为基础工程，故障与修复均发生在之后的本机工作流扩展实验中。视频效果可见与工作流浮窗可见分别经过不同的发现流程。

## 逐层检查

[Apple 的构建指南](https://developer.apple.com/documentation/professional-video-applications/building-a-workflow-extension)说明了容器应用安装、首次启动和菜单验证。该流程没有保证系统列出的每个候选都对 FCP 可见。

在本地把环境变量 APP 指向已安装的容器应用，EXT 指向其中的工作流 appex。先核对签名与最终打包配置，再查注册。命令只读。

```sh
codesign --verify --strict "$EXT"
codesign --verify --deep --strict "$APP"
plutil -extract NSExtension xml1 -o - "$EXT/Contents/Info.plist"
pluginkit -m -ADvv -p com.apple.FinalCut.WorkflowExtension
/usr/bin/log show --last 10m --info --style compact \
  --predicate '(process == "pkd" OR process == "Final Cut Pro") AND subsystem == "com.apple.PlugInKit"' \
  | grep -Ei 'WorkflowExtension|rejecting|matches|loaded and ready'
```

1. **包与注册。** 对照扩展点、主视图控制器类、安装路径、父包、版本、UUID。多份副本时以本次宿主查询中的 UUID 为准。没有候选时检查安装位置与容器首次启动。
2. **宿主发现。** 打开 Window 菜单或启动宿主，按查询时间和 UUID 查系统守护进程的拒绝原因。必要时在操作前使用 `log stream --level info` 实时采集。匹配总数包含其他扩展，不足以证明目标通过。
3. **实例化。** 在 Window → Extensions 中选择目标，核对同一 UUID 的加载完成记录和窗口内实际控件。可见菜单但窗口加载失败时，再查动态库路径、入口、沙盒与主类。
4. **事件。** 窗口已显示但读数不动时，转查[观察者和请求匹配](fcp-playhead-events.md)。

## 本机根因与回归

旧独立容器和嵌套扩展通过本地签名检查，系统也能列出目标。FCP 查询时，pkd 对该 UUID 记录了 `rejecting; plugin is dedicated but isn't in host bundle`。实际包将 `NSExtension.Dedicated` 设为真，扩展却位于独立应用中。

从独立扩展的构建配置删除该键，更新版本，先签内层再签外层。重新安装并注册后，同一 FCP 进程中菜单出现，窗口加载并收到首次通知。回归检查要读取最终 appex 的 plist，验证扩展点、主类、父子标识关系以及 Dedicated 未启用。相同检查对旧包应失败，对新包应通过。此结论只覆盖当前本机开发包，未验证分发签名及其他宿主版本。

## Previous Wrong Attempts

- 照搬宿主内置扩展的专用标记。内置组件的包归属与独立容器不同。
- 看到 PlugInKit 已注册就归因于菜单缓存。重启后同一 UUID 仍被拒绝，检查过滤日志才找到原因。
- 仅依靠裸命令行程序验证 App Sandbox。缺少应用包标识的进程可能在进入通信代码之前终止。使用带真实 Info.plist、签名和沙盒权限的最小应用包做对照。
