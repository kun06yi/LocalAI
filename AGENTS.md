# Development constraints

- Target native iPhone, iOS 26+, SwiftUI and SwiftData. Keep one llama.cpp engine with actor-isolated ownership.
- Keep the pinned XCFramework URL, checksum, linked API and notices in sync.
- Preserve offline chat. Search must be opt-in with a visible query. Secrets belong in Keychain.
- Keep externally supplied text inert and constrain network, context, disk and memory use.
- Use real model tests and report their platform. Keep signing material, weights and application data out of Git.
- Record current verification status and open issues in PROGRESS.md. Do not push or publish without authorization.

