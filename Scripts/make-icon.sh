#!/bin/bash
# 生成 MacKTV 应用图标：绘制 1024×1024 源图 → 生成 .iconset → 打包成 .icns。
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WORK="$ROOT/build/icon"
ICONSET="$WORK/AppIcon.iconset"
ICNS="$ROOT/Resources/AppIcon.icns"

mkdir -p "$WORK" "$ICONSET"

echo "==> 编译图标生成器"
swiftc -O -swift-version 5 \
  -sdk "$(xcrun --sdk macosx --show-sdk-path)" \
  -target "$(uname -m)-apple-macosx14.0" \
  "$ROOT/Scripts/make-icon.swift" -o "$WORK/make-icon"

echo "==> 绘制 1024×1024 源图"
"$WORK/make-icon" "$WORK/source-1024.png"
sips -z 1024 1024 "$WORK/source-1024.png" --out "$WORK/AppIcon-1024.png" >/dev/null

echo "==> 生成 iconset"
rm -rf "$ICONSET"
mkdir -p "$ICONSET"
for spec in "16:icon_16x16.png" "32:icon_16x16@2x.png" "32:icon_32x32.png" "64:icon_32x32@2x.png" \
            "128:icon_128x128.png" "256:icon_128x128@2x.png" "256:icon_256x256.png" \
            "512:icon_256x256@2x.png" "512:icon_512x512.png" "1024:icon_512x512@2x.png"; do
  size="${spec%%:*}"
  name="${spec##*:}"
  sips -z "$size" "$size" "$WORK/AppIcon-1024.png" --out "$ICONSET/$name" >/dev/null
done

echo "==> 打包 icns"
iconutil -c icns "$ICONSET" -o "$ICNS"
echo "已生成 $ICNS"
