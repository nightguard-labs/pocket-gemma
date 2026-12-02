#!/bin/bash
# Fetches llama.cpp's Apple framework and generates the Xcode project.
# Optional: ./setup.sh --model  also downloads the tested model (5.3 GB).
set -euo pipefail
cd "$(dirname "$0")"
LLAMA_TAG="b12909"   # tested release; newer ones may change the C API
command -v xcodegen >/dev/null || { echo "Install xcodegen first:  brew install xcodegen"; exit 1; }
if [ ! -d vendor/build-apple/llama.xcframework ]; then
  mkdir -p vendor && cd vendor
  curl -fL -o llama.zip "https://github.com/ggml-org/llama.cpp/releases/download/${LLAMA_TAG}/llama-${LLAMA_TAG}-xcframework.zip"
  unzip -q llama.zip && rm llama.zip && cd ..
fi
xcodegen generate
if [ "${1:-}" = "--model" ]; then
  mkdir -p models
  curl -fL -C - -o models/gemma-4-E4B-Q4_K_M.gguf \
    "https://huggingface.co/llmfan46/gemma-4-E4B-it-ultra-uncensored-heretic-GGUF/resolve/main/gemma-4-E4B-it-ultra-uncensored-heretic-Q4_K_M.gguf"
  echo "expected sha256: f9dbbe3bdf396f65aec4e801516a1b868a510d96225417a8aa06763e3c5b97dc"
  shasum -a 256 models/gemma-4-E4B-Q4_K_M.gguf
fi
echo "Done. Open PocketGemma.xcodeproj, set your team under Signing, and run on your iPhone."
