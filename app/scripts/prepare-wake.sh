#!/bin/sh
# Only the optional voice-activation build uses this SDK. Fetch data at build
# time, verify before extraction, and keep every generated file out of git.
set -eu
cd "$(dirname "$0")/.."
mkdir -p .build/wake/downloads
cd .build/wake
get() {
  file="downloads/$1"
  if ! [ -f "$file" ] || ! echo "$2  $file" | shasum -a 256 -c - >/dev/null 2>&1; then
    curl --proto '=https' --proto-redir '=https' -fsSL --retry 2 --max-time 180 "$3" -o "$file.tmp"
    echo "$2  $file.tmp" | shasum -a 256 -c -
    mv "$file.tmp" "$file"
  fi
}
sdk=sherpa-onnx-v2.0.4-osx-universal2-static-no-tts-lib
model=sherpa-onnx-kws-zipformer-zh-en-3M-2025-12-20
releases=https://github.com/k2-fsa/sherpa-onnx/releases/download
source=https://raw.githubusercontent.com/k2-fsa/sherpa-onnx/v2.0.4
ort=https://raw.githubusercontent.com/microsoft/onnxruntime/v1.28.2
get sdk.tar.bz2 3e54adae580d3a170d18f200d3fcc24da48de33e82570508343f15f412fbccc2 "$releases/v2.0.4/$sdk.tar.bz2"
get c-api.h 584fab7e0a2e5efc2655fcf181f5949bf2fb506fbec0994c042cdf57b3ed277b "$source/sherpa-onnx/c-api/c-api.h"
get model.tar.bz2 68447f4fbc67e70eee3a93961f36e81e98f47aef73ce7e7ca00885c6cd3616a6 "$releases/kws-models/$model.tar.bz2"
get sherpa-license.txt cfc7749b96f63bd31c3c42b5c471bf756814053e847c10f3eb003417bc523d30 "$source/LICENSE"
get ort-license.txt 2f07c72751aed99790b8a4869cf2311df85a860b22ded05fa22803587a48922c "$ort/LICENSE"
get ort-notices.txt 0e07b95f3a8d6230037707c5c4a2b554d12c4cb67369669ac255635528ffcee2 "$ort/ThirdPartyNotices.txt"
mkdir -p include Wake
tar -xjf downloads/sdk.tar.bz2 --strip-components 1 "$sdk/lib"
cp downloads/c-api.h include/
echo 'module SherpaWake [system] { header "c-api.h" export * }' > include/module.modulemap
tar -xjf downloads/model.tar.bz2 -C Wake --strip-components 1 "$model/tokens.txt" "$model/en.phone" \
  "$model/encoder-epoch-13-avg-2-chunk-8-left-64.int8.onnx" "$model/decoder-epoch-13-avg-2-chunk-8-left-64.onnx" \
  "$model/joiner-epoch-13-avg-2-chunk-8-left-64.int8.onnx"
cp downloads/sherpa-license.txt downloads/ort-license.txt downloads/ort-notices.txt Wake/
