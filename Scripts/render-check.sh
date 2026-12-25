#!/bin/bash
# Use the same incremental SwiftPM build as the shipping application.
# Production and full sandbox verification always use package.sh.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .work/Render .work/module-cache .work/QA
build="$PWD/.work/Render"
staging="$(mktemp -d "$build/build.XXXXXXXX")"
Scripts/swift build -c debug --product Layer
bin="$PWD/.build/debug/Layer"
if [[ ! -x "$bin" ]]; then bin="$(Scripts/swift build -c debug --show-bin-path)/Layer"; fi
app="$staging/Layer.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
install -m 755 "$bin" "$app/Contents/MacOS/Layer"
cp Resources/Info.plist "$app/Contents/Info.plist"
cp Resources/Layer.icns Resources/Tide.png Resources/Guide.pdf Resources/Ridge.png "$app/Contents/Resources/"
plutil -replace CFBundleIdentifier -string "cn.chenstudio.Layer.render" "$app/Contents/Info.plist"
if [[ -e "$build/Dawn.png" && -e "$build/BlueHour.png" ]]; then
    cp "$build/Dawn.png" "$build/BlueHour.png" "$app/Contents/Resources/"
else
    xcrun swift -module-cache-path "$PWD/.work/module-cache" Scripts/Artwork.swift "$app/Contents/Resources" --gallery
    cp "$app/Contents/Resources/Dawn.png" "$app/Contents/Resources/BlueHour.png" "$build/"
fi
codesign --force --sign - "$app"
codesign --verify --strict "$app"
if [[ "${1:-}" == cards ]]; then exec Scripts/inspect-cards.sh "$app"; fi
base="$(mktemp -d "$PWD/.work/QA/Run.XXXXXXXX")"
echo "$base"
LAYER_QA_ROOT="$base" LAYER_QA_WORKLOAD="${1:-studio}" "$app/Contents/MacOS/Layer" 2>&1 | tee "$base/output.log"
test -f "$base/result.txt"
test ! -f "$base/error.txt"
