#!/bin/bash
# Downloads and builds the LGPL ffmpeg and ffprobe that ship inside Pulldown.app.
# Result: vendor/ffmpeg/bin/{ffmpeg,ffprobe} plus the licences and the exact build settings.
#
# No GPL parts: no --enable-gpl, so no x264 or x265. H.264 and HEVC use Apple's VideoToolbox.
# LAME (LGPL) is linked in because ffmpeg has no MP3 encoder of its own.
set -euo pipefail
cd "$(dirname "$0")/.."

FFMPEG_VERSION=9.1
FFMPEG_SHA256=1a4d394ae63d190a526cd052eb4415c156b5c5e2df37efab41a7de0b8fde2433
LAME_VERSION=3.100
LAME_SHA256=ddfe36cab873794038ae2c1210557ad34857a4b6bdc515785d1da9e175b1da1e
MIN_MACOS=15.0

ROOT="$PWD"
WORK="$ROOT/vendor/src"
OUT="$ROOT/vendor/ffmpeg"
JOBS="$(sysctl -n hw.ncpu)"
export MACOSX_DEPLOYMENT_TARGET="$MIN_MACOS"

fetch() { # url file sha256
  [[ -f "$2" ]] || { curl -fL --retry 3 -o "$2.part" "$1"; mv "$2.part" "$2"; }
  local actual; actual="$(shasum -a 256 "$2" | cut -d' ' -f1)"
  echo "$(basename "$2") sha256 $actual"
  [[ -z "$3" || "$actual" == "$3" ]] || { echo "Checksum mismatch for $2" >&2; exit 1; }
}

mkdir -p "$WORK" "$OUT/bin" "$OUT/licences"
fetch "https://ffmpeg.org/releases/ffmpeg-$FFMPEG_VERSION.tar.xz" "$WORK/ffmpeg-$FFMPEG_VERSION.tar.xz" "$FFMPEG_SHA256"
fetch "https://downloads.sourceforge.net/project/lame/lame/$LAME_VERSION/lame-$LAME_VERSION.tar.gz" "$WORK/lame-$LAME_VERSION.tar.gz" "$LAME_SHA256"

cd "$WORK"
rm -rf "lame-$LAME_VERSION" "ffmpeg-$FFMPEG_VERSION" prefix
tar xf "lame-$LAME_VERSION.tar.gz"
tar xf "ffmpeg-$FFMPEG_VERSION.tar.xz"

cd "$WORK/lame-$LAME_VERSION"
# The symbol list names a function that no longer exists; the linker rejects it otherwise.
sed -i '' '/lame_init_old/d' include/libmp3lame.sym
./configure --prefix="$WORK/prefix" --build=aarch64-apple-darwin --disable-shared --enable-static \
  --disable-frontend --disable-decoder --disable-dependency-tracking CFLAGS="-O2 -arch arm64"
make -j"$JOBS"
make install

# Relative paths, so the build settings inside the binary name no folder of this Mac.
cd "$WORK/ffmpeg-$FFMPEG_VERSION"
CONFIG=(
  --arch=arm64 --enable-static --disable-shared
  --disable-autodetect --disable-doc --disable-debug --disable-ffplay --disable-network
  --enable-videotoolbox --enable-audiotoolbox --enable-zlib --enable-bzlib --enable-iconv
  --enable-libmp3lame --extra-libs=-liconv
)
./configure --prefix=../prefix "${CONFIG[@]}" \
  --extra-cflags="-I../prefix/include -mmacosx-version-min=$MIN_MACOS" \
  --extra-ldflags="-L../prefix/lib -mmacosx-version-min=$MIN_MACOS" \
  || { tail -40 ffbuild/config.log; exit 1; }
make -j"$JOBS" ffmpeg ffprobe

cp ffmpeg ffprobe "$OUT/bin/"
strip -x "$OUT/bin/ffmpeg" "$OUT/bin/ffprobe"
cp COPYING.LGPLv2.1 "$OUT/licences/FFmpeg-LGPL-2.1.txt"
cp "$WORK/lame-$LAME_VERSION/COPYING" "$OUT/licences/LAME-LGPL.txt"
{
  echo "FFmpeg $FFMPEG_VERSION, https://ffmpeg.org/releases/ffmpeg-$FFMPEG_VERSION.tar.xz"
  echo "LAME $LAME_VERSION, https://downloads.sourceforge.net/project/lame/lame/$LAME_VERSION/lame-$LAME_VERSION.tar.gz"
  echo "Configured with: ${CONFIG[*]}"
  echo "Built by scripts/build_ffmpeg.sh, without changes to the FFmpeg source."
} > "$OUT/licences/build-settings.txt"
"$OUT/bin/ffmpeg" -hide_banner -version | head -3
