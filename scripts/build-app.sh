#!/bin/bash

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CONFIGURATION="${1:-release}"
APP_DIR="$ROOT_DIR/build/StatsBar.app"
CONTENTS_DIR="$APP_DIR/Contents"
ICON_SOURCE="$ROOT_DIR/Resources/icon001.png"
ICONSET_DIR="$ROOT_DIR/build/AppIcon.iconset"
ICON_OUTPUT="$CONTENTS_DIR/Resources/AppIcon.icns"

SIGNING_IDENTITY="$(security find-identity -v -p codesigning | awk '$0 ~ /"R2-Tools Dev"$/ { print $2; exit }')"
if [[ -z "$SIGNING_IDENTITY" ]]; then
    echo 'Error: code signing identity "R2-Tools Dev" was not found in the keychain.' >&2
    exit 1
fi

cd "$ROOT_DIR"
swift build -c "$CONFIGURATION"

BIN_DIR="$(swift build -c "$CONFIGURATION" --show-bin-path)"

rm -rf "$APP_DIR"
mkdir -p "$CONTENTS_DIR/MacOS" "$CONTENTS_DIR/Resources"
cp "$BIN_DIR/StatsBar" "$CONTENTS_DIR/MacOS/StatsBar"
cp "$ROOT_DIR/Resources/Info.plist" "$CONTENTS_DIR/Info.plist"
cp "$ROOT_DIR/THIRD_PARTY_NOTICES.md" "$CONTENTS_DIR/Resources/THIRD_PARTY_NOTICES.md"
cp "$ROOT_DIR/Sources/StatsBar/Mouse/LICENSE-JayceMouse" "$CONTENTS_DIR/Resources/LICENSE-JayceMouse"

rm -rf "$ICONSET_DIR"
mkdir -p "$ICONSET_DIR"
sips -z 16 16 "$ICON_SOURCE" --out "$ICONSET_DIR/icon_16x16.png" >/dev/null
sips -z 32 32 "$ICON_SOURCE" --out "$ICONSET_DIR/icon_16x16@2x.png" >/dev/null
sips -z 32 32 "$ICON_SOURCE" --out "$ICONSET_DIR/icon_32x32.png" >/dev/null
sips -z 64 64 "$ICON_SOURCE" --out "$ICONSET_DIR/icon_32x32@2x.png" >/dev/null
sips -z 128 128 "$ICON_SOURCE" --out "$ICONSET_DIR/icon_128x128.png" >/dev/null
sips -z 256 256 "$ICON_SOURCE" --out "$ICONSET_DIR/icon_128x128@2x.png" >/dev/null
sips -z 256 256 "$ICON_SOURCE" --out "$ICONSET_DIR/icon_256x256.png" >/dev/null
sips -z 512 512 "$ICON_SOURCE" --out "$ICONSET_DIR/icon_256x256@2x.png" >/dev/null
sips -z 512 512 "$ICON_SOURCE" --out "$ICONSET_DIR/icon_512x512.png" >/dev/null
cp "$ICON_SOURCE" "$ICONSET_DIR/icon_512x512@2x.png"
iconutil -c icns "$ICONSET_DIR" -o "$ICON_OUTPUT"
rm -rf "$ICONSET_DIR"

codesign --force --deep --sign "$SIGNING_IDENTITY" --timestamp=none "$APP_DIR"
echo "$APP_DIR"
