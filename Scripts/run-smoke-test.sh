#!/bin/bash
# 编译并运行无界面的引擎自检程序。
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
NAME="MacKTV-SmokeTest"
APP="$ROOT/build/$NAME.app"
SDK="$(xcrun --sdk macosx --show-sdk-path)"
ARCH="$(uname -m)"
WAV="${1:-$ROOT/build/test-tone.wav}"
MODE="${2:-smoke}"
MINUTES="${3:-15}"

if [ ! -f "$WAV" ]; then
  echo "找不到测试音频: $WAV" >&2
  exit 1
fi

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

swiftc \
  -sdk "$SDK" \
  -target "$ARCH-apple-macosx14.0" \
  -swift-version 5 \
  -O \
  -module-name MacKTVSmokeTest \
  "$ROOT"/App/AppModel.swift \
  "$ROOT"/App/AppSettings.swift \
  "$ROOT"/App/AppConfiguration.swift \
  "$ROOT"/Audio/*.swift \
  "$ROOT"/Music/*.swift \
  "$ROOT"/Effects/*.swift \
  "$ROOT"/Tests/EngineSmokeTest.swift \
  -o "$APP/Contents/MacOS/$NAME"

cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
codesign --force --sign - --options runtime --timestamp=none \
  --entitlements "$ROOT/Resources/MacKTV.entitlements" "$APP"

"$APP/Contents/MacOS/$NAME" "$WAV" "$MODE" "$MINUTES"
