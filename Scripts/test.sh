#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
framework="$PWD/Vendor/b10000/build-apple/llama.xcframework/macos-arm64_x86_64"
test -d "$framework" || ./Scripts/bootstrap.sh
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
dev="$(xcode-select -p)/Platforms/MacOSX.platform/Developer"
bundle="$tmp/CoreTests.xctest/Contents"
mkdir -p "$bundle/MacOS"
cat > "$bundle/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict><key>CFBundleIdentifier</key><string>org.localai.tests</string><key>CFBundleExecutable</key><string>CoreTests</string><key>CFBundlePackageType</key><string>BNDL</string></dict></plist>
PLIST
args=(-swift-version 5 -module-cache-path "$tmp/cache" -F "$framework" -framework llama -Xlinker -rpath -Xlinker "$framework")
# Xcode macro hosts already run inside the enclosing sandbox on constrained build hosts.
if [[ -n "$(printenv LOCALAI_NESTED_BUILD || true)" ]]; then args+=(-Xfrontend -disable-sandbox); fi
xcrun swiftc -target "$(uname -m)-apple-macos15.0" -emit-library -module-name CoreTests -I "$dev/usr/lib" -L "$dev/usr/lib" -Xlinker -rpath -Xlinker "$dev/usr/lib" -F "$dev/Library/Frameworks" -framework XCTest -Xlinker -rpath -Xlinker "$dev/Library/Frameworks" "${args[@]}" App/{Engine,GGUFHeader,Library,Records,Search}.swift Tests/{CoreTests,SearchAdapterTests}.swift -o "$bundle/MacOS/CoreTests"
xcrun xctest "$tmp/CoreTests.xctest"
if [[ -n "$(printenv TEST_GGUF || true)" ]]; then
    xcrun swiftc "${args[@]}" App/Engine.swift Tests/EngineSmoke.swift -o "$tmp/smoke"
    "$tmp/smoke" "$TEST_GGUF"
fi

