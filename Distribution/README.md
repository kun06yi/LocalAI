# Local AI 0.2.12 · iPhone 完整包

在 iPhone 本机运行中文聊天、写实生图和动漫生图。此包随附两个 GGUF 聊天模型、两个可直接导入的 Core ML 模型文件夹、未签名 IPA、Swift 源码，以及项目使用的 llama.cpp b10000 框架。首次使用需要签名安装应用，并在应用里导入想用的模型。

## 1. 安装到自己的 iPhone

准备运行 iOS 26 或更高版本的 iPhone，以及装有兼容 Xcode 的 Mac。本包使用 Xcode 27.2 构建。将完整包解压到 Mac 的普通文件夹。

1. 打开 Source/LocalAI.xcodeproj，选中 LocalAI 应用目标，进入 Signing & Capabilities。
2. 勾选 Automatically manage signing，选择自己的开发团队。若标识符已被占用，将 Bundle Identifier 改为自己唯一的反向域名。同一设备覆盖更新时请沿用原来的团队和标识符，以继续使用原有模型和聊天记录。
3. 连接并解锁 iPhone，按系统提示完成信任、配对及开发者模式设置。选择 iPhone 为运行设备，按 ⌘R。
4. 已有 iOS 签名工具的使用者也可使用 App/ 内的未签名 IPA，自行签名后安装。个人开发签名到期后需要重新签名安装。

## 2. 把模型导入“文件”

通过隔空投送或 iCloud 云盘，把 Models 中需要的文件和文件夹放进 iPhone 的“文件”App。传输生图模型时保留整个文件夹及其内部结构；也可以先压缩文件夹，在 iPhone 上解压后再导入。模型导入会占用应用存储，请为传输副本和导入副本预留空间。

| 想做什么 | 应导入的文件或文件夹 |
|---|---|
| Qwen3.5 聊天 | Models/Chat/Qwen3.5-2B-Heretic-Q4_K_M.gguf |
| Qwen2.5 聊天 | Models/Chat/qwen2.5-1.5b-instruct-q4_k_m.gguf |
| 写实生图 | Models/Image/Realistic-Vision-5.1/ 整个文件夹 |
| 动漫生图 | Models/Image/Anything-V4/ 整个文件夹 |

**聊天**　在应用顶部点“模型” → “从‘文件’导入 GGUF”，选中导入的模型，回到聊天页发“你好”。Qwen3.5 使用的是含额外预测层的 1.31 GB Heretic 发布包。

**生图**　在聊天页的更多菜单打开“本地生图”，选择“写实”或“动漫”，再点“导入 Core ML 文件夹”，选择表中对应的整个文件夹。两个风格分别导入。填好正向提示词，点“生成图片”。两款模型原生生成 512 × 512，768 和 1024 选项会在生成后缩放。点结果可放大或导出 PNG。

模型就绪后可离线聊天、生图。首次使用中文提示词自动翻译时，iOS 可能请求下载语言包。联网搜索属于可选功能。生成期间保持应用在前台。

## 3. 校验与开源发布

在终端进入此 README 所在目录，可运行以下命令检查随包的应用和模型文件。

```sh
shasum -a 256 -c SHA256SUMS.txt
```

Source/ 可作为独立 Git 仓库根目录，含项目文档、测试、CI、许可证、依赖引导及构建脚本。源码仓库忽略 Vendor/ 和模型权重；从源码克隆后可运行 Scripts/bootstrap.sh 获取并校验依赖。本完整包已附该框架。后续发布可将源码提交到 Git，把模型与大文件作为独立下载提供，并保留出处、许可证与校验值。

原始应用源码采用 MIT 许可证，见 LICENSE。第三方库见 Source/THIRD_PARTY_NOTICES.md。模型发布者、模型卡及许可副本位于 Licenses/。

- Qwen3.5 Heretic Q4_K_M 由 darrellbest 发布，模型卡标注 Apache-2.0。附模型卡及基础模型许可证。[发布页](https://huggingface.co/darrellbest/Qwen3.5-2B-Heretic-GGUF)
- Qwen2.5 1.5B Instruct GGUF 来自 Qwen，附 Apache-2.0 许可证。[发布页](https://huggingface.co/Qwen/Qwen2.5-1.5B-Instruct-GGUF)
- Realistic Vision V5.1 原作者 SG_161222，Core ML 6-bit 转换由 TokForge 发布。发布者标注 CreativeML OpenRAIL-M，并要求署名、禁止出售模型。[转换模型卡](https://huggingface.co/darkmaniac7/TokForge-RealisticVision-5.1-CoreML-6bit)
- Anything V4 原模型来自 andite，Core ML 转换来自 coreml-community。发布者标注 CreativeML OpenRAIL-M。[转换模型卡](https://huggingface.co/coreml-community/coreml-anything-v4.0)

使用及再分发生成模型时，请随附并遵守 CreativeML OpenRAIL-M 正文，包括附件 A 的用途限制。应用的 MIT 许可只涵盖相应源码。
