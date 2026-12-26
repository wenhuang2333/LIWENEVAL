#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

MOD_NAME="$(awk -F'"' '/^name[[:space:]]*=/{print $2; exit}' moon.mod)"

echo "==> Building Wasm-GC release foreign library (${MOD_NAME})..."
moon build --target wasm-gc --release --strip

echo "==> Building ESM JS fallback foreign library (${MOD_NAME})..."
moon build --target js --release

mkdir -p web/dist
cp "_build/wasm-gc/release/build/${MOD_NAME}/ffi/wasm/wasm.wasm" web/dist/liweneval.wasm
cp "_build/js/release/build/${MOD_NAME}/ffi/wasm/wasm.js" web/dist/liweneval.js

RAW_SIZE=$(wc -c < web/dist/liweneval.wasm | tr -d ' ')
GZIP_SIZE=$(gzip -c web/dist/liweneval.wasm | wc -c | tr -d ' ')
echo "==> Wasm-GC raw: ${RAW_SIZE} bytes | gzipped: ${GZIP_SIZE} bytes (budget: 122880 bytes)"
if [ "$GZIP_SIZE" -ge 122880 ]; then
  echo "ERROR: Wasm-GC gzipped size exceeds 120KB budget!" >&2
  exit 1
fi
echo "==> Web artifacts synced to web/dist/ successfully."
