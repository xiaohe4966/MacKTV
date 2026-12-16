#!/bin/bash
# 编译 MacKTV 并组装成可运行的 .app（无 Xcode 环境）。
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_NAME="MacKTV"
BUILD_DIR="$ROOT/build"
APP="$BUILD_DIR/$APP_NAME.app"
SDK="$(xcrun --sdk macosx --show-sdk-path)"
ARCH="$(uname -m)"
DEPLOY_TARGET="14.0"

SOURCES=()
while IFS= read -r file; do
  SOURCES+=("$file")
done < <(find "$ROOT/App" "$ROOT/Audio" "$ROOT/Music" "$ROOT/Views" "$ROOT/Effects" -name '*.swift' -type f | sort)

if [ "${#SOURCES[@]}" -eq 0 ]; then
  echo "未找到任何 Swift 源文件。" >&2
  exit 1
fi

echo "==> 清理旧产物"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

echo "==> 编译 ($ARCH / macOS $DEPLOY_TARGET / SDK $(basename "$SDK"))"
echo "    源文件 ${#SOURCES[@]} 个"
swiftc \
  -sdk "$SDK" \
  -target "$ARCH-apple-macosx$DEPLOY_TARGET" \
  -swift-version 5 \
  -O -whole-module-optimization \
  -module-name MacKTV \
  "${SOURCES[@]}" \
  -o "$APP/Contents/MacOS/$APP_NAME"

echo "==> 写入 Info.plist 与 entitlements"
cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
cp "$ROOT/Resources/MacKTV.entitlements" "$APP/Contents/Resources/MacKTV.entitlements"
if [ -f "$ROOT/Resources/AppIcon.icns" ]; then
  cp "$ROOT/Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
fi

echo "==> Ad-hoc 签名（Hardened Runtime）"
codesign --force --sign - --options runtime --timestamp=none \
  --entitlements "$ROOT/Resources/MacKTV.entitlements" "$APP"
codesign --verify --verbose=2 "$APP" 2>&1 | sed 's/^/    /'

echo "==> 构建完成: $APP"
echo "    运行: open \"$APP\""
