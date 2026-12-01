#!/bin/sh
# Bink-only static FFmpeg for the Apple targets (the game's videos: bink.cpp). Sources: ~/mafia2-re-data/src/ffmpeg
# (release/7.1). Output: ~/mafia2-re-data/<platform>/ffmpeg, which src/native/Makefile picks up when it exists.
# usage: apple/build-ffmpeg.sh macos|ios|iossim
set -e
P=${1:?macos, ios or iossim}
D=${M2_DATA:-$HOME/mafia2-re-data}
SRC=$D/src/ffmpeg
OUT=$D/$P/ffmpeg
B=$D/src/ffmpeg-build-$P
case $P in
  macos)  SDK=macosx;          MIN=-mmacosx-version-min=13.0 ;;
  ios)    SDK=iphoneos;        MIN=-mios-version-min=16.0 ;;
  iossim) SDK=iphonesimulator; MIN=-mios-simulator-version-min=16.0 ;;
  *) echo "unknown platform $P"; exit 1 ;;
esac
SYSROOT=$(xcrun --sdk $SDK --show-sdk-path)
CC="$(xcrun --sdk $SDK --find clang)"
rm -rf "$B"; mkdir -p "$B"; cd "$B"
"$SRC/configure" --prefix="$OUT" --enable-cross-compile --target-os=darwin --arch=aarch64 \
  --cc="$CC" --extra-cflags="-arch arm64 -isysroot $SYSROOT $MIN" --extra-ldflags="-arch arm64 -isysroot $SYSROOT $MIN" \
  --enable-static --disable-shared --disable-programs --disable-doc --disable-network --disable-autodetect \
  --disable-everything --enable-avformat --enable-avcodec --enable-avutil \
  --disable-avdevice --disable-avfilter --disable-swscale --disable-swresample --disable-postproc \
  --enable-demuxer=bink --enable-decoder=bink,binkaudio_rdft,binkaudio_dct --enable-protocol=file \
  > configure.log 2>&1 || { tail -20 configure.log; exit 1; }
make -j"$(sysctl -n hw.ncpu)" > make.log 2>&1 || { tail -20 make.log; exit 1; }
make install > install.log 2>&1
echo "ffmpeg for $P in $OUT"
