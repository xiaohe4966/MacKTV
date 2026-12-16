#!/bin/bash
# 打包 MacKTV：Release 构建 → .zip（保留 bundle 结构）→ .dmg → SHA-256 校验和。
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BUILD="$ROOT/build"
DIST="$ROOT/dist"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$ROOT/Resources/Info.plist")"
ARCH="$(uname -m)"
NAME="MacKTV-$VERSION-macOS-$ARCH"

mkdir -p "$DIST"

echo "==> 构建 Release"
"$ROOT/Scripts/build-app.sh" >/dev/null

echo "==> 打包 zip"
rm -f "$DIST/$NAME.zip"
ditto -c -k --keepParent "$BUILD/MacKTV.app" "$DIST/$NAME.zip"

echo "==> 制作 dmg"
rm -f "$DIST/$NAME.dmg"
hdiutil create -volname "MacKTV $VERSION" -srcfolder "$BUILD/MacKTV.app" \
  -ov -format UDZO -quiet "$DIST/$NAME.dmg"

echo "==> 生成校验和"
cd "$DIST"
shasum -a 256 "$NAME.zip" "$NAME.dmg" > "$NAME.sha256"

echo "==> 产物"
ls -lh "$DIST"
cat "$NAME.sha256"
