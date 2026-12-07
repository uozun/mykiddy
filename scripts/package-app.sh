#!/bin/sh
# 配る用の build/MyKiddy.zip を作る（Apple シリコンと Intel の両方で動くアプリ・ライセンス入り）。
set -eu

ROOT="$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)"
WORK="/private/tmp/mykiddy-package"
APP="$WORK/MyKiddy.app"
cd "$ROOT"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$ROOT/build"
for arch in arm64 x86_64; do
    swift build -c release --product MyKiddy --triple "$arch-apple-macosx15.0" --scratch-path "$WORK/$arch"
    cp "$(swift build -c release --triple "$arch-apple-macosx15.0" --scratch-path "$WORK/$arch" --show-bin-path)/MyKiddy" "$WORK/MyKiddy-$arch"
done
lipo -create "$WORK/MyKiddy-arm64" "$WORK/MyKiddy-x86_64" -output "$APP/Contents/MacOS/MyKiddy"
strip -S -x "$APP/Contents/MacOS/MyKiddy"
cp macOS/Info.plist "$APP/Contents/Info.plist"
cp assets/models/cat.usdz assets/models/cat-clips.json assets/models/munchkin.usdz assets/models/munchkin-clips.json \
   assets/models/*-eyes-*.png macOS/AppIcon.icns LICENSE "$APP/Contents/Resources/"
codesign --force --sign - --identifier app.mykiddy "$APP"
codesign --verify --strict "$APP"
rm -f "$ROOT/build/MyKiddy.zip"
ditto -c -k --norsrc --keepParent "$APP" "$ROOT/build/MyKiddy.zip"
echo "Built: $ROOT/build/MyKiddy.zip"
