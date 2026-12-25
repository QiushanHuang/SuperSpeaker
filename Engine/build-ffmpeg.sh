#!/bin/zsh
set -euo pipefail
cd -- "${0:A:h}/.."

version=8.0.3
archive="$PWD/.build/downloads/ffmpeg-$version.tar.xz"
source="$PWD/.build/ffmpeg-$version"
mkdir -p "${archive:h}" "$source"
if [[ ! -s "$archive" ]]; then
    curl --fail --location --silent --show-error --max-time 120 \
        "https://ffmpeg.org/releases/ffmpeg-$version.tar.xz" -o "$archive.part"
    mv "$archive.part" "$archive"
fi
printf '%s  %s\n' '6136812ea6d4e68bdba27e33c2a94382711cdf4f8602ffef056ff792bd6f9818' "$archive" | shasum -a 256 -c

# This separate executable links its own FFmpeg libraries and has no optional dependencies.
flags=(
    --disable-autodetect --disable-everything --disable-doc --disable-ffplay
    --disable-ffprobe --disable-avdevice --disable-shared --enable-static --enable-small
    --enable-protocol=pipe,file,http,tcp --enable-demuxer=pcm_s16le
    --enable-decoder=pcm_s16le --enable-encoder=aac --enable-muxer=hls,mpegts
    --enable-filter=aresample,aformat,anull,atrim
)
export MACOSX_DEPLOYMENT_TARGET=15.0
cd "$source"
if [[ ! -f configure ]]; then
    tar -xJf "$archive" --strip-components=1
fi

fingerprint=$(printf '%s\n' "$MACOSX_DEPLOYMENT_TARGET" "${flags[@]}" | shasum -a 256)
if [[ ! -x ffmpeg || ! -f superspeaker-build || "$(<superspeaker-build)" != "$fingerprint" || configure -nt ffmpeg ]]; then
    ./configure "${flags[@]}"
    make -j "$(sysctl -n hw.logicalcpu)" ffmpeg
    printf '%s\n' "$fingerprint" > superspeaker-build
fi

printf '%s\n' "MACOSX_DEPLOYMENT_TARGET=$MACOSX_DEPLOYMENT_TARGET" "./configure ${(j: :)flags}" 'make ffmpeg' > SuperSpeaker-build.txt
./ffmpeg -version | sed -n '1p'
