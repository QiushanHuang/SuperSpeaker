#!/bin/zsh
set -euo pipefail
cd -- "${0:A:h}/.."

[[ "$(uname -m)" == arm64 ]] || { print -u2 'This build supports Apple Silicon.'; exit 1; }
root="$PWD"
source_root="$root/.build/audiosync-v0.9.4"
archive="$root/.build/downloads/audiosync-v0.9.4.tar.gz"
mkdir -p "${archive:h}" "$source_root"

if [[ ! -s "$archive" ]]; then
    curl --fail --location --silent --show-error --max-time 120 \
        https://codeload.github.com/yassersutojoyo/audiosync/tar.gz/refs/tags/v0.9.4 -o "$archive.part"
    mv "$archive.part" "$archive"
fi
printf '%s  %s\n' 'dff9b87c7aa93a0d79bed9005b3380a6c6a28c50cb1cdc982470ad2261d707d3' "$archive" | shasum -a 256 -c

# Apply patches to pristine inputs, then preserve mtimes of identical files.
# This keeps UI-only iterations from rebuilding the AirPlay core.
prepared=$(mktemp -d "$root/.build/prepare.XXXXXX")
trap 'rm -rf -- "$prepared"' EXIT
tar -xzf "$archive" --strip-components=1 -C "$prepared"
python3 "$root/Engine/prepare-audiosync.py" "$prepared"
python3 "$root/Engine/localize-engine.py" "$prepared"
python3 "$root/Engine/idle-airplay.py" "$prepared"
/usr/bin/rsync -rc --exclude=.build --exclude=target "$prepared/" "$source_root/"
cd "$source_root"
export MACOSX_DEPLOYMENT_TARGET=15.0
scripts/build_core.sh
bin_dir=$(xcrun swift build -c release --show-bin-path)
core=core/target/universal-apple-darwin/release/libaudiosync_core.a
if [[ -f "$bin_dir/AudioSync" && "$core" -nt "$bin_dir/AudioSync" ]]; then
    rm "$bin_dir/AudioSync"
fi
xcrun swift build -c release
[[ -x "$bin_dir/AudioSync" ]]
print -r -- "$bin_dir/AudioSync" > "$root/.build/panel-binary-path"
