# 从源码构建 VSR Temporal (Debug)

在 Apple Silicon Mac 上从仓库根目录执行。以下步骤使用本地临时签名，适合开发测试。已验证环境为 macOS 27.0.1、Xcode 27.1、FxPlug SDK 4.3.4、Python 3.11、Motion 7 和 Final Cut Pro 13。模型转换目标为 macOS 14，完整插件的最低系统版本尚未验证。

## 准备工具和上游源码

安装 Xcode、Metal Toolchain 和 FxPlug SDK。构建脚本从 `/Library/Developer/SDKs/FxPlug.sdk` 读取头文件，从 `/Library/Developer/Frameworks` 复制 FxPlug 与 PluginManager 框架。

```sh
xcrun --find metal
xcrun --find coremlcompiler
git clone --no-checkout https://github.com/YaoFANGUK/video-subtitle-remover.git reference/video-subtitle-remover
git -C reference/video-subtitle-remover checkout --detach 66241f64c1be5ea6673bb33d10862324258e97ad
shasum -a 256 reference/video-subtitle-remover/backend/models/sttn-auto/infer_model.pth
```

已有上游检出时跳过克隆，用 `git -C reference/video-subtitle-remover rev-parse HEAD` 核对版本。权重 SHA-256 应为 `c8408c9dd1300bd7000ea3a81b8236db89d9c0f185837781e38283c1e464675b`。保留上游的 `test/` 目录，导出脚本默认读取 `test3.mp4` 的第 60–62 帧（从 0 起算）。

## 转换模型并构建

```sh
python3.11 -m venv outputs/venv
source outputs/venv/bin/activate
python -m pip install -r tools/requirements-sttn.txt
python tools/export_sttn.py outputs/model
bash tools/build-debug.sh outputs/model/STTNAuto.mlpackage
```

[转换脚本](../tools/export_sttn.py)默认生成 FP16 模型，输入为前、当前、后三帧，输出仅包含当前帧。保持默认的三帧设置。[构建脚本](../tools/build-debug.sh)会检查模型形状、编译 Swift 和 Metal、打包模型并校验签名。重新构建会更新同名 Debug 应用和模板。

## 注册插件并安装效果模板

保存工作并退出 FCP 和 Motion。以下命令会更新同名模板，如有自定义修改请先备份。注册后保留应用在当前位置。

```sh
plugin="$PWD/outputs/VSR (Debug).app/Contents/PlugIns/VSR.pluginkit"
effect="VSR Temporal (Debug)"
dest="$HOME/Movies/Motion Templates.localized/Effects.localized/VSR Development/$effect"
pluginkit -a "$plugin"
pluginkit -m -ADv -i local.vsr.debug.effect
mkdir -p "$dest"
cp "outputs/$effect.moef" "$dest/$effect.moef"
python tests/check_bypass_template.py "$dest/$effect.moef" "$plugin"
```

确认注册结果只有一条且指向当前构建。重开 FCP，按[使用步骤](../README.md)试用。若效果缺失，分别检查 PlugInKit 返回的应用路径和模板所在的分类目录。更新旧版时可新加一个效果，对比旧实例的参数与默认值。

## 验证修复结果

保持虚拟环境激活，在构建完成后运行以下命令。

```sh
python tests/check_restoration.py outputs/restoration-test
```

[回归测试](../tests/check_restoration.py)用上游样片对比打包模型与 PyTorch 的中心帧，并检查选区回贴。它衡量模型迁移的一致性。评估去字幕画质还需在 FCP 中逐帧检查残字、闪烁和无字幕区误伤，再导出短片核对。

如需比较 Core ML 设备配置，运行 `bash tools/benchmark.sh outputs/benchmark`，每轮实验使用新的输出目录。该测试测量独立推理耗时，FCP 取帧、调度和编码耗时需另测。
