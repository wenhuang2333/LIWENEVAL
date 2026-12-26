#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

echo "==> 1. Format & .mbti contract check"
moon fmt --check
moon info

echo "==> 2. Strict check & unit/QuickCheck tests across all 4 targets"
moon check --target all --deny-warn
moon test --target all --deny-warn

echo "==> 3. Native adapters workspace build & real filesystem verification"
moon -C adapters check --target native --deny-warn
moon -C adapters build --target native --release

echo "==> 4. CLI Cram end-to-end tests"
moon testcli test tests/cli

echo "==> 5. Wasm-GC + JS Playground build & <120KB bundle check"
bash scripts/build_web.sh

echo "==> 6. Statistical differential oracle verification"
python3 scripts/verify_stats.py --binary _build/native/release/build/zhanshishan/liweneval/cmd/liweneval/liweneval.exe

echo "==> ALL ENGINEERING CHECKS GREEN!"
