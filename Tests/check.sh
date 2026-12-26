#!/bin/zsh
set -euo pipefail
app=${1:-"$PWD/dist/超级音箱.app"}
app=${app:A}
cd -- "${0:A:h}/.."
[[ -n "$app" && -x "$app/Contents/MacOS/SuperSpeaker" ]] || { print -u2 "Usage: Tests/check.sh /path/to/超级音箱.app"; exit 2; }
mkdir -p .build/checks .build/module-cache
flags=(-parse-as-library -target arm64-apple-macosx15.0 -module-cache-path "$PWD/.build/module-cache")
check() {
    local target="$1"
    shift
    xcrun swiftc "${flags[@]}" "$@" "Tests/$target.swift" -o ".build/checks/$target"
    ".build/checks/$target"
}
check LanguageChecks Sources/{Routing,DeskLanguage}.swift
check RoutingChecks Sources/{Routing,DeskLanguage}.swift
check PanelChecks Sources/{Routing,DeskLanguage,PanelLogic}.swift
check NativePanelChecks Sources/{Routing,DeskLanguage,PanelLogic,SpeakerDesk,DeskView}.swift
check AirPlaySyncChecks Engine/AirPlaySyncBalance.swift
check InputWatchChecks Engine/InputActivityWatch.swift
check TVBackendChecks Sources/{Routing,DeskLanguage}.swift Engine/{TVPlaybackHealth,RedmiDLNA,RedmiHLS}.swift
python3 Tests/TVCommandChecks.py .build/checks/TVBackendChecks
python3 Tests/HLSChecks.py "$app/Contents/Helpers/ffmpeg" .build/checks/TVBackendChecks
codesign --verify --deep --strict "$app"
print "Verified $app"
