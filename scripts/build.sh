#!/bin/bash
# 編譯 Eave 並組成 build/Eave.app
set -euo pipefail
cd "$(dirname "$0")/.."

swift build -c release
BIN="$(swift build -c release --show-bin-path)/Eave"

APP="build/Eave.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Eave"
cp Resources/Info.plist "$APP/Contents/Info.plist"

# 有 Apple Development 憑證就用它簽（權限不會每次重問），沒有就用 ad-hoc
IDENTITY="$(security find-identity -v -p codesigning 2>/dev/null | awk -F'"' '/Apple Development/ {print $2; exit}')"
if [ -z "$IDENTITY" ]; then IDENTITY="-"; fi
codesign --force --sign "$IDENTITY" "$APP"
echo "已建立 ${APP}（簽章：${IDENTITY}）"
