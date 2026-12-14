# Local AI · 口袋里的离线 AI

在 iPhone 上用中文聊想法、写草稿，或把一句描述画成写实照片风格的插画、动漫场景。导入模型后，聊天和绘图都在手机上完成，开飞行模式也能用。无需注册账号或填写 API 密钥。开启联网搜索时，查询内容会发送给搜索服务。

[下载与版本记录](https://github.com/kun06yi/LocalAI/releases) · [中文开发指南](README.zh-CN.md) · [English](README.en.md)

## 第一次使用

1. 准备运行 iOS 26 或更高版本的 iPhone 和装有兼容 Xcode 的 Mac。克隆仓库后运行 `./Scripts/bootstrap.sh` 下载并校验 llama.cpp。
2. 打开 `LocalAI.xcodeproj`，在 Signing & Capabilities 选择自己的开发团队与唯一 Bundle ID。连接 iPhone，按 ⌘R 安装。使用未签名 IPA 也需要自行签名。
3. 先选一个模型放进 iPhone 的「文件」。聊天导入单个 GGUF，生图先解压，再导入完整的 Core ML 目录。模型越大，导入时需要的临时空间越多。

## 模型选择

- Qwen3.5 Heretic Q4_K_M 由 darrellbest 发布，模型卡标注 Apache-2.0。附模型卡及基础模型许可证。[发布页](https://huggingface.co/darrellbest/Qwen3.5-2B-Heretic-GGUF)
- Qwen2.5 1.5B Instruct GGUF 来自 Qwen，附 Apache-2.0 许可证。[发布页](https://huggingface.co/Qwen/Qwen2.5-1.5B-Instruct-GGUF)
- Realistic Vision V5.1 原作者 SG_161222，Core ML 6-bit 转换由 TokForge 发布。发布者标注 CreativeML OpenRAIL-M，并要求署名、禁止出售模型。[转换模型卡](https://huggingface.co/darkmaniac7/TokForge-RealisticVision-5.1-CoreML-6bit)
- Anything V4 原模型来自 andite，Core ML 转换来自 coreml-community。发布者标注 CreativeML OpenRAIL-M。[转换模型卡](https://huggingface.co/coreml-community/coreml-anything-v4.0)

使用及再分发生成模型时，请随附并遵守 CreativeML OpenRAIL-M 正文，包括附件 A 的用途限制。应用的 MIT 许可只涵盖相应源码。
