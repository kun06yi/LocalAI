# Third-party notices

The app dynamically links llama.cpp and GGML from the official b10000 Apple XCFramework. Their MIT notice is included in App/llama-LICENSE.txt and in the app bundle. The project license covers Local AI's original source and icon. Retain upstream copyright and permission notices when redistributing binaries.

- [Pinned source and dependencies](https://github.com/ggml-org/llama.cpp/tree/b10000)
- [Apple binary release](https://github.com/ggml-org/llama.cpp/releases/tag/b10000)

Qwen2.5 1.5B Instruct GGUF is an optional user download under Apache-2.0. Model weights are distributed by their publishers under their own licenses. No weights are included in this repository or the IPA. The tinyllamas test fixture is fetched separately during CI and stays outside the app.

- [Qwen model card and license](https://huggingface.co/Qwen/Qwen2.5-1.5B-Instruct-GGUF)
- [GGML test fixtures](https://huggingface.co/ggml-org/models/tree/main/tinyllamas)


## Apple Stable Diffusion

The app includes the Swift SD 1.x Core ML source subset from Apple's ml-stable-diffusion at revision ea2805dc1945be20561c77e5f6d1d9a5a637cda2. Its MIT license is included in App/AppleDiffusion/AppleDiffusion-LICENSE.txt. The app does not include model weights. The README links to third-party model repositories whose own terms apply.

- [Pinned Apple source and license](https://github.com/apple-aiml-research/ml-stable-diffusion/tree/ea2805dc1945be20561c77e5f6d1d9a5a637cda2)
