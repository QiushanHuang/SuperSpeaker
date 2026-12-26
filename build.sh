#!/bin/zsh
set -euo pipefail
cd -- "${0:A:h}"

root="$PWD"
app="${SUPERSPEAKER_OUTPUT:-$root/dist/超级音箱.app}"
identity="${CODESIGN_IDENTITY:--}"
mkdir -p "$root/.build/previous" "${app:h}"
stage=$(mktemp -d "$root/.build/standalone.XXXXXX")
trap 'rm -rf -- "$stage"' EXIT

# Each build writes to a different directory.
./Engine/build-audiosync.sh > "$root/.build/audiosync-build.log" 2>&1 &
audio_job=$!
./Engine/build-ffmpeg.sh > "$root/.build/ffmpeg-build.log" 2>&1 &
encoder_job=$!
audio_status=0
encoder_status=0
wait "$audio_job" || audio_status=$?
wait "$encoder_job" || encoder_status=$?
if (( audio_status != 0 || encoder_status != 0 )); then
    (( audio_status == 0 )) || tail -60 "$root/.build/audiosync-build.log" >&2
    (( encoder_status == 0 )) || tail -60 "$root/.build/ffmpeg-build.log" >&2
    exit 1
fi

candidate="$stage/超级音箱.app"
contents="$candidate/Contents"
resources="$contents/Resources"
notices="$resources/ThirdParty"
upstream="$root/.build/audiosync-v0.9.4"
encoder="$root/.build/ffmpeg-8.0.3"
mkdir -p "$contents/MacOS" "$contents/Helpers" "$notices/Sources" "$stage/AppIcon.iconset"

cp "$root/Assets/Info.plist" "$contents/Info.plist"
cp -R "$root"/Assets/{en,zh-Hans}.lproj "$resources/"
binary=$(cat "$root/.build/panel-binary-path")
cp "$binary" "$contents/MacOS/SuperSpeaker"
cp "$encoder/ffmpeg" "$contents/Helpers/ffmpeg"
xcrun swift Assets/RenderIcon.swift "$stage/AppIcon.iconset"
/usr/bin/iconutil -c icns "$stage/AppIcon.iconset" -o "$resources/AppIcon.icns"

cp "$upstream/LICENSE" "$notices/AudioSync-GPL-3.0.txt"
cp "$upstream/THIRD_PARTY_NOTICES.md" "$notices/AudioSync-THIRD_PARTY_NOTICES.md"
cp -R "$upstream/core/target/universal-apple-darwin/release/licenses/rust" "$notices/Rust"
rust_docs="$(rustc --print sysroot)/share/doc/rustc"
if [[ -f "$rust_docs/COPYRIGHT-library.html" ]]; then
    mkdir -p "$notices/Rust/licenses"
    cp "$rust_docs/COPYRIGHT-library.html" "$notices/Rust/"
    cp "$rust_docs/licenses/"{MIT.txt,Apache-2.0.txt} "$notices/Rust/licenses/"
fi
cp "$encoder/COPYING.LGPLv2.1" "$notices/FFmpeg-LGPL-2.1.txt"
cp "$encoder/SuperSpeaker-build.txt" "$notices/FFmpeg-Build.txt"
cp "$root/.build/downloads/"{audiosync-v0.9.4.tar.gz,ffmpeg-8.0.3.tar.xz} "$notices/Sources/"
tar -czf "$notices/Sources/SuperSpeaker-Patches.tar.gz" \
    LICENSE NOTICE.md README.md build.sh Assets/Info.plist Assets/Entitlements.plist Assets/RenderIcon.swift Assets/{en,zh-Hans}.lproj \
    Engine/{build-audiosync.sh,build-ffmpeg.sh,prepare-audiosync.py,idle-airplay.py,localize-engine.py} Engine/*.swift \
    Sources/*.swift Tests/check.sh Tests/*.swift Tests/*.py
cp README.md "$resources/使用说明.md"
cp NOTICE.md "$notices/SuperSpeaker.md"

/usr/bin/codesign --force --options runtime --timestamp=none --sign "$identity" "$contents/Helpers/ffmpeg"
/usr/bin/codesign --force --options runtime --timestamp=none --sign "$identity" \
    --entitlements Assets/Entitlements.plist "$candidate"
/usr/bin/codesign --verify --deep --strict "$candidate"

backup="$root/.build/previous/${stage:t}"
if [[ -d "$app" ]]; then
    mkdir -p "$backup"
    mv "$app" "$backup/"
fi
if ! mv "$candidate" "$app"; then
    [[ ! -d "$backup/${app:t}" ]] || mv "$backup/${app:t}" "$app"
    exit 1
fi

print -r -- "$app"
