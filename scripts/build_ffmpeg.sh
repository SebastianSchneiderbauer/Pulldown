#!/bin/bash
# Downloads and builds the LGPL ffmpeg and ffprobe that ship inside Pulldown.app.
# Result: vendor/ffmpeg/bin/{ffmpeg,ffprobe} plus the licences and the exact build settings.
#
# No GPL parts: no --enable-gpl, so no x264 or x265. H.264 and HEVC use Apple's VideoToolbox.
# LAME (LGPL) is linked in because ffmpeg has no MP3 encoder of its own. libwebp, libvpx and libopus
# (all BSD) write WebP pictures and WebM video.
set -euo pipefail
cd "$(dirname "$0")/.."

FFMPEG_VERSION=9.1
FFMPEG_SHA256=1a4d394ae63d190a526cd052eb4415c156b5c5e2df37efab41a7de0b8fde2433
LAME_VERSION=3.100
LAME_SHA256=ddfe36cab873794038ae2c1210557ad34857a4b6bdc515785d1da9e175b1da1e
WEBP_VERSION=1.6.0
WEBP_SHA256=e4ab7009bf0629fd11982d4c2aa83964cf244cffba7347ecd39019a9e38c4564
VPX_VERSION=1.17.0
VPX_SHA256=1020f184046187baa2985dbde38e0691f49c44088bca7a1842b0236c6081dc0a
OPUS_VERSION=1.6.1
OPUS_SHA256=6ffcb593207be92584df15b32466ed64bbec99109f007c82205f0194572411a1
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
fetch "https://storage.googleapis.com/downloads.webmproject.org/releases/webp/libwebp-$WEBP_VERSION.tar.gz" "$WORK/libwebp-$WEBP_VERSION.tar.gz" "$WEBP_SHA256"
fetch "https://github.com/webmproject/libvpx/archive/refs/tags/v$VPX_VERSION.tar.gz" "$WORK/libvpx-$VPX_VERSION.tar.gz" "$VPX_SHA256"
fetch "https://downloads.xiph.org/releases/opus/opus-$OPUS_VERSION.tar.gz" "$WORK/opus-$OPUS_VERSION.tar.gz" "$OPUS_SHA256"

cd "$WORK"
rm -rf "lame-$LAME_VERSION" "libwebp-$WEBP_VERSION" "libvpx-$VPX_VERSION" "opus-$OPUS_VERSION" "ffmpeg-$FFMPEG_VERSION" prefix
for lib in "libwebp-$WEBP_VERSION" "libvpx-$VPX_VERSION" "opus-$OPUS_VERSION"; do tar xf "$lib.tar.gz"; done
tar xf "lame-$LAME_VERSION.tar.gz"
tar xf "ffmpeg-$FFMPEG_VERSION.tar.xz"

cd "$WORK/lame-$LAME_VERSION"
# The symbol list names a function that no longer exists; the linker rejects it otherwise.
sed -i '' '/lame_init_old/d' include/libmp3lame.sym
./configure --prefix="$WORK/prefix" --build=aarch64-apple-darwin --disable-shared --enable-static \
  --disable-frontend --disable-decoder --disable-dependency-tracking CFLAGS="-O2 -arch arm64"
make -j"$JOBS"
make install

AUTOTOOLS=(--prefix="$WORK/prefix" --build=aarch64-apple-darwin --disable-shared --enable-static --disable-dependency-tracking)
cd "$WORK/libwebp-$WEBP_VERSION"
./configure "${AUTOTOOLS[@]}" --enable-libwebpmux --disable-libwebpdemux --disable-libwebpdecoder \
  --disable-gl --disable-sdl --disable-png --disable-jpeg --disable-tiff --disable-gif --disable-wic CFLAGS="-O2 -arch arm64"
make -j"$JOBS" -C sharpyuv install
make -j"$JOBS" -C src install

cd "$WORK/opus-$OPUS_VERSION"
./configure "${AUTOTOOLS[@]}" --disable-doc --disable-extra-programs CFLAGS="-O2 -arch arm64"
make -j"$JOBS"
make install

