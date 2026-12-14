# Local AI

Local AI 在 iPhone 上直接运行 GGUF 模型。导入模型后可开启飞行模式聊天。应用无账户、广告、订阅、推理次数或累计 Token 配额。系统提示词可修改，应用层不按话题屏蔽提问。[English](README.md)

## 安装到 iPhone

1. 准备安装 Xcode 26 或以上版本的 Mac、iOS 26 或以上版本的 iPhone。首次从 Git 克隆后，在项目目录执行 `./Scripts/bootstrap.sh`，下载并校验固定版本的 llama.cpp。当前交付目录已准备好依赖。
2. 打开 `LocalAI.xcodeproj`，在 Xcode → Settings → Accounts 添加自己的 Apple 账户。在 LocalAI target 的 Signing & Capabilities 勾选自动签名，选择 Personal Team，并设置唯一的 Bundle Identifier。
3. 连接并信任 iPhone，按系统提示开启开发者模式。选择该设备并按 ⌘R。免费个人团队的描述文件有有效期，到期后使用相同团队及标识符重新构建安装。[Apple 账户能力说明](https://developer.apple.com/help/account/basics/about-your-developer-account)
4. 打开聊天顶部“模型 → 从‘文件’导入 GGUF”，选中模型后点“完成”，发送第一条消息。长按用户消息可以编辑，长按回答可重新生成。修改历史消息会要求确认替换其后的内容。

### 构建 IPA 与自签

项目目录中执行 `./Scripts/ipa.sh` 会生成 `build/LocalAI-unsigned.ipa`，供本地签名工具使用。要使用自己的 Apple 开发签名生成 IPA，先在 Xcode 完成上述个人团队配置并成功运行一次，然后执行：

```sh
DEVICE_UDID="你的设备UDID" DEVELOPMENT_TEAM="你的团队ID" \
BUNDLE_ID="你的唯一应用标识符" ./Scripts/ipa.sh
```

脚本将调用 Xcode 自动签名，生成 `build/LocalAI-development.ipa`。把它解压到临时目录，在该目录运行 `xcrun devicectl device install app --device "你的设备UDID" Payload/LocalAI.app`。描述文件须包含该设备。日常开发直接使用 ⌘R 即可。名称、版本、Bundle Identifier 都在 target 构建设置中。

## 模型、聊天与资源管理

- **模型**。支持固定版 llama.cpp 可加载的单文件、小端 GGUF v2/v3，单文件上限 3.5 GB。模型管理页可填入官方 Qwen2.5 1.5B Instruct 的 Q4_K_M 地址与 SHA-256，核对后再下载。文件为 1,117,320,736 字节，下载时为临时与正式文件预留空间。也可以从“文件”导入有使用权的兼容模型。[官方模型卡及 Apache-2.0 许可证](https://huggingface.co/Qwen/Qwen2.5-1.5B-Instruct-GGUF)
- **文件校验**。检查元数据边界、张量范围和磁盘容量，下载额外检查发布方 SHA-256，再原子移动。服务器提供恢复数据时，可在本次应用会话中继续已取消的下载。首次推理时由引擎确认架构兼容性。模型独立保存，IPA 不含权重。
- **聊天**。支持流式回答、停止、历史搜索、重命名、复制、编辑、重新生成和导出。可附加 UTF-8 文本，显示常用 Markdown 和独立代码块。支持系统明暗模式和动态字体。
- **生成设置**。可调整系统提示词、上下文、最大输出、Temperature、Top-P、Top-K、重复惩罚及空闲卸载时间。默认上下文 4096。超长历史从较早轮次裁剪，单条问题超限会提示调整。内置模板由 llama.cpp 识别，没有模板的基础模型使用带角色标识的纯文本，其对话质量取决于模型。
- **资源管理**。Actor 串行持有模型。每轮独立管理上下文、KV 缓存和采样器，优先 Metal，可回退 CPU。后台、系统严重热状态和内存警告会停止推理并卸载。内存警告后本次会话上下文上限降为 2048。原生加载及单个计算批次结束时响应取消。设置中显示实测加载耗时、首 Token 延迟、速度、输入输出 Token、热状态及进程内存估算。

## 长期记忆与联网

“长期记忆”支持添加、修改、禁用、删除、清空及 JSON 导入导出。识别到偏好陈述时，需要用户点击确认才会保存。按英文词和相邻汉字检索，每轮最多带入三条相关短记忆。可在设置中关闭。

输入框的地球按钮提供关闭、自动和强制联网。自动模式先用时效性规则判断，必要时使用本地模型短分类。实际请求前会展示可编辑的查询和目标服务，也可选择离线回答。

- **SearXNG**。在设置中输入自己有权使用的 HTTPS 搜索地址，在服务端 `search.formats` 中启用 `json`。填根地址会自动使用 `/search`。[接口文档](https://docs.searxng.org/dev/search_api.html)
- **Brave Search**。选择 Brave，输入密钥并点击保存。密钥保存在本机钥匙串，保存空值可清除。[接口文档](https://api-dashboard.search.brave.com/documentation/services/web-search)

每轮最多保留三个去重来源，最多读取两个受支持的公开站点页面。其他站点、正文读取失败或被重定向时使用搜索摘要。展开“来源”可看标题、可用日期、摘录和原始链接。模型仍可能误读证据。搜索失败会保留输入，可以重试或切换离线模式。

## 架构、隐私与验证

SwiftUI 负责界面，SwiftData 保存聊天、设置与记忆，llama.cpp b10000 负责生成，URLSession 负责下载与检索。模型和私有数据库排除在设备备份之外。只有主动下载模型、确认搜索、读取获选来源或点击外链才涉及对应服务。搜索仅发送确认过的查询。网页文本作为参考资料进入模型，模型没有执行命令、读取文件或更改设置的工具。导出的聊天和记忆是明文文件。

用 `TEST_GGUF="/模型绝对路径" ./Scripts/test.sh` 运行 Mac 上的 XCTest 和真实生成测试。推荐使用较小的测试模型，测试会在临时目录复制和截断测试副本。未指定模型时，模型相关用例会明确跳过。GitHub Actions 配置了测试及 ARM64 IPA 构建。当前实际验证范围、真机待验项目见 [PROGRESS.md](PROGRESS.md)。

项目源码及原创图标采用 [MIT 许可证](LICENSE)。第三方框架与模型保留各自许可证。详见[第三方声明](THIRD_PARTY_NOTICES.md)、[贡献指南](CONTRIBUTING.md)及[安全报告说明](SECURITY.md)。


## 本地写实与动漫生图（0.2）

从聊天右上角「更多 → 生图」进入。选择写实或动漫，再为该档导入一个 SD 1.5 Core ML **Resources 文件夹**。两档可各保留一个模型，生成时只加载所选模型。支持正负提示词、种子、步数、停止和 PNG 导出。生成无需联网或每日额度。导入模型前请核对发布方和许可证。

可在 Mac 从魔搭的「文件与版本」下载 Diffusers 源模型。下载具有 model_index.json 及组件子目录的快照。不要把下载的原始权重直接导入手机。

- 写实：[Realistic Vision V5.1](https://www.modelscope.cn/models/wyj123456/Realistic_Vision_V5.1_noVAE/files)
- 动漫：[Anything V4](https://www.modelscope.cn/models/dienstag/anything-v4.0/files)

在 Mac 安装 Apple 转换器后，对每个本地 Diffusers 目录分别转换。下面的命令假定已按 Apple 文档配置 Python 环境。实际转换会占用模型大小数倍的磁盘空间。

```sh
git clone https://github.com/apple-aiml-research/ml-stable-diffusion.git
cd ml-stable-diffusion
git checkout ea2805dc1945be20561c77e5f6d1d9a5a637cda2
python -m pip install -e .
python -m python_coreml_stable_diffusion.torch2coreml \
  --model-version "/本地/源模型目录" \
  --convert-text-encoder --convert-unet --convert-vae-decoder \
  --attention-implementation SPLIT_EINSUM --chunk-unet \
  --latent-h 64 --latent-w 64 --bundle-resources-for-swift-cli \
  -o "/本地/转换输出目录"
```

把转换输出中的 Resources 文件夹传到 iPhone 的「文件」。可先压缩成 zip 传输，再在「文件」解压和导入。文件夹须直接包含 TextEncoder.mlmodelc、VAEDecoder.mlmodelc、Unet.mlmodelc 或两块 UnetChunk、vocab.json 和 merges.txt。[Apple 转换说明](https://github.com/apple-aiml-research/ml-stable-diffusion/tree/ea2805dc1945be20561c77e5f6d1d9a5a637cda2)

## 免密钥搜索（0.2）

「设置 → 联网搜索 → 公共搜索（无需密钥）」使用 Bing 公共搜索结果。点聊天输入栏的地球按钮，选择自动或强制联网，然后在确认页发送查询。原有 SearXNG、Brave 仍可手动选择。旧版未填写地址的 SearXNG 配置会自动使用公共搜索。关闭联网时，应用不会发送搜索请求。服务限流、不可达或未返回有效结果时，可选择离线回答。
