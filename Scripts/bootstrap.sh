#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
archive=$(mktemp -d)
trap 'rm -rf "$archive"' EXIT
url=https://github.com/ggml-org/llama.cpp/releases/download/b10000/llama-b10000-xcframework.zip
curl --proto '=https' --proto-redir '=https' --fail --location --retry 3 --max-time 600 "$url" -o "$archive/llama.zip"
(cd "$archive" && echo '325b862774bfbb19d3002449d895b174f6f4c9a681bbd689d2c74c0c0b73d0bb  llama.zip' | shasum -a 256 -c -)
mkdir -p Vendor/b10000
ditto -x -k "$archive/llama.zip" Vendor/b10000