cd "$WORK/libvpx-$VPX_VERSION"
./configure --prefix="$WORK/prefix" --target=arm64-darwin24-gcc --enable-pic --disable-shared --enable-static \
  --disable-examples --disable-tools --disable-docs --disable-unit-tests --enable-vp9-highbitdepth
make -j"$JOBS"
make install

# ffmpeg asks pkg-config for the libraries, which a plain Mac doesn't have. This answers for just these.
cat > "$WORK/pkg-config" <<'SCRIPT'
#!/bin/bash
libs=""; flags=0; wants_libs=0
for a in "$@"; do case "$a" in
  --version) echo 1.0; exit 0 ;;
  --cflags*) flags=1 ;;
  --libs*) wants_libs=1 ;;
  *libwebpmux*) libs="-lwebpmux -lwebp -lsharpyuv -lm" ;;
  *libwebp*) libs="-lwebp -lsharpyuv -lm" ;;
  opus*) libs="-lopus -lm" ;;
  vpx*) libs="-lvpx -lm -lpthread" ;;
esac; done
[[ -n "$libs" ]] || exit 1
out=""
[[ $flags == 1 ]] && out="-I../prefix/include/opus"
[[ $wants_libs == 1 ]] && out="$out $libs"
echo "$out"
exit 0
SCRIPT
chmod +x "$WORK/pkg-config"

# Relative paths, so the build settings inside the binary name no folder of this Mac.
cd "$WORK/ffmpeg-$FFMPEG_VERSION"
CONFIG=(
  --arch=arm64 --enable-static --disable-shared
  --disable-autodetect --disable-doc --disable-debug --disable-ffplay --disable-network
  --enable-videotoolbox --enable-audiotoolbox --enable-zlib --enable-bzlib --enable-iconv
  --enable-libmp3lame --enable-libwebp --enable-libvpx --enable-libopus --extra-libs=-liconv
)
./configure --prefix=../prefix --pkg-config=../pkg-config "${CONFIG[@]}" \
  --extra-cflags="-I../prefix/include -mmacosx-version-min=$MIN_MACOS" \
  --extra-ldflags="-L../prefix/lib -mmacosx-version-min=$MIN_MACOS" \
  || { tail -40 ffbuild/config.log; exit 1; }
make -j"$JOBS" ffmpeg ffprobe

cp ffmpeg ffprobe "$OUT/bin/"
strip -x "$OUT/bin/ffmpeg" "$OUT/bin/ffprobe"
cp COPYING.LGPLv2.1 "$OUT/licences/FFmpeg-LGPL-2.1.txt"
cp "$WORK/lame-$LAME_VERSION/COPYING" "$OUT/licences/LAME-LGPL.txt"
cp "$WORK/libwebp-$WEBP_VERSION/COPYING" "$OUT/licences/libwebp-BSD.txt"
cp "$WORK/libvpx-$VPX_VERSION/LICENSE" "$OUT/licences/libvpx-BSD.txt"
cp "$WORK/opus-$OPUS_VERSION/COPYING" "$OUT/licences/Opus-BSD.txt"
{
  echo "FFmpeg $FFMPEG_VERSION, https://ffmpeg.org/releases/ffmpeg-$FFMPEG_VERSION.tar.xz"
  echo "LAME $LAME_VERSION, https://downloads.sourceforge.net/project/lame/lame/$LAME_VERSION/lame-$LAME_VERSION.tar.gz"
  echo "libwebp $WEBP_VERSION, https://storage.googleapis.com/downloads.webmproject.org/releases/webp/libwebp-$WEBP_VERSION.tar.gz"
  echo "libvpx $VPX_VERSION, https://github.com/webmproject/libvpx/archive/refs/tags/v$VPX_VERSION.tar.gz"
  echo "Opus $OPUS_VERSION, https://downloads.xiph.org/releases/opus/opus-$OPUS_VERSION.tar.gz"
  echo "Configured with: ${CONFIG[*]}"
  echo "Built by scripts/build_ffmpeg.sh, without changes to the FFmpeg source."
} > "$OUT/licences/build-settings.txt"
"$OUT/bin/ffmpeg" -hide_banner -version | head -3
