# Local AI

A native iPhone chat app that runs GGUF models on the device. Local inference works in airplane mode after import. There are no accounts, ads, subscriptions, usage meters or topic filters. The model and your system prompt determine the response. [简体中文](README.zh-CN.md)

## Build and install

Use a Mac with Xcode 26 or later, an iOS 26+ SDK and an iPhone running iOS 26 or later. The deployment target is iPhone ARM64. Development focused on iPhone 16 and approximately 2B parameters at 4-bit precision.

1. After a fresh clone, run `./Scripts/bootstrap.sh`. It downloads the official llama.cpp b10000 Apple framework and verifies its SHA-256. In the delivered workspace the framework is already present.
2. Open `LocalAI.xcodeproj`. In Xcode Settings → Accounts, add your Apple Account. In the LocalAI target → Signing & Capabilities, enable automatic signing, select your Personal Team and set a unique bundle identifier.
3. Connect and trust your iPhone, enable Developer Mode on the phone if requested, select it in Xcode and press Run. Free Personal Team provisioning is time-limited. Rebuild with the same identifier and team when it expires. [Apple account capabilities](https://developer.apple.com/help/account/basics/about-your-developer-account)
4. Tap **Choose model → Import GGUF from Files**. Select the installed model, dismiss the sheet and send a message. Long-press a message to copy, edit or regenerate it. Edits replace subsequent turns after confirmation.

### IPA and local signing

`./Scripts/ipa.sh` produces `build/LocalAI-unsigned.ipa` for a local signer. To produce a development-signed IPA, first complete the Xcode signing steps above. Run the following with the values from your device and Signing settings. Xcode may update your development profile. The profile must include the destination device.

```sh
DEVICE_UDID="your-device-UDID" DEVELOPMENT_TEAM="your-team-ID" \
BUNDLE_ID="your.unique.identifier" ./Scripts/ipa.sh
```

The resulting `build/LocalAI-development.ipa` contains the signed app and embedded framework. To install with Apple tools, unzip that IPA in a temporary folder and run `xcrun devicectl device install app --device "your-device-UDID" Payload/LocalAI.app` from that folder. You can also install directly using Xcode Run. A blank team is intentional. Display name, bundle ID and version are target build settings.

## Models and inference

The Models screen accepts single-file, little-endian GGUF v2/v3 models up to 3.5 GB with architectures supported by the pinned engine. Use a trusted publisher and check its license. Select **Use Qwen2.5 1.5B Instruct · Q4_K_M** to fill the verified URL and digest, then tap Download. The file is 1,117,320,736 bytes. Downloading needs space for temporary and final copies. [Model card and Apache-2.0 license](https://huggingface.co/Qwen/Qwen2.5-1.5B-Instruct-GGUF)

Files imports check the header, metadata limits and tensor extents before atomic installation. Downloads additionally require a matching SHA-256. The system can resume a cancelled transfer within the same app session when the server supplies usable resume data. Model weights live outside the application bundle. The loader performs the final compatibility check when the first message is sent.

One actor owns the model. Each generation creates a bounded context and sampler, then releases both. The default context is 4096. Older turns are dropped to reserve output space. A single oversized prompt produces a recoverable error. Supported embedded templates are applied through llama.cpp. Models with no template receive a plain role-labelled transcript. Base-model chat quality varies. Newer model architectures may need a newer framework.

Settings expose context, output cap, top-k, top-p, temperature, repeat penalty, system prompt and idle unload. The engine prefers Metal and falls back to explicit CPU device selection. Memory warnings cancel work and cap future context at 2048 for that session. Backgrounding and serious thermal pressure stop generation and release the model. Cancellation takes effect between native operations. Settings shows locally measured timing, token counts, generation speed, thermal state and estimated process footprint.

## Chats, memory and search

History supports full-text filtering, rename, delete and Markdown text export. The composer accepts UTF-8 text attachments. Basic Markdown, fenced code and code copying are native. Memory supports manual entries, a confirmation prompt for preference statements, editing, switches and JSON import/export. Retrieval selects up to three related memories using English words and adjacent Chinese characters. The global memory switch disables recall and suggestions.

Search is off by default. Pick Automatic or Always search using the globe. Automatic mode uses recency hints and a short local classification when needed. Before each request, review or edit the text and choose Search and answer or Answer offline.

- **SearXNG** — enter an authorized HTTPS search endpoint in Settings. Enable `json` in the server's `search.formats`. A bare origin uses `/search`. The app issues GET with `q` and `format=json`. [SearXNG API](https://docs.searxng.org/dev/search_api.html)
- **Brave Search** — select Brave, paste your subscription key and tap Save key. Save an empty value to remove the key. [Brave API](https://api-dashboard.search.brave.com/documentation/services/web-search)

One request supplies up to three deduplicated sources. Up to two allowlisted publisher pages can be read with bounded time and byte limits. Others retain clearly labelled snippets. Tap Sources to see the actual URL, available date and extracted text. JavaScript-only pages and redirects may only yield a snippet. The model can still misinterpret evidence. A failed search preserves the draft for another attempt or offline use.

## Architecture and privacy

SwiftUI provides navigation, native controls and the adaptive glass composer. SwiftData stores chats, memory and settings locally. The store and models are excluded from device backup. Search uses an ephemeral URLSession and Keychain. Explicit model downloads contact the chosen host and its HTTPS redirect destinations. Web search sends only the reviewed query, then requests eligible public pages. There is no analytics service, cloud sync, remote generation endpoint or command execution tool. Exported files contain readable text under your control.

`App/Engine.swift` owns inference. `Library.swift` and `GGUFHeader.swift` handle files and transfers. `Search.swift` contains providers and bounded page retrieval. `Records.swift` defines storage and recall. UI files use these components directly. English and Simplified Chinese use a String Catalog.

## Verification and contribution

Run `TEST_GGUF="/absolute/path/model.gguf" ./Scripts/test.sh` for host XCTest and a real generation smoke test. Without a model, model-dependent tests report skips. Use a small expendable model for the suite, which tests installation, checksum mismatch, truncation, cancellation and reloading. HTTP fixtures exercise real provider request construction and decoding without a paid key. The GitHub Actions workflow also builds an unsigned iPhone IPA. See [current verification and outstanding device checks](PROGRESS.md).

Original code and artwork use the [MIT License](LICENSE). See [third-party notices](THIRD_PARTY_NOTICES.md), [contributing](CONTRIBUTING.md) and [security reporting](SECURITY.md).


## Local image generation and public search (0.2)

Open **More → Image generation** and import a compiled SD 1.5 Core ML Resources folder into either the Realistic or Anime slot. The app runs one model and one image at a time, and supports prompt, negative prompt, steps, seed, cancellation and PNG export. Weights are imported separately. See the [conversion instructions and ModelScope sources](README.zh-CN.md#本地写实与动漫生图02).

Public search uses Bing's public search results without an account or key. Confirm the query from the globe control before sending it. Existing Brave and SearXNG configurations remain available. When public search is unavailable, the original draft remains available for offline use.
