#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

DEFAULT_TAG="b13683"
DEFAULT_SHA256="8167a2d23743b65a1dad01a1b1fcb0caccf2fbbc63cdbd0712c2c9e8c45470b6"
TAG="${LLAMA_CPP_TAG:-$DEFAULT_TAG}"
if [[ "$TAG" == "$DEFAULT_TAG" ]]; then
  SHA256="${LLAMA_CPP_SHA256:-$DEFAULT_SHA256}"
else
  SHA256="${LLAMA_CPP_SHA256:?set LLAMA_CPP_SHA256 to the official SHA-256 when overriding LLAMA_CPP_TAG}"
fi
if [[ ! "$SHA256" =~ ^[0-9a-fA-F]{64}$ ]]; then
  echo "Invalid SHA-256: $SHA256" >&2
  exit 1
fi

ARCHIVE="llama-${TAG}-xcframework.zip"
mkdir -p vendor/llama
cd vendor/llama
echo "Downloading llama.cpp ${TAG} XCFramework..."
curl --proto '=https' --tlsv1.2 -fL --retry 2 -o "$ARCHIVE" \
  "https://github.com/ggml-org/llama.cpp/releases/download/${TAG}/$ARCHIVE"
ACTUAL="$(shasum -a 256 "$ARCHIVE" | awk '{print $1}')"
EXPECTED="$(printf '%s' "$SHA256" | tr '[:upper:]' '[:lower:]')"
if [[ "$ACTUAL" != "$EXPECTED" ]]; then
  echo "SHA-256 mismatch for $ARCHIVE" >&2
  echo "expected: $EXPECTED" >&2
  echo "actual:   $ACTUAL" >&2
  rm -f "$ARCHIVE"
  exit 1
fi
echo "SHA-256 verified: $ACTUAL"
unzip -q -o "$ARCHIVE"
rm -f "$ARCHIVE"
echo "Done: vendor/llama/build-apple/llama.xcframework"
