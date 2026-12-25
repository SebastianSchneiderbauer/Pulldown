#!/bin/bash
# Builds dist/Pulldown.app (Apple Silicon, release) and signs it.
#
#   scripts/build_app.sh                 ad-hoc signature (runs on this Mac)
#   SIGN_IDENTITY="Developer ID Application: …" scripts/build_app.sh
#                                        Developer ID + hardened runtime, ready for notarisation
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="${VERSION:-0.1.0}"
BUILD="${BUILD_NUMBER:-$(git rev-list --count HEAD 2>/dev/null || echo 1)}"
APP=dist/Pulldown.app
CONFIG="${CONFIG:-release}" # CONFIG=debug builds faster while developing
[[ -x vendor/ffmpeg/bin/ffmpeg ]] || scripts/build_ffmpeg.sh

# Its own folder: `swift build` and `swift test` spoil each other's cached manifest with the Command Line Tools.
BUILD_ARGS=(-c "$CONFIG" --arch arm64 --scratch-path .build/app)
swift build "${BUILD_ARGS[@]}"
BIN="$(swift build "${BUILD_ARGS[@]}" --show-bin-path)"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Helpers" "$APP/Contents/Resources/licences"
cp "$BIN/Pulldown" "$APP/Contents/MacOS/"
cp "$BIN/pulldown-edit" vendor/ffmpeg/bin/ffmpeg vendor/ffmpeg/bin/ffprobe "$APP/Contents/Helpers/"
cp Sources/Pulldown/Resources/*.json "$APP/Contents/Resources/"
cp vendor/ffmpeg/licences/* "$APP/Contents/Resources/licences/"
sed -e "s/__VERSION__/$VERSION/" -e "s/__BUILD__/$BUILD/" Packaging/Info.plist > "$APP/Contents/Info.plist"
printf 'APPL????' > "$APP/Contents/PkgInfo"

if [[ -f scripts/make_icon.swift ]]; then
  ICONSET="$(mktemp -d)/AppIcon.iconset"
  swift scripts/make_icon.swift "$ICONSET"
  iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"
fi
strip -x "$APP/Contents/MacOS/Pulldown" "$APP/Contents/Helpers/pulldown-edit" 2>/dev/null || true

# Inside out: the helpers first, then the app around them.
sign() {
  if [[ -n "${SIGN_IDENTITY:-}" ]]; then codesign --force --options runtime --timestamp "$@"
  else codesign --force "$@"; fi
}
for tool in ffmpeg ffprobe pulldown-edit; do sign --sign "${SIGN_IDENTITY:--}" "$APP/Contents/Helpers/$tool"; done
sign --entitlements Packaging/Pulldown.entitlements --sign "${SIGN_IDENTITY:--}" "$APP"
codesign --verify --strict --deep "$APP"
echo "Built $APP ($(du -sh "$APP" | cut -f1))"
