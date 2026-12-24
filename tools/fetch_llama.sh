#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
TAG="${LLAMA_CPP_TAG:-b13683}"
mkdir -p vendor/llama
cd vendor/llama
echo "Downloading llama.cpp ${TAG} XCFramework..."
curl -fL --retry 2 -o "llama-${TAG}-xcframework.zip" \
  "https://github.com/ggml-org/llama.cpp/releases/download/${TAG}/llama-${TAG}-xcframework.zip"
unzip -q -o "llama-${TAG}-xcframework.zip"
rm -f "llama-${TAG}-xcframework.zip"
echo "Done: vendor/llama/build-apple/llama.xcframework"
