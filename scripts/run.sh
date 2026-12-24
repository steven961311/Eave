#!/bin/bash
# 編譯後重新啟動 Eave
set -euo pipefail
cd "$(dirname "$0")/.."
bash scripts/build.sh
pkill -x Eave 2>/dev/null || true
sleep 0.3
open build/Eave.app
echo "Eave 已啟動"
