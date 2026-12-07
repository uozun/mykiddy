#!/bin/sh
set -eu

ROOT="$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)"
SCRATCH_PATH="/private/tmp/mykiddy-build"
APP_PATH="$ROOT/build/MyKiddy.app"

cd "$ROOT"
swift build -c release --product MyKiddy --scratch-path "$SCRATCH_PATH"
BIN_PATH="$(swift build -c release --show-bin-path --scratch-path "$SCRATCH_PATH")/MyKiddy"
mkdir -p "$APP_PATH/Contents/MacOS"
cp "$BIN_PATH" "$APP_PATH/Contents/MacOS/MyKiddy"
cp "$ROOT/macOS/Info.plist" "$APP_PATH/Contents/Info.plist"
# 猫の 3D モデル（作り直し＝scripts/cat/build.py）
mkdir -p "$APP_PATH/Contents/Resources"
cp "$ROOT/macOS/AppIcon.icns" "$APP_PATH/Contents/Resources/"
cp "$ROOT/assets/models/cat.usdz" "$ROOT/assets/models/cat-clips.json" \
   "$ROOT/assets/models/munchkin.usdz" "$ROOT/assets/models/munchkin-clips.json" \
   "$APP_PATH/Contents/Resources/"
# 寝ている間の目（まぶたを描き足した色の画像・作った猫だけ＝scripts/cat/eyelids.py）
for f in "$ROOT"/assets/models/*-eyes-*.png; do [ -e "$f" ] && cp "$f" "$APP_PATH/Contents/Resources/"; done
codesign --force --deep --sign - --identifier app.mykiddy "$APP_PATH"
echo "Built: $APP_PATH"
