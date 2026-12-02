# 第三方来源

菜单栏拖拽监视器改编自 Matt Marcotte 的 Ledge，使用 MIT 许可证。原始提交为 `937e647b807c6c062f88dddc7d93f0a645ee4b92`。Laundry 增加了目标窗口识别、停留判定和副本交付逻辑。[Ledge](https://github.com/marcotteink/ledge/tree/937e647b807c6c062f88dddc7d93f0a645ee4b92)

`Decider/decider_mlx.py` 与 `Decider/convert.py` 来自 MLX Community 的 Apache-2.0 移植，保留其 LICENSE 和 NOTICE。此处复用的是推理与转换代码。[MLX Community 源码](https://huggingface.co/mlx-community/pplx-decider-v1.3-4bit/tree/a62c1357624b1373c472f5c2e9ba5a561b8b2fa3)

实际使用的模型是 Perplexity Decider **Flash** v1.3，基座为 Qwen3.5-4B，提交为 `d06fb3f2d97e0a52325a0d463c450cf0338f44fe`。构建脚本校验原始文件，转换为 MLX affine 4-bit，保留 Locate adapter 和 span head。随模型附带其 LICENSE 和 NOTICE。[官方权重与许可](https://huggingface.co/perplexity-ai/pplx-decider-flash-v1.3/tree/d06fb3f2d97e0a52325a0d463c450cf0338f44fe)

精简发布版将本地 Python 运行时和依赖包放在可单独安装的 AI 组件中。组件内的 mlx-vlm 保留模型子模块，并调整顶层初始化以跳过未使用的音频、生成和服务器入口。其原有的许可证与包元数据保存在 Runtime 目录中。

Office 导出使用 lxml 定点修改原 OOXML 包；兼容性测试使用 python-docx、openpyxl 和 python-pptx 独立打开副本。构建包保留这些依赖及其运行依赖的许可证。
