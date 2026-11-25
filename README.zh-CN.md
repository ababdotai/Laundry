<p align="center">
  <img src="screenshots/wash-cycle.gif" width="88" alt="文件洗衣机在处理文件时进水、旋转、排水" />
</p>

<h1 align="center">文件洗衣机 · Laundry</h1>

<p align="center">
  <strong>发给 AI 或任何人之前，先把文件里的隐私洗掉。</strong><br/>
  住在 macOS 菜单栏里的洗衣机，用本机 AI 找出文件里的隐私，洗出一份可以分享的副本。
</p>

<p align="center">
  <a href="#从源码构建"><strong>构建文件洗衣机</strong></a> ·
  <a href="Examples/试洗样例.txt">查看试洗样例</a> ·
  <a href="README.md">English</a>
</p>

## 🫧 拖出去之前，先洗一下

你想让 AI 润色一份设计交接稿。「请保留蓝色封面」是对方需要的工作说明，设计师的手机号和邮箱可以留在自己手里。文件拖到一半，就能把这些细节洗掉。

| 原件 | 勾选「邮箱」和「电话」后的副本 |
| --- | --- |
| 邮箱：design@example.test | 邮箱：`[EMAIL_1]` |
| 电话：13800001234 | 电话：`[PHONE_2]` |
| 请保留蓝色封面。 | 请保留蓝色封面。 |

## 🧺 第一次洗文件

1. **把文件拖进来。** 从 Finder 拖一个或多个文件到 Chrome 或 Codex 桌面版窗口上，稍作停留，清洗浮窗就会出现。把文件放进浮窗开始检查。直接放进目标窗口，会照常走目标应用的上传流程。
2. **选好要洗掉的内容。** 展开「查看命中片段」核对原文，再按类别勾选。可以用一致的占位符替换，也可以直接删除。「展开详情」会逐个文件显示模型定位、规则命中和副本校验的过程。
3. **把副本拖给对方。** 把洗好的文件拖入目标应用，也可以点「在 Finder 中查看」先读一遍。`设计交接.txt` 会生成 `设计交接-（脱敏版）.txt`，原件保留在原处。

<p align="center">
  <img src="screenshots/review-zh.png" width="364" alt="文件洗衣机在设计交接.txt 中找到一处电话和一处邮箱，两类信息均已勾选。" />
</p>

## 🔐 隐私留在这台 Mac 上

文件放进清洗浮窗后，应用才会读取内容。内置的 **Perplexity Decider Flash v1.3** 以 MLX 4-bit 在本机运行，先判断可能涉及哪些类别，再定位具体文字。邮箱、电话和凭证等也会经过本地规则检查。模型按需加载，离线就能使用，无需账号或 API 密钥。

支持姓名、住址、电话、邮箱、证件、账号和凭证七类信息。可以记住经常清洗的类别，遇到新类别或模型提示有风险却找不到原文时，会停下来让你复核。交付前会重新读取每份副本，检查所选内容是否还有残留。识别可能漏掉隐私，分享前请再看一遍副本。

副本保存在私有缓存 `~/Library/Caches/Laundry/Washes/`。应用在运行中或下次启动时清理留存约 24 小时的过期批次。需要长期保存的副本可以另存到其他目录。

## 📄 哪些文件可以洗

| 格式 | 副本会怎样处理 |
| --- | --- |
| TXT、Markdown | 保留文字和换行，支持 UTF-8 和带字节序标记的 UTF-16。 |
| CSV | 逐单元格检查，重建表格，支持带引号的字段和单元格内换行。 |
| JSON | 检查键、字符串和数字。被脱敏的数字会变成字符串。 |
| 文字版 PDF | 提取文字后重新生成 PDF。原排版、图片、签名、表单、批注都会舍弃。纯扫描页和加密文件暂不支持。 |

每批最多 **16 个文件**，单文件上限 **12 MiB、16 万字符**，整批最多 **25 万字符**。每份 PDF 最多 **200 页**。可以在设置里增删触发应用，按应用识别意味着 Chrome 的普通标签页也会触发浮窗。

## 从源码构建

应用面向运行 **macOS 26 或更新版本的 Apple 芯片 Mac**。从源码构建需要配有 macOS 27 SDK 的命令行开发工具和 `uv`。以下命令已在 macOS 27.2 上验证。

```sh
git clone https://github.com/ababdotai/Laundry.git
cd Laundry
./Scripts/build-app.sh
open dist/Laundry.app
```

首次构建建议预留约 **20 GB 空间**。脚本会下载约 **9.6 GB** 固定版本的模型数据，校验文件后转换为 MLX 权重。构建好的应用使用本机签名，已包含模型和 Python 运行环境。

首次打开会自动展开「本机 AI 模型」。看到「已内置」，就可以点「试洗示例文件」，用虚构资料走完一次真实清洗。以后点击菜单栏的洗衣机图标即可重新打开设置。界面默认跟随系统，也可以手动切换简体中文或 English。

<details>
<summary>运行测试</summary>

```sh
swift test
.venv/bin/python -m unittest discover -s Tests -v
/usr/bin/sandbox-exec -p '(version 1)(allow default)(deny network*)' .venv/bin/python Tests/model_acceptance.py
.venv/bin/python Tests/check_privacy_cases.py
```

离线验收使用打包后的真实模型处理八份合成文件，覆盖上述五种格式。逐份检查指定隐私是否移除、指定内容是否保留，以及原件哈希是否一致。另有 30 份中英文合成回归样例，开发过程中使用过这组数据。

可选的桌面测试会启动独立 Chrome 配置并移动鼠标，需要桌面已解锁、指针空闲、默认手动清洗设置，以及测试进程的辅助功能和输入权限。详见[桌面拖放测试](Tests/native_smoke.py)。

</details>

[第三方来源与许可](ThirdParty/README.md) · [问题与建议](https://github.com/ababdotai/Laundry/issues)
