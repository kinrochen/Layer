#!/bin/bash
# Build optimized instrumentation separately. This target is never used to create the distribution application.
set -euo pipefail
cd "$(dirname "$0")/.."
mode="${1:-metrics}"
case "$mode" in idle|metrics|visual) ;; *) echo "Use Scripts/quality.sh idle|metrics|visual" >&2;exit 2 ;; esac
mkdir -p .work/QA
base="$(mktemp -d "$PWD/.work/QA/${mode}.XXXXXXXX")"
echo "$base"
scratch="$PWD/.work/qa-build"
if ! Scripts/swift build -c release --scratch-path "$scratch" --product Layer -Xswiftc -DLAYER_QA > "$base/build.log" 2>&1; then
    grep -E 'error:|warning:' "$base/build.log" | cut -c1-220 | tail -20
    exit 1
fi
bin="$scratch/out/Products/Release/Layer"
if [[ ! -f "$bin" ]]; then bin="$(Scripts/swift build -c release --scratch-path "$scratch" --show-bin-path)/Layer"; fi
app="$base/Layer.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp Resources/Info.plist "$app/Contents/Info.plist"
cp Resources/Layer.icns Resources/Tide.png Resources/Guide.pdf Resources/Ridge.png "$app/Contents/Resources/"
if [[ "$mode" == "visual" ]]; then
    xcrun swift -module-cache-path "$PWD/.work/module-cache" Scripts/Artwork.swift "$app/Contents/Resources" --gallery
fi
install -m 755 "$bin" "$app/Contents/MacOS/Layer"
plutil -replace CFBundleIdentifier -string "cn.chenstudio.Layer.profile.$mode" "$app/Contents/Info.plist"
if [[ "$mode" == "idle" ]]; then
    plutil -replace CFBundleDisplayName -string 'Layer 静置测试' "$app/Contents/Info.plist"
fi
codesign -f -s - --options runtime --entitlements Resources/Layer.entitlements "$app"
codesign --verify --deep --strict "$app"
LAYER_QA_ROOT=container LAYER_QA_WORKLOAD="$mode" "$app/Contents/MacOS/Layer" 2>&1 | tee "$base/output.log"
grep -q '^QA finished' "$base/output.log"
