#!/bin/bash
# Exercise the uninstrumented release executable with an isolated container.
set -euo pipefail
cd "$(dirname "$0")/.."
source Scripts/release-settings.sh
mkdir -p .work/QA .work/module-cache
base="$(mktemp -d "$PWD/.work/QA/Launch.XXXXXXXX")"
app="$base/Layer.app"
echo "$base"
codesign --verify --strict --deep "$release_dir/Layer.app"
ditto "$release_dir/Layer.app" "$app"
identifier="cn.chenstudio.Layer.launchcheck.$(uuidgen)"
plutil -replace CFBundleIdentifier -string "$identifier" "$app/Contents/Info.plist"
codesign -f -s - --options runtime --entitlements Resources/Layer.entitlements "$app"
codesign --verify --strict --deep "$app"
xcrun --sdk macosx swiftc -parse-as-library -module-cache-path "$PWD/.work/module-cache" -target "$(uname -m)-apple-macosx14.0" Scripts/LaunchProbe.swift -o "$base/Probe"
"$base/Probe" "$app" 2>&1 | tee "$base/output.log"
test "$(grep -c '^LAUNCH .*exit=0$' "$base/output.log")" -eq 2
