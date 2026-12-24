#!/bin/bash
# 產生可以放上 GitHub Releases 的 dist/Eave-<版本>.dmg 與 .zip（Apple Silicon + Intel 通用版本）
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Resources/Info.plist)"
DIST="dist"
APP="${DIST}/Eave.app"

swift build -c release --arch arm64 --arch x86_64
BIN="$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)/Eave"

rm -rf "${DIST}"
mkdir -p "${APP}/Contents/MacOS" "${APP}/Contents/Resources"
cp "${BIN}" "${APP}/Contents/MacOS/Eave"
cp Resources/Info.plist "${APP}/Contents/Info.plist"

# 有 Developer ID 憑證就用它簽；沒有就用 ad-hoc。
# 刻意不使用 Apple Development 憑證：它的名稱含有個人 email，會跟著 app 一起公開。
IDENTITY="$(security find-identity -v -p codesigning 2>/dev/null | awk -F'"' '/Developer ID Application/ {print $2; exit}')"
if [ -z "${IDENTITY}" ]; then IDENTITY="-"; fi
codesign --force --sign "${IDENTITY}" "${APP}"

ZIP="${DIST}/Eave-${VERSION}.zip"
DMG="${DIST}/Eave-${VERSION}.dmg"
ditto -c -k --keepParent "${APP}" "${ZIP}"

STAGE="$(mktemp -d)"
cp -R "${APP}" "${STAGE}/"
ln -s /Applications "${STAGE}/Applications"
hdiutil create -volname "Eave" -srcfolder "${STAGE}" -ov -format UDZO "${DMG}" >/dev/null
rm -rf "${STAGE}"

echo "完成："
echo "  ${DMG}"
echo "  ${ZIP}"
echo "架構：$(lipo -archs "${APP}/Contents/MacOS/Eave")"
echo "簽章：${IDENTITY}"
